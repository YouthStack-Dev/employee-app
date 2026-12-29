import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/api_constants.dart';
import '../constants/app_theme.dart';
import '../models/food_booking_model.dart';
import '../models/food_payment_model.dart';
import '../services/food_payment_store.dart';
import '../services/food_service.dart';
import '../widgets/food_ui.dart';
import '../widgets/fx_widgets.dart';
import 'cashfree_checkout_screen.dart';

/// Launches the hosted checkout for one payment and returns whether the
/// customer reported completion. Injectable for widget tests; the default
/// implementation opens [CashfreeCheckoutScreen].
typedef FoodCheckoutLauncher =
    Future<bool> Function(
      BuildContext context,
      FoodPayment payment,
      String returnUrl,
    );

/// Result returned by [FoodPaymentScreen].
///
/// [succeeded] is based on the authoritative MealFleet payment status, not on
/// the Cashfree page callback. [booking] is the latest booking state when the
/// app could refresh it after payment.
class FoodPaymentResult {
  const FoodPaymentResult({required this.succeeded, this.booking});

  final bool succeeded;
  final FoodBooking? booking;
}

/// Payment flow for one MealFleet booking.
///
/// - **Confirm**: order summary + employee mobile number.
/// - **Checkout**: create the MealFleet payment, then open Cashfree's hosted
///   checkout.
/// - **Status**: verify/reconcile the payment with the server and show
///   SUCCEEDED / FAILED / PENDING clearly.
///
/// Company-paid, zero-total, already-confirmed and cancelled bookings never
/// start a payment — they get a clear non-payment state instead.
class FoodPaymentScreen extends StatefulWidget {
  const FoodPaymentScreen({
    super.key,
    required this.booking,
    this.foodService,
    this.checkoutLauncher,
  });

  final FoodBooking booking;

  /// Injectable for tests; defaults to the real [FoodService].
  final FoodService? foodService;

  /// Injectable hosted-checkout launcher; defaults to Cashfree in a WebView.
  final FoodCheckoutLauncher? checkoutLauncher;

  @override
  State<FoodPaymentScreen> createState() => _FoodPaymentScreenState();
}

enum _PaymentStage { confirm, checkout, status }

class _FoodPaymentScreenState extends State<FoodPaymentScreen> {
  late final FoodService _foodService;
  final TextEditingController _phoneController = TextEditingController();

  _PaymentStage _stage = _PaymentStage.confirm;
  bool _submitting = false;
  bool _checkingStatus = false;
  bool _polling = false;
  bool _alreadyPaid = false;
  bool _companyPaidByServer = false;
  bool _returnedWithoutConfirmation = false;

  String? _phoneError;
  String? _error;
  String? _statusError;
  String? _storedPaymentId;
  FoodPayment? _payment;
  FoodBooking? _refreshedBooking;
  String? _idempotencyKey;
  String? _idempotencyPhone;

  Timer? _pollTimer;
  int _pollAttempts = 0;
  DateTime? _lastCheckoutReconcileAt;

  static const int _maxPollAttempts = 6;
  static const Duration _pollInterval = Duration(seconds: 3);

  static const LinearGradient _blueGradient = LinearGradient(
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
    colors: [FoodColors.blue600, FoodColors.blue700],
  );

  @override
  void initState() {
    super.initState();
    _foodService = widget.foodService ?? FoodService();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _prefillPhone();
      await _restoreAttempt();
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _phoneController.dispose();
    super.dispose();
  }

  FoodBooking get _booking => _refreshedBooking ?? widget.booking;

  String get _normalizedPhone =>
      FoodService.normalizeCustomerPhone(_phoneController.text);

  bool get _phoneIsValid =>
      FoodService.customerPhonePattern.hasMatch(_normalizedPhone);

  bool get _isSuccess => _alreadyPaid || (_payment?.isSucceeded ?? false);

  /// Non-null when this booking must not start a new payment.
  String? get _nonPayableMessage {
    final booking = _booking;
    if (_companyPaidByServer || booking.isCompanyPaid) {
      return 'Your company pays for this meal. No payment is required.';
    }
    if (booking.hasZeroTotal) {
      return 'This booking has no amount to pay.';
    }
    if (booking.isCancelled) {
      return 'This booking was cancelled and can no longer be paid.';
    }
    if (booking.isConfirmed) {
      return booking.isEmployeePaid
          ? 'This booking is already paid and confirmed.'
          : 'This booking is already confirmed.';
    }
    if (!booking.isPendingPayment) {
      return 'This booking cannot accept payment right now.';
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Phone / attempt persistence
  // ---------------------------------------------------------------------------

  Future<void> _prefillPhone() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw =
          (prefs.getString('phone') ??
                  prefs.getString('contact_number') ??
                  prefs.getString('phone_number') ??
                  '')
              .trim();
      final candidate = FoodService.normalizeCustomerPhone(raw);
      if (!mounted || !FoodService.customerPhonePattern.hasMatch(candidate)) {
        return;
      }
      _phoneController.text = candidate;
      setState(() {});
    } catch (_) {
      // Prefill is optional; the user can always type the number.
    }
  }

  Future<void> _restoreAttempt() async {
    final bookingId = (_booking.id ?? '').trim();
    if (bookingId.isEmpty) return;
    final key = await FoodPaymentStore.readIdempotencyKey(bookingId);
    final phone = await FoodPaymentStore.readIdempotencyPhone(bookingId);
    final paymentId = await FoodPaymentStore.readPaymentId(bookingId);
    if (!mounted) return;
    setState(() {
      _idempotencyKey = key;
      _idempotencyPhone = phone;
      if (_phoneController.text.trim().isEmpty &&
          phone != null &&
          FoodService.customerPhonePattern.hasMatch(phone)) {
        _phoneController.text = phone;
      }
      if ((paymentId ?? '').trim().isNotEmpty && _booking.requiresPayment) {
        _storedPaymentId = paymentId!.trim();
      }
    });
  }

  void _onPhoneChanged(String value) {
    final normalized = FoodService.normalizeCustomerPhone(value);
    if (value != normalized) {
      _phoneController.value = TextEditingValue(
        text: normalized,
        selection: TextSelection.collapsed(offset: normalized.length),
      );
    }
    if (_idempotencyPhone != null && _idempotencyPhone != normalized) {
      // The payment body changed, so the previous idempotency key must not be
      // reused. A new key is generated on the next attempt.
      _idempotencyKey = null;
      _idempotencyPhone = null;
    }
    if (_phoneError != null || mounted) {
      setState(() => _phoneError = null);
    }
  }

  Future<void> _ensureIdempotencyKey(String bookingId, String phone) async {
    if (_idempotencyKey != null && _idempotencyPhone == phone) return;

    final storedKey = await FoodPaymentStore.readIdempotencyKey(bookingId);
    final storedPhone = await FoodPaymentStore.readIdempotencyPhone(bookingId);
    if (storedKey != null && storedPhone == phone) {
      _idempotencyKey = storedKey;
      _idempotencyPhone = phone;
      return;
    }

    final newKey = FoodService.newPaymentIdempotencyKey();
    _idempotencyKey = newKey;
    _idempotencyPhone = phone;
    await FoodPaymentStore.saveIdempotencyAttempt(
      bookingId: bookingId,
      key: newKey,
      phone: phone,
    );
  }

  // ---------------------------------------------------------------------------
  // Stage 1 → 2: confirm and start the payment
  // ---------------------------------------------------------------------------

  Future<void> _startPayment() async {
    if (_submitting) return;
    FocusScope.of(context).unfocus();

    final phone = _normalizedPhone;
    if (!FoodService.customerPhonePattern.hasMatch(phone)) {
      setState(() {
        _phoneError = 'Enter a valid 10-digit Indian mobile number.';
      });
      return;
    }

    final nonPayable = _nonPayableMessage;
    if (nonPayable != null) {
      setState(() => _error = nonPayable);
      return;
    }

    final bookingId = (_booking.id ?? '').trim();
    if (bookingId.isEmpty) {
      setState(() => _error = 'Booking not found.');
      return;
    }

    setState(() {
      _phoneError = null;
      _error = null;
      _submitting = true;
    });

    await _ensureIdempotencyKey(bookingId, phone);
    if (!mounted) return;

    final result = await _foodService.createPayment(
      bookingId: bookingId,
      customerPhone: phone,
      idempotencyKey: _idempotencyKey,
    );
    if (!mounted) return;

    if (result['success'] != true || result['data'] is! FoodPayment) {
      await _handleCreatePaymentFailure(result);
      return;
    }

    final payment = result['data'] as FoodPayment;
    final paymentId = (payment.id ?? '').trim();
    if (paymentId.isNotEmpty) {
      await FoodPaymentStore.savePaymentId(bookingId, paymentId);
    }
    if (!mounted) return;

    if (payment.isSucceeded) {
      setState(() {
        _payment = payment;
        _alreadyPaid = true;
        _storedPaymentId = paymentId;
        _submitting = false;
        _stage = _PaymentStage.status;
      });
      await _refreshBookingFromServer();
      await FoodPaymentStore.clearAttempt(bookingId);
      return;
    }

    if (payment.isFailed) {
      setState(() {
        _payment = payment;
        _storedPaymentId = paymentId;
        _submitting = false;
        _stage = _PaymentStage.status;
      });
      return;
    }

    setState(() {
      _payment = payment;
      _storedPaymentId = paymentId;
      _submitting = false;
    });
    await _openCheckout(payment);
  }

  Future<void> _handleCreatePaymentFailure(Map<String, dynamic> result) async {
    final code = (result['code']?.toString() ?? '').trim().toUpperCase();
    final message =
        result['error']?.toString() ??
        'Unable to start the payment. Please try again.';
    final bookingId = (_booking.id ?? '').trim();

    if (code == 'FOOD_COMPANY_PAID_BOOKING') {
      setState(() {
        _companyPaidByServer = true;
        _submitting = false;
        _error = null;
        _stage = _PaymentStage.confirm;
      });
      await _refreshBookingFromServer();
      return;
    }

    if (code == 'FOOD_BOOKING_ALREADY_CONFIRMED' ||
        code == 'FOOD_PAYMENT_ALREADY_SUCCEEDED') {
      setState(() {
        _alreadyPaid = true;
        _submitting = false;
        _error = null;
        _stage = _PaymentStage.status;
      });
      await _refreshBookingFromServer();
      await FoodPaymentStore.clearAttempt(bookingId);
      return;
    }

    if (code == 'FOOD_BOOKING_NOT_PAYABLE' ||
        code == 'FOOD_BOOKING_EXPIRED' ||
        code == 'FOOD_BOOKING_ALREADY_CANCELLED') {
      setState(() {
        _submitting = false;
        _error =
            _nonPayableMessage ??
            (code == 'FOOD_BOOKING_ALREADY_CANCELLED'
                ? 'This booking was cancelled and can no longer be paid.'
                : 'This order has expired or can no longer be paid. Please book again.');
      });
      return;
    }

    if (code == 'IDEMPOTENCY_KEY_REUSED') {
      await FoodPaymentStore.clearIdempotencyAttempt(bookingId);
      if (!mounted) return;
      setState(() {
        _idempotencyKey = null;
        _idempotencyPhone = null;
        _submitting = false;
        _error =
            'This payment request could not be reused. Tap Pay to try again.';
      });
      return;
    }

    setState(() {
      _submitting = false;
      _error = message;
    });
  }

  /// Called repeatedly by the open Cashfree WebView. Returns true for a
  /// terminal SUCCEEDED or FAILED state so the checkout can close itself and
  /// show the authoritative result without any manual confirmation button.
  Future<bool> _verifyCheckoutPayment(String paymentId) async {
    final now = DateTime.now();
    final lastReconcile = _lastCheckoutReconcileAt;
    final shouldReconcile =
        lastReconcile == null ||
        now.difference(lastReconcile) >= const Duration(seconds: 4);
    if (shouldReconcile) _lastCheckoutReconcileAt = now;

    final result = shouldReconcile
        ? await _foodService.reconcilePayment(paymentId: paymentId)
        : await _foodService.fetchPayment(paymentId: paymentId);
    if (!mounted ||
        result['success'] != true ||
        result['data'] is! FoodPayment) {
      return false;
    }

    final payment = result['data'] as FoodPayment;
    if (payment.isSucceeded) {
      setState(() {
        _payment = payment;
        _storedPaymentId = (payment.id ?? paymentId).trim();
        _alreadyPaid = true;
      });
      return true;
    }
    if (payment.isFailed || payment.isExpired) {
      setState(() {
        _payment = payment;
        _storedPaymentId = (payment.id ?? paymentId).trim();
      });
      return true;
    }
    return false;
  }

  Future<void> _openCheckout(FoodPayment payment) async {
    final sessionId = (payment.paymentSessionId ?? '').trim();
    if (sessionId.isEmpty) {
      setState(() {
        _stage = _PaymentStage.status;
        _statusError =
            'The secure payment page could not be opened. Please try again.';
      });
      return;
    }

    _lastCheckoutReconcileAt = null;
    setState(() {
      _stage = _PaymentStage.checkout;
      _statusError = null;
      _returnedWithoutConfirmation = false;
    });

    final paymentId = (payment.id ?? '').trim();
    final returnUrl = paymentId.isEmpty
        ? '${ApiConstants.foodBaseUrl}/payment/return'
        : ApiConstants.foodPaymentReturnUrl(paymentId);

    final pageContext = context;
    final launcher = widget.checkoutLauncher;
    final checkoutFuture = launcher != null
        ? launcher(pageContext, payment, returnUrl)
        : Navigator.of(pageContext).push<bool>(
            MaterialPageRoute(
              builder: (_) => CashfreeCheckoutScreen(
                paymentSessionId: sessionId,
                environment: payment.checkoutEnvironment ?? 'SANDBOX',
                returnUrl: returnUrl,
                verifyPayment: paymentId.isEmpty
                    ? null
                    : () => _verifyCheckoutPayment(paymentId),
              ),
            ),
          );
    final completed = await checkoutFuture;
    if (!mounted) return;

    setState(() {
      _stage = _PaymentStage.status;
      _returnedWithoutConfirmation = completed != true;
    });
    await _startPolling(reconcileFirst: completed == true);
  }

  /// Restarts the hosted checkout for an existing PENDING payment.
  Future<void> _reopenCheckout() async {
    final payment = _payment;
    if (payment == null) {
      await _startPayment();
      return;
    }
    if (!payment.hasUsableCheckout) {
      await _startPayment();
      return;
    }
    await _openCheckout(payment);
  }

  Future<void> _resumeStoredPayment() async {
    final paymentId = (_storedPaymentId ?? '').trim();
    if (paymentId.isEmpty || _submitting) return;

    _pollTimer?.cancel();
    setState(() {
      _submitting = true;
      _error = null;
      _statusError = null;
    });
    final result = await _foodService.fetchPayment(paymentId: paymentId);
    if (!mounted) return;

    if (result['success'] != true || result['data'] is! FoodPayment) {
      setState(() {
        _submitting = false;
        _error =
            result['error']?.toString() ??
            'Unable to load the payment status. Please try again.';
      });
      return;
    }

    final payment = result['data'] as FoodPayment;
    setState(() {
      _payment = payment;
      _storedPaymentId = (payment.id ?? paymentId).trim();
      _submitting = false;
      _stage = _PaymentStage.status;
      _returnedWithoutConfirmation = false;
      _alreadyPaid = payment.isSucceeded;
    });
    if (payment.isSucceeded) {
      await _refreshBookingFromServer();
      await FoodPaymentStore.clearAttempt((_booking.id ?? '').trim());
    } else if (payment.isExpired) {
      await FoodPaymentStore.clearAttempt((_booking.id ?? '').trim());
    } else if (payment.isPending) {
      await _startPolling();
    }
  }

  /// Starts a brand-new payment attempt after a FAILED one.
  Future<void> _retryFromFailed() async {
    _pollTimer?.cancel();
    final bookingId = (_booking.id ?? '').trim();
    await FoodPaymentStore.clearAttempt(bookingId);
    if (!mounted) return;
    setState(() {
      _payment = null;
      _error = null;
      _statusError = null;
      _alreadyPaid = false;
      _storedPaymentId = null;
      _idempotencyKey = null;
      _idempotencyPhone = null;
      _returnedWithoutConfirmation = false;
      _stage = _PaymentStage.confirm;
    });
  }

  // ---------------------------------------------------------------------------
  // Stage 3: poll / reconcile payment status
  // ---------------------------------------------------------------------------

  Future<void> _startPolling({bool reconcileFirst = false}) async {
    _pollTimer?.cancel();
    _pollAttempts = 0;
    await _pollOnce(reconcile: reconcileFirst);
  }

  Future<void> _pollOnce({bool reconcile = false}) async {
    if (_polling) return;
    final paymentId = (_payment?.id ?? _storedPaymentId ?? '').trim();
    if (paymentId.isEmpty) {
      if (mounted) {
        setState(() => _statusError = 'Payment reference not found.');
      }
      return;
    }

    _polling = true;
    if (mounted) {
      setState(() {
        if (reconcile) _checkingStatus = true;
        _statusError = null;
      });
    }

    final result = reconcile
        ? await _foodService.reconcilePayment(paymentId: paymentId)
        : await _foodService.fetchPayment(paymentId: paymentId);
    _polling = false;
    if (!mounted) return;

    setState(() => _checkingStatus = false);

    if (result['success'] == true && result['data'] is FoodPayment) {
      final payment = result['data'] as FoodPayment;
      setState(() {
        _payment = payment;
        _storedPaymentId = (payment.id ?? paymentId).trim();
        _statusError = null;
      });
      if (payment.isSucceeded) {
        _pollTimer?.cancel();
        setState(() => _alreadyPaid = true);
        await _refreshBookingFromServer();
        await FoodPaymentStore.clearAttempt((_booking.id ?? '').trim());
        return;
      }
      if (payment.isFailed) {
        _pollTimer?.cancel();
        return;
      }
      if (payment.isExpired) {
        _pollTimer?.cancel();
        await FoodPaymentStore.clearAttempt((_booking.id ?? '').trim());
        return;
      }
    } else {
      setState(() {
        _statusError =
            result['error']?.toString() ??
            'Unable to verify the payment status. Please try again.';
      });
    }

    _pollAttempts += 1;
    if (_pollAttempts >= _maxPollAttempts) {
      _pollTimer?.cancel();
      return;
    }
    _pollTimer = Timer(_pollInterval, () => _pollOnce());
  }

  Future<void> _checkStatus() async {
    if (_polling) return;
    _pollTimer?.cancel();
    _pollAttempts = 0;
    await _pollOnce(reconcile: true);
  }

  Future<void> _refreshBookingFromServer() async {
    final bookingId = (_booking.id ?? '').trim();
    if (bookingId.isEmpty) return;
    final result = await _foodService.fetchBooking(bookingId: bookingId);
    if (!mounted) return;
    if (result['success'] == true && result['data'] is FoodBooking) {
      setState(() => _refreshedBooking = result['data'] as FoodBooking);
    }
  }

  void _finish() {
    _pollTimer?.cancel();
    final booking = _refreshedBooking ?? widget.booking;
    Navigator.of(
      context,
    ).pop(FoodPaymentResult(succeeded: _isSuccess, booking: booking));
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final showStatus =
        _stage != _PaymentStage.confirm ||
        _payment != null ||
        _alreadyPaid ||
        _checkingStatus;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && !_submitting) _finish();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Column(
            children: [
              _topBar(),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  child: showStatus
                      ? _statusView()
                      : _nonPayableMessage != null
                      ? _noPaymentView()
                      : _confirmView(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 16, 8),
      child: Row(
        children: [
          IconButton(
            key: const Key('food_payment_back'),
            icon: const Icon(
              Icons.arrow_back_rounded,
              color: FoodColors.slate700,
            ),
            onPressed: _submitting ? null : _finish,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              'Payment',
              key: const Key('food_payment_title'),
              style: FxText.headlineSm(color: FoodColors.slate900),
            ),
          ),
          const Icon(
            Icons.lock_outline_rounded,
            size: 18,
            color: FoodColors.slate400,
          ),
          const SizedBox(width: 4),
          Text('Secure', style: FxText.bodySm(color: FoodColors.slate500)),
        ],
      ),
    );
  }

  /// Booking summary shared by every payment state.
  Widget _bookingSummaryCard() {
    final booking = _booking;
    final items = booking.items;
    final date = _formatServiceDate(booking.serviceDate);
    final meal = _mealLabel(booking.mealType);
    return FxCard(
      key: const Key('payment_booking_summary'),
      padding: const EdgeInsets.all(16),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: FoodColors.slate100),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (date.isNotEmpty)
                Expanded(
                  child: Text(
                    date,
                    style: FxText.titleSm(color: FoodColors.slate900),
                  ),
                ),
              if (meal.isNotEmpty)
                FxPill(
                  text: meal,
                  color: FoodColors.blue700,
                  background: FoodColors.blue50,
                ),
            ],
          ),
          const SizedBox(height: 12),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  _dietaryDot(item.dietaryType),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      item.quantity == null
                          ? (item.itemName ?? 'Item')
                          : '${item.itemName ?? 'Item'} × ${item.quantity}',
                      style: FxText.body(color: FoodColors.slate700),
                    ),
                  ),
                  Text(
                    '₹${_money(item.lineTotal)}',
                    style: FxText.bodySm(color: FoodColors.slate600),
                  ),
                ],
              ),
            ),
          const Divider(height: 1, color: FoodColors.slate100),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Total',
                  style: FxText.titleSm(color: FoodColors.slate700),
                ),
              ),
              Text(
                '₹${_money(booking.totalAmount)}',
                key: const Key('payment_booking_total'),
                style: FxText.title(color: FoodColors.slate900),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(
                booking.isCompanyPaid
                    ? Icons.business_center_rounded
                    : Icons.person_outline_rounded,
                size: 14,
                color: booking.isCompanyPaid
                    ? FoodColors.green600
                    : FoodColors.slate500,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _payerLabel(booking),
                  style: FxText.bodySm(color: FoodColors.slate500),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _payerLabel(FoodBooking booking) {
    if (_companyPaidByServer || booking.isCompanyPaid) {
      return 'Paid by your company';
    }
    if (booking.hasZeroTotal) return 'No payment required';
    if (booking.paymentCompleted) return 'Paid by you';
    if (booking.requiresPayment) return 'Payer: you (employee)';
    if (booking.isEmployeePaid) return 'Payer: you (employee)';
    return 'Booking payment';
  }

  Widget _dietaryDot(String? dietaryType) {
    final isVeg = (dietaryType ?? '').trim().toUpperCase() == 'VEG';
    final color = isVeg ? FoodColors.veg : FoodColors.nonVeg;
    return Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        border: Border.all(color: color, width: 1.5),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Center(child: Icon(Icons.circle, size: 6, color: color)),
    );
  }

  Widget _confirmView() {
    final canPay = !_submitting && _phoneIsValid;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _bookingSummaryCard(),
        if ((_storedPaymentId ?? '').isNotEmpty) ...[
          const SizedBox(height: 12),
          _resumeAttemptCard(),
        ],
        const SizedBox(height: 18),
        Text(
          'Mobile number for payment',
          style: FxText.titleSm(color: FoodColors.slate900),
        ),
        const SizedBox(height: 4),
        Text(
          'Cashfree uses this number for payment updates. Enter a valid '
          '10-digit Indian mobile number.',
          style: FxText.bodySm(color: FoodColors.slate500),
        ),
        const SizedBox(height: 12),
        FxTextField(
          key: const Key('payment_phone'),
          controller: _phoneController,
          hint: 'e.g. 9876543210',
          label: 'Mobile number',
          prefixIcon: Icons.phone_android_rounded,
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.done,
          maxLength: 16,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          errorText: _phoneError,
          onChanged: _onPhoneChanged,
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          _errorBanner(_error!),
        ],
        const SizedBox(height: 18),
        FxPrimaryButton(
          key: const Key('payment_pay'),
          label: 'Pay ₹${_money(_booking.totalAmount)}',
          leadingIcon: Icons.lock_rounded,
          loading: _submitting,
          gradient: _blueGradient,
          boxShadow: const [],
          onPressed: canPay ? _startPayment : null,
        ),
        const SizedBox(height: 12),
        Text(
          "You will be redirected to Cashfree's secure checkout.",
          textAlign: TextAlign.center,
          style: FxText.bodySm(color: FoodColors.slate500),
        ),
      ],
    );
  }

  Widget _resumeAttemptCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: FoodColors.blue50,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: FoodColors.blue100),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'A payment was already started on this device.',
            style: FxText.titleSm(color: FoodColors.blue800),
          ),
          const SizedBox(height: 4),
          Text(
            'Resume it to open the payment page or check its latest status.',
            style: FxText.bodySm(color: FoodColors.blue700),
          ),
          const SizedBox(height: 10),
          FoodOutlineButton(
            key: const Key('payment_resume_attempt'),
            label: 'Resume payment',
            icon: Icons.open_in_new_rounded,
            borderColor: FoodColors.blue200,
            foreground: FoodColors.blue700,
            height: 38,
            onPressed: _submitting ? null : _resumeStoredPayment,
          ),
        ],
      ),
    );
  }

  Widget _errorBanner(String message) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: FoodColors.rose50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: FoodColors.rose100),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.error_outline_rounded,
            size: 16,
            color: FoodColors.rose600,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: FxText.bodySm(color: FoodColors.rose700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _noPaymentView() {
    final booking = _booking;
    final company = _companyPaidByServer || booking.isCompanyPaid;
    final cancelled = booking.isCancelled;
    final alreadyPaid =
        _alreadyPaid ||
        (booking.isConfirmed &&
            booking.isEmployeePaid &&
            !booking.hasZeroTotal);

    final icon = cancelled
        ? Icons.cancel_outlined
        : company || alreadyPaid
        ? Icons.check_circle_rounded
        : Icons.info_outline_rounded;
    final color = cancelled
        ? FoodColors.slate500
        : company || alreadyPaid
        ? FoodColors.green600
        : FoodColors.blue600;
    final background = cancelled
        ? FoodColors.slate100
        : company || alreadyPaid
        ? FoodColors.green50
        : FoodColors.blue50;
    final headline = cancelled
        ? 'Booking cancelled'
        : alreadyPaid
        ? 'Payment already completed'
        : 'No payment required';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FxCard(
          key: const Key('payment_not_required'),
          padding: const EdgeInsets.all(20),
          borderRadius: BorderRadius.circular(18),
          color: background,
          showShadow: false,
          border: Border.all(
            color: company || alreadyPaid
                ? FoodColors.green100
                : FoodColors.blue100,
          ),
          child: Column(
            children: [
              Icon(icon, size: 52, color: color),
              const SizedBox(height: 12),
              Text(
                headline,
                textAlign: TextAlign.center,
                style: FxText.headlineSm(color: FoodColors.slate900),
              ),
              const SizedBox(height: 6),
              Text(
                _nonPayableMessage ?? 'This booking cannot accept payment.',
                textAlign: TextAlign.center,
                style: FxText.bodySm(color: FoodColors.slate600),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _bookingSummaryCard(),
        const SizedBox(height: 18),
        FxPrimaryButton(
          key: const Key('payment_done'),
          label: 'Done',
          gradient: _blueGradient,
          boxShadow: const [],
          onPressed: _finish,
        ),
      ],
    );
  }

  Widget _statusView() {
    final status = (_payment?.status ?? '').trim().toUpperCase();
    final success = _isSuccess;
    final failed = !success && status == 'FAILED';
    final expired = !success && status == 'EXPIRED';
    final pending = !success && !failed && !expired;

    final IconData icon;
    final Color color;
    final Color background;
    final String headline;
    final String detail;

    if (success) {
      icon = Icons.check_circle_rounded;
      color = FoodColors.green600;
      background = FoodColors.green50;
      headline = 'Payment successful';
      detail = _booking.isConfirmed
          ? 'Your booking is confirmed.'
          : 'Your payment is complete. Your booking will be confirmed shortly.';
    } else if (failed) {
      icon = Icons.error_outline_rounded;
      color = FoodColors.rose600;
      background = FoodColors.rose50;
      headline = 'Payment failed';
      detail = 'No money was captured. You can try the payment again.';
    } else if (expired) {
      icon = Icons.timer_off_rounded;
      color = FoodColors.slate600;
      background = FoodColors.slate100;
      headline = 'Order expired';
      detail = 'This payment session expired. Please book again.';
    } else {
      icon = Icons.hourglass_top_rounded;
      color = FoodColors.amber700;
      background = FoodColors.amber50;
      headline = 'Payment pending';
      detail = _returnedWithoutConfirmation
          ? 'The payment page was closed. If you already paid, tap Check '
                'status to verify it.'
          : 'We have not received the final status yet. Check status to '
                'verify it with Cashfree.';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FxCard(
          key: const Key('payment_status_card'),
          padding: const EdgeInsets.all(20),
          borderRadius: BorderRadius.circular(18),
          color: background,
          showShadow: false,
          border: Border.all(
            color: success
                ? FoodColors.green100
                : failed
                ? FoodColors.rose100
                : expired
                ? FoodColors.slate200
                : FoodColors.amber100,
          ),
          child: Column(
            children: [
              Icon(icon, size: 52, color: color),
              const SizedBox(height: 12),
              Text(
                headline,
                textAlign: TextAlign.center,
                style: FxText.headlineSm(color: FoodColors.slate900),
              ),
              const SizedBox(height: 6),
              Text(
                detail,
                textAlign: TextAlign.center,
                style: FxText.bodySm(color: FoodColors.slate600),
              ),
            ],
          ),
        ),
        if (_statusError != null) ...[
          const SizedBox(height: 12),
          _errorBanner(_statusError!),
        ],
        const SizedBox(height: 16),
        _bookingSummaryCard(),
        const SizedBox(height: 12),
        _paymentDetailsCard(success ? 'SUCCEEDED' : status),
        const SizedBox(height: 16),
        if (failed) ...[
          FxPrimaryButton(
            key: const Key('payment_retry'),
            label: 'Try payment again',
            gradient: _blueGradient,
            boxShadow: const [],
            onPressed: _retryFromFailed,
          ),
          const SizedBox(height: 10),
        ],
        if (pending) ...[
          if (_payment?.hasUsableCheckout == true || _payment == null) ...[
            FxSecondaryButton(
              key: const Key('payment_reopen_checkout'),
              label: _payment?.hasUsableCheckout == true
                  ? 'Open secure payment page'
                  : 'Retry secure payment page',
              icon: Icons.open_in_new_rounded,
              background: FoodColors.blue50,
              foreground: FoodColors.blue700,
              onPressed: _reopenCheckout,
            ),
            const SizedBox(height: 10),
          ],
          FxSecondaryButton(
            key: const Key('payment_check_status'),
            label: _checkingStatus ? 'Checking…' : 'Check status',
            icon: Icons.refresh_rounded,
            background: FoodColors.slate100,
            foreground: FoodColors.slate700,
            onPressed: _checkingStatus || _polling ? null : _checkStatus,
          ),
          const SizedBox(height: 10),
        ],
        FxPrimaryButton(
          key: const Key('payment_done'),
          label: 'Done',
          gradient: _blueGradient,
          boxShadow: const [],
          onPressed: _finish,
        ),
      ],
    );
  }

  Widget _paymentDetailsCard(String status) {
    final payment = _payment;
    final rows = <(String, String)>[
      if ((payment?.id ?? '').isNotEmpty) ('Payment ID', _shortId(payment!.id)),
      if ((payment?.gatewayCode ?? '').isNotEmpty)
        ('Payment method', payment!.gatewayCode!),
      if ((payment?.gatewayPaymentId ?? '').isNotEmpty)
        ('Gateway reference', payment!.gatewayPaymentId!),
      (
        'Amount',
        '₹${_money(payment?.amount ?? _booking.totalAmount)}'
            '${(payment?.currency ?? '').isEmpty ? '' : ' ${payment!.currency}'}',
      ),
      if ((payment?.paidAt ?? '').isNotEmpty)
        ('Paid at', _formatTimestamp(payment!.paidAt!)),
      ('Status', _statusLabel(status)),
    ];
    return FxCard(
      key: const Key('payment_details'),
      padding: const EdgeInsets.all(16),
      borderRadius: BorderRadius.circular(18),
      showShadow: false,
      border: Border.all(color: FoodColors.slate100),
      child: Column(
        children: [
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    row.$1,
                    style: FxText.bodySm(color: FoodColors.slate500),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      row.$2,
                      textAlign: TextAlign.right,
                      style: FxText.bodySm(color: FoodColors.slate700),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'SUCCEEDED':
        return 'Succeeded';
      case 'FAILED':
        return 'Failed';
      case 'EXPIRED':
        return 'Expired';
      case 'PENDING':
        return 'Pending';
      default:
        return status.isEmpty ? 'Unknown' : _titleCase(status);
    }
  }

  String _titleCase(String? value) {
    final v = (value ?? '').trim().replaceAll('_', ' ').toLowerCase();
    if (v.isEmpty) return '';
    return v
        .split(' ')
        .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  String _mealLabel(String? mealType) =>
      (mealType ?? '').isEmpty ? '' : _titleCase(mealType);

  String _formatServiceDate(String? isoDate) {
    final parsed = isoDate == null ? null : DateTime.tryParse(isoDate);
    if (parsed == null) return isoDate ?? '';
    return DateFormat('EEE, d MMM yyyy').format(parsed);
  }

  String _money(String? raw) {
    final value = double.tryParse(raw ?? '');
    return value == null ? (raw ?? '0.00') : value.toStringAsFixed(2);
  }

  String _shortId(String? id) {
    final value = (id ?? '').trim();
    return value.length <= 12 ? value : value.substring(0, 12);
  }

  String _formatTimestamp(String iso) {
    final parsed = DateTime.tryParse(iso);
    if (parsed == null) return iso;
    return DateFormat('d MMM yyyy, h:mm a').format(parsed.toLocal());
  }
}
