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
import 'food_payment_screen.dart' show FoodCheckoutLauncher;

/// Result of a combined payment covering several bookings.
class FoodGroupPaymentResult {
  const FoodGroupPaymentResult({
    required this.succeeded,
    required this.bookings,
  });

  final bool succeeded;
  final List<FoodBooking> bookings;
}

/// One hosted payment for all selected employee bookings.
///
/// The server calculates the combined amount and confirms every booking in
/// the group only after Cashfree reports success. The app never marks the
/// order confirmed from a checkout callback alone.
class FoodGroupPaymentScreen extends StatefulWidget {
  const FoodGroupPaymentScreen({
    super.key,
    required this.bookings,
    this.foodService,
    this.checkoutLauncher,
  });

  final List<FoodBooking> bookings;
  final FoodService? foodService;
  final FoodCheckoutLauncher? checkoutLauncher;

  @override
  State<FoodGroupPaymentScreen> createState() => _FoodGroupPaymentScreenState();
}

enum _GroupPaymentStage { confirm, checkout, status }

class _FoodGroupPaymentScreenState extends State<FoodGroupPaymentScreen> {
  late final FoodService _foodService;
  final TextEditingController _phoneController = TextEditingController();
  final Map<String, FoodBooking> _refreshedBookings = <String, FoodBooking>{};

  _GroupPaymentStage _stage = _GroupPaymentStage.confirm;
  bool _submitting = false;
  bool _checkingStatus = false;
  bool _polling = false;
  bool _alreadyPaid = false;
  bool _returnedWithoutConfirmation = false;

  String? _phoneError;
  String? _error;
  String? _statusError;
  String? _storedPaymentId;
  FoodPayment? _payment;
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

  List<FoodBooking> get _originalBookings {
    final seen = <String>{};
    final rows = <FoodBooking>[];
    for (final booking in widget.bookings) {
      final key = (booking.id ?? '').trim().isNotEmpty
          ? booking.id!.trim()
          : identityHashCode(booking).toString();
      if (seen.add(key)) rows.add(booking);
    }
    return rows;
  }

  List<FoodBooking> get _bookings => [
    for (final booking in _originalBookings)
      if ((booking.id ?? '').trim().isNotEmpty &&
          _refreshedBookings.containsKey(booking.id!.trim()))
        _refreshedBookings[booking.id!.trim()]!
      else
        booking,
  ];

  String get _firstBookingId =>
      (_originalBookings.first.id ?? '').trim().isEmpty
      ? ''
      : _originalBookings.first.id!.trim();

  List<String> get _bookingIds => [
    for (final booking in _bookings)
      if ((booking.id ?? '').trim().isNotEmpty) booking.id!.trim(),
  ];

  double get _totalValue {
    var total = 0.0;
    for (final booking in _bookings) {
      total += double.tryParse(booking.totalAmount ?? '') ?? 0;
    }
    return total;
  }

  String get _totalText => _totalValue.toStringAsFixed(2);

  bool get _isSuccess => _alreadyPaid || (_payment?.isSucceeded ?? false);

  bool get _allConfirmed => _bookings.every((booking) => booking.isConfirmed);

  bool get _allZeroTotal => _bookings.every((booking) => booking.hasZeroTotal);

  String? get _nonPayableMessage {
    if (_bookings.any((booking) => booking.isCompanyPaid)) {
      return 'Your company pays for some of these meals. No payment is required.';
    }
    if (_bookings.any((booking) => booking.isCancelled)) {
      return 'One of these bookings was cancelled and can no longer be paid.';
    }
    if (_allZeroTotal) {
      return 'This order has no amount to pay.';
    }
    if (_bookings.every(
      (booking) => booking.isConfirmed && booking.isEmployeePaid,
    )) {
      return 'This order is already paid and confirmed.';
    }
    if (_bookings.any((booking) => !booking.isPendingPayment)) {
      return 'One of these bookings cannot accept payment right now.';
    }
    return null;
  }

  String get _normalizedPhone =>
      FoodService.normalizeCustomerPhone(_phoneController.text);

  bool get _phoneIsValid =>
      FoodService.customerPhonePattern.hasMatch(_normalizedPhone);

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
      // Prefill is optional.
    }
  }

  Future<void> _restoreAttempt() async {
    final bookingId = _firstBookingId;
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
      if ((paymentId ?? '').trim().isNotEmpty &&
          _bookings.any((booking) => booking.requiresPayment)) {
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
      _idempotencyKey = null;
      _idempotencyPhone = null;
    }
    if (mounted) setState(() => _phoneError = null);
  }

  Future<void> _ensureIdempotencyKey(String phone) async {
    final bookingId = _firstBookingId;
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

  Future<void> _savePaymentForAllBookings(String paymentId) async {
    for (final bookingId in _bookingIds) {
      await FoodPaymentStore.savePaymentId(bookingId, paymentId);
    }
  }

  Future<void> _clearAttemptsForAllBookings() async {
    for (final bookingId in _bookingIds) {
      await FoodPaymentStore.clearAttempt(bookingId);
    }
  }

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
    if (_bookingIds.isEmpty) {
      setState(() => _error = 'Booking not found.');
      return;
    }

    setState(() {
      _phoneError = null;
      _error = null;
      _submitting = true;
    });

    await _ensureIdempotencyKey(phone);
    if (!mounted) return;

    final result = await _foodService.createPaymentGroup(
      bookingIds: _bookingIds,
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
    if (paymentId.isNotEmpty) await _savePaymentForAllBookings(paymentId);
    if (!mounted) return;

    if (payment.isSucceeded) {
      setState(() {
        _payment = payment;
        _alreadyPaid = true;
        _storedPaymentId = paymentId;
        _submitting = false;
        _stage = _GroupPaymentStage.status;
      });
      await _refreshBookingsFromServer();
      await _clearAttemptsForAllBookings();
      return;
    }

    if (payment.isFailed) {
      setState(() {
        _payment = payment;
        _storedPaymentId = paymentId;
        _submitting = false;
        _stage = _GroupPaymentStage.status;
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
    final bookingId = _firstBookingId;

    if (code == 'FOOD_COMPANY_PAID_BOOKING') {
      setState(() {
        _alreadyPaid = false;
        _submitting = false;
        _error = null;
        _stage = _GroupPaymentStage.confirm;
      });
      await _refreshBookingsFromServer();
      return;
    }

    if (code == 'FOOD_BOOKING_ALREADY_CONFIRMED' ||
        code == 'FOOD_PAYMENT_ALREADY_SUCCEEDED') {
      setState(() {
        _alreadyPaid = true;
        _submitting = false;
        _error = null;
        _stage = _GroupPaymentStage.status;
      });
      await _refreshBookingsFromServer();
      await _clearAttemptsForAllBookings();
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
                ? 'One of these bookings was cancelled and can no longer be paid.'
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
        _stage = _GroupPaymentStage.status;
        _statusError =
            'The secure payment page could not be opened. Please try again.';
      });
      return;
    }

    _lastCheckoutReconcileAt = null;
    setState(() {
      _stage = _GroupPaymentStage.checkout;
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
      _stage = _GroupPaymentStage.status;
      _returnedWithoutConfirmation = completed != true;
    });
    await _startPolling(reconcileFirst: completed == true);
  }

  Future<void> _reopenCheckout() async {
    final payment = _payment;
    if (payment == null || !payment.hasUsableCheckout) {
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
      _stage = _GroupPaymentStage.status;
      _returnedWithoutConfirmation = false;
      _alreadyPaid = payment.isSucceeded;
    });
    if (payment.isSucceeded) {
      await _refreshBookingsFromServer();
      await _clearAttemptsForAllBookings();
    } else if (payment.isExpired) {
      await _clearAttemptsForAllBookings();
    } else if (payment.isPending) {
      await _startPolling();
    }
  }

  Future<void> _retryFromFailed() async {
    _pollTimer?.cancel();
    await _clearAttemptsForAllBookings();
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
      _stage = _GroupPaymentStage.confirm;
    });
  }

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
        await _refreshBookingsFromServer();
        await _clearAttemptsForAllBookings();
        return;
      }
      if (payment.isFailed) {
        _pollTimer?.cancel();
        return;
      }
      if (payment.isExpired) {
        _pollTimer?.cancel();
        await _clearAttemptsForAllBookings();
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

  Future<void> _refreshBookingsFromServer() async {
    final ids = _bookingIds;
    if (ids.isEmpty) return;
    final results = await Future.wait(
      ids.map((id) => _foodService.fetchBooking(bookingId: id)),
    );
    if (!mounted) return;
    setState(() {
      for (var i = 0; i < ids.length; i++) {
        final result = results[i];
        if (result['success'] == true && result['data'] is FoodBooking) {
          _refreshedBookings[ids[i]] = result['data'] as FoodBooking;
        }
      }
    });
  }

  void _finish() {
    _pollTimer?.cancel();
    Navigator.of(
      context,
    ).pop(FoodGroupPaymentResult(succeeded: _isSuccess, bookings: _bookings));
  }

  @override
  Widget build(BuildContext context) {
    final showStatus =
        _stage != _GroupPaymentStage.confirm ||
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
            key: const Key('food_group_payment_back'),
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
              key: const Key('food_group_payment_title'),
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

  Widget _orderSummaryCard() {
    return FxCard(
      key: const Key('group_payment_order_summary'),
      padding: const EdgeInsets.all(16),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: FoodColors.slate100),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${_bookings.length} ${_bookings.length == 1 ? 'meal' : 'meals'} · '
            'one payment',
            style: FxText.titleSm(color: FoodColors.slate900),
          ),
          const SizedBox(height: 12),
          for (final booking in _bookings) ...[
            _bookingSummaryRow(booking),
            const SizedBox(height: 10),
          ],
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
                '₹$_totalText',
                key: const Key('group_payment_total'),
                style: FxText.title(color: FoodColors.slate900),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(
                Icons.person_outline_rounded,
                size: 14,
                color: FoodColors.slate500,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Payer: you (employee)',
                  style: FxText.bodySm(color: FoodColors.slate500),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _bookingSummaryRow(FoodBooking booking) {
    final date = _formatServiceDate(booking.serviceDate);
    final meal = _mealLabel(booking.mealType);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: FoodColors.slate50,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (date.isNotEmpty)
                Expanded(
                  child: Text(
                    date,
                    style: FxText.titleSm(color: FoodColors.slate800),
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
          if (booking.items.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              booking.items
                  .map(
                    (item) =>
                        '${item.itemName ?? 'Item'} × ${item.quantity ?? 1}',
                  )
                  .join(' · '),
              style: FxText.bodySm(color: FoodColors.slate500),
            ),
          ],
          const SizedBox(height: 4),
          Text(
            '₹${_money(booking.totalAmount)}',
            style: FxText.titleSm(color: FoodColors.slate800),
          ),
        ],
      ),
    );
  }

  Widget _confirmView() {
    final canPay = !_submitting && _phoneIsValid;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _orderSummaryCard(),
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
          'All selected items are included in one secure payment. '
          'Enter a valid 10-digit Indian mobile number.',
          style: FxText.bodySm(color: FoodColors.slate500),
        ),
        const SizedBox(height: 12),
        FxTextField(
          key: const Key('group_payment_phone'),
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
          key: const Key('group_payment_pay'),
          label: 'Pay ₹$_totalText',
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
            key: const Key('group_payment_resume_attempt'),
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
    final alreadyPaid = _alreadyPaid;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FxCard(
          key: const Key('group_payment_not_required'),
          padding: const EdgeInsets.all(20),
          borderRadius: BorderRadius.circular(18),
          color: alreadyPaid ? FoodColors.green50 : FoodColors.blue50,
          showShadow: false,
          border: Border.all(
            color: alreadyPaid ? FoodColors.green100 : FoodColors.blue100,
          ),
          child: Column(
            children: [
              Icon(
                alreadyPaid
                    ? Icons.check_circle_rounded
                    : Icons.info_outline_rounded,
                size: 52,
                color: alreadyPaid ? FoodColors.green600 : FoodColors.blue600,
              ),
              const SizedBox(height: 12),
              Text(
                alreadyPaid
                    ? 'Payment already completed'
                    : 'No payment required',
                textAlign: TextAlign.center,
                style: FxText.headlineSm(color: FoodColors.slate900),
              ),
              const SizedBox(height: 6),
              Text(
                _nonPayableMessage ?? 'This order cannot accept payment.',
                textAlign: TextAlign.center,
                style: FxText.bodySm(color: FoodColors.slate600),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _orderSummaryCard(),
        const SizedBox(height: 18),
        FxPrimaryButton(
          key: const Key('group_payment_done'),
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
      detail = _allConfirmed
          ? 'Your order is confirmed.'
          : 'Your payment is complete. Your order will be confirmed shortly.';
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
          key: const Key('group_payment_status_card'),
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
        _orderSummaryCard(),
        const SizedBox(height: 12),
        _paymentDetailsCard(success ? 'SUCCEEDED' : status),
        const SizedBox(height: 16),
        if (failed) ...[
          FxPrimaryButton(
            key: const Key('group_payment_retry'),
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
              key: const Key('group_payment_reopen_checkout'),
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
            key: const Key('group_payment_check_status'),
            label: _checkingStatus ? 'Checking…' : 'Check status',
            icon: Icons.refresh_rounded,
            background: FoodColors.slate100,
            foreground: FoodColors.slate700,
            onPressed: _checkingStatus || _polling ? null : _checkStatus,
          ),
          const SizedBox(height: 10),
        ],
        FxPrimaryButton(
          key: const Key('group_payment_done'),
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
      ('Amount', '₹${_money(payment?.amount ?? _totalText)}'),
      ('Covers', '${_bookings.length} bookings'),
      if ((payment?.paidAt ?? '').isNotEmpty)
        ('Paid at', _formatTimestamp(payment!.paidAt!)),
      ('Status', _statusLabel(status)),
    ];
    return FxCard(
      key: const Key('group_payment_details'),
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
