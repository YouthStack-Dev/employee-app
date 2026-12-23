import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/app_theme.dart';
import '../models/food_booking_model.dart';
import '../models/food_payment_model.dart';
import '../services/food_service.dart';
import '../widgets/fx_widgets.dart';
import 'cashfree_checkout_screen.dart';

/// Payment flow for one MealFleet booking — three stages on one screen:
///
/// 1. **Confirm** — booking summary and the payer's mobile number
///    (Cashfree `customer_phone`, pre-filled from the Fleet profile).
/// 2. **Checkout** — `POST /api/v1/bookings/{id}/payments` then the
///    isolated [CashfreeCheckoutScreen] hosted checkout.
/// 3. **Status** — polls `GET /api/v1/payments/{id}` a few times and shows
///    SUCCEEDED / FAILED / PENDING clearly with the booking summary.
///
/// Pops `true` when the payment ended SUCCEEDED (so callers can refresh),
/// anything else means "not paid (yet)".
class FoodPaymentScreen extends StatefulWidget {
  const FoodPaymentScreen({super.key, required this.booking, this.foodService});

  final FoodBooking booking;

  /// Injectable for tests; defaults to the real [FoodService].
  final FoodService? foodService;

  @override
  State<FoodPaymentScreen> createState() => _FoodPaymentScreenState();
}

enum _PaymentStage { confirm, checkout, status }

class _FoodPaymentScreenState extends State<FoodPaymentScreen> {
  late final FoodService _foodService;
  final TextEditingController _phoneController = TextEditingController();

  _PaymentStage _stage = _PaymentStage.confirm;
  bool _submitting = false;
  String? _phoneError;
  String? _error;
  FoodPayment? _payment;

  /// Reused across retries of the same payment attempt so an unknown
  /// network outcome can never create two payments. Reset only when the
  /// user explicitly starts a brand-new attempt after a FAILED payment.
  String? _idempotencyKey;

  Timer? _pollTimer;
  int _pollAttempts = 0;
  bool _polling = false;

  static const int _maxPollAttempts = 6;
  static const Duration _pollInterval = Duration(seconds: 3);

  static const Color _greenText = Color(0xFF15803D);
  static const Color _softGreen = Color(0x1A16A34A);
  static const Color _amberText = Color(0xFFB45309);
  static const Color _softAmber = Color(0x1AF59E0B);
  static const Color _softRose = Color(0x1AF43F5E);
  static const Color _softBlue = Color(0x1A4C40DF);
  static const Color _blueText = Color(0xFF4C40DF);

  @override
  void initState() {
    super.initState();
    _foodService = widget.foodService ?? FoodService();
    WidgetsBinding.instance.addPostFrameCallback((_) => _prefillPhone());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _phoneController.dispose();
    super.dispose();
  }

  /// Prefills the phone from the Fleet profile (`phone`, stored at login).
  /// Only valid Indian mobile numbers are used as-is; anything else is
  /// left for the user to fix.
  Future<void> _prefillPhone() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = (prefs.getString('phone') ?? '').trim();
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    final candidate = digits.length > 10
        ? digits.substring(digits.length - 10)
        : digits;
    if (!mounted) return;
    if (FoodService.customerPhonePattern.hasMatch(candidate)) {
      _phoneController.text = candidate;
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

  // ---------------------------------------------------------------------------
  // Stage 1 → 2: confirm and start the payment
  // ---------------------------------------------------------------------------

  Future<void> _startPayment() async {
    final phone = _phoneController.text.trim();
    if (!FoodService.customerPhonePattern.hasMatch(phone)) {
      setState(() {
        _phoneError = 'Enter a valid 10-digit mobile number (6-9…).';
      });
      return;
    }
    final bookingId = (widget.booking.id ?? '').trim();
    if (bookingId.isEmpty) {
      setState(() => _error = 'Booking not found.');
      return;
    }
    setState(() {
      _phoneError = null;
      _error = null;
      _submitting = true;
    });
    _idempotencyKey ??= FoodService.newPaymentIdempotencyKey();
    final result = await _foodService.createPayment(
      bookingId: bookingId,
      customerPhone: phone,
      idempotencyKey: _idempotencyKey,
    );
    if (!mounted) return;
    if (result['success'] != true || result['data'] is! FoodPayment) {
      setState(() {
        _submitting = false;
        _error =
            result['error']?.toString() ??
            'Unable to start the payment. Please try again.';
      });
      return;
    }
    final payment = result['data'] as FoodPayment;
    setState(() {
      _payment = payment;
      _submitting = false;
      _stage = _PaymentStage.checkout;
    });
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CashfreeCheckoutScreen(
          paymentSessionId: payment.paymentSessionId ?? '',
          environment: payment.checkoutEnvironment ?? 'SANDBOX',
        ),
      ),
    );
    if (!mounted) return;
    setState(() => _stage = _PaymentStage.status);
    _startPolling();
  }

  /// Starts a brand-new payment attempt after a FAILED one: new
  /// idempotency key, back to the confirm form.
  void _retryFromFailed() {
    setState(() {
      _payment = null;
      _error = null;
      _idempotencyKey = null;
      _stage = _PaymentStage.confirm;
    });
  }

  // ---------------------------------------------------------------------------
  // Stage 3: poll GET /payments/{id}
  // ---------------------------------------------------------------------------

  void _startPolling() {
    _pollTimer?.cancel();
    _pollAttempts = 0;
    _pollOnce();
  }

  Future<void> _pollOnce() async {
    if (_polling) return;
    final paymentId = (_payment?.id ?? '').trim();
    if (paymentId.isEmpty) return;
    _polling = true;
    final result = await _foodService.fetchPayment(paymentId: paymentId);
    _polling = false;
    if (!mounted) return;
    if (result['success'] == true && result['data'] is FoodPayment) {
      final payment = result['data'] as FoodPayment;
      setState(() => _payment = payment);
      final status = (payment.status ?? '').trim().toUpperCase();
      if (status == 'SUCCEEDED' || status == 'FAILED') {
        _pollTimer?.cancel();
        return;
      }
    }
    _pollAttempts += 1;
    if (_pollAttempts >= _maxPollAttempts) {
      _pollTimer?.cancel();
      return;
    }
    _pollTimer = Timer(_pollInterval, _pollOnce);
  }

  void _finish() {
    final succeeded =
        (_payment?.status ?? '').trim().toUpperCase() == 'SUCCEEDED';
    Navigator.of(context).pop(succeeded);
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: FxColors.background,
      body: SafeArea(
        child: Column(
          children: [
            _topBar(),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                child: switch (_stage) {
                  _PaymentStage.confirm => _confirmView(),
                  _PaymentStage.checkout ||
                  _PaymentStage.status => _statusView(),
                },
              ),
            ),
          ],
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
            icon: const Icon(Icons.arrow_back_rounded, color: FxColors.primary),
            onPressed: () => Navigator.maybePop(
              context,
              (_payment?.status ?? '').trim().toUpperCase() == 'SUCCEEDED',
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              'Payment',
              key: const Key('food_payment_title'),
              style: FxText.headlineLg(),
            ),
          ),
        ],
      ),
    );
  }

  /// Booking summary: date + meal, one row per item with its VEG/NON_VEG
  /// indicator, then the total.
  Widget _bookingSummaryCard() {
    final booking = widget.booking;
    final items = booking.items;
    return FxCard(
      key: const Key('payment_booking_summary'),
      padding: const EdgeInsets.all(16),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(
        color: FxColors.outlineVariant.withValues(alpha: 0.45),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (_formatServiceDate(booking.serviceDate).isNotEmpty)
                Text(
                  _formatServiceDate(booking.serviceDate),
                  style: FxText.titleSm(),
                ),
              const SizedBox(width: 8),
              if (_mealLabel(booking.mealType).isNotEmpty)
                FxPill(
                  text: _mealLabel(booking.mealType),
                  color: _blueText,
                  background: _softBlue,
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
                      style: FxText.body(),
                    ),
                  ),
                  Text('₹${_money(item.lineTotal)}', style: FxText.bodySm()),
                ],
              ),
            ),
          const Divider(height: 1),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: Text('Total', style: FxText.titleSm())),
              Text(
                '₹${_money(booking.totalAmount)}',
                key: const Key('payment_booking_total'),
                style: FxText.title(),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _dietaryDot(String? dietaryType) {
    final isVeg = (dietaryType ?? '').trim().toUpperCase() == 'VEG';
    final color = isVeg ? const Color(0xFF16A34A) : const Color(0xFFDC2626);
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _bookingSummaryCard(),
        const SizedBox(height: 16),
        Text('Contact number', style: FxText.titleSm()),
        const SizedBox(height: 4),
        Text(
          'Used by Cashfree for payment updates. Enter a 10-digit Indian '
          'mobile number.',
          style: FxText.bodySm(color: FxColors.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        FxTextField(
          key: const Key('payment_phone'),
          controller: _phoneController,
          hint: 'e.g. 9876543210',
          label: 'Mobile number',
          prefixIcon: Icons.phone_android_rounded,
          keyboardType: TextInputType.phone,
          maxLength: 10,
          errorText: _phoneError,
          onChanged: (_) {
            if (_phoneError != null) setState(() => _phoneError = null);
          },
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          _errorBanner(_error!),
        ],
        const SizedBox(height: 16),
        FxPrimaryButton(
          key: const Key('payment_pay'),
          label: 'Pay ₹${_money(widget.booking.totalAmount)}',
          loading: _submitting,
          onPressed: _submitting ? null : _startPayment,
        ),
        const SizedBox(height: 12),
        Text(
          'You will be redirected to Cashfree\'s secure checkout.',
          textAlign: TextAlign.center,
          style: FxText.bodySm(color: FxColors.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _errorBanner(String message) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _softRose,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(message, style: FxText.bodySm(color: FxColors.error)),
    );
  }

  Widget _statusView() {
    final status = (_payment?.status ?? '').trim().toUpperCase();
    final (icon, color, background, headline, detail) = switch (status) {
      'SUCCEEDED' => (
        Icons.check_circle_rounded,
        _greenText,
        _softGreen,
        'Payment successful',
        'Your booking is confirmed.',
      ),
      'FAILED' => (
        Icons.error_outline_rounded,
        FxColors.error,
        _softRose,
        'Payment failed',
        'No money was captured. You can try the payment again.',
      ),
      _ => (
        Icons.hourglass_top_rounded,
        _amberText,
        _softAmber,
        'Payment pending',
        'We have not received a final status yet. '
            'It updates automatically — or check again below.',
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FxCard(
          key: const Key('payment_status_card'),
          padding: const EdgeInsets.all(20),
          borderRadius: BorderRadius.circular(18),
          color: background,
          showShadow: false,
          child: Column(
            children: [
              Icon(icon, size: 52, color: color),
              const SizedBox(height: 12),
              Text(
                headline,
                textAlign: TextAlign.center,
                style: FxText.headlineSm(),
              ),
              const SizedBox(height: 6),
              Text(
                detail,
                textAlign: TextAlign.center,
                style: FxText.bodySm(color: FxColors.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _bookingSummaryCard(),
        const SizedBox(height: 12),
        _paymentDetailsCard(status),
        const SizedBox(height: 16),
        if (status == 'FAILED') ...[
          FxPrimaryButton(
            key: const Key('payment_retry'),
            label: 'Try payment again',
            onPressed: _retryFromFailed,
          ),
          const SizedBox(height: 10),
        ],
        if (status == 'PENDING' || status.isEmpty) ...[
          FxSecondaryButton(
            key: const Key('payment_check_status'),
            label: _polling ? 'Checking…' : 'Check status',
            icon: Icons.refresh_rounded,
            onPressed: _polling
                ? null
                : () {
                    _pollAttempts = 0;
                    _pollOnce();
                  },
          ),
          const SizedBox(height: 10),
        ],
        FxSecondaryButton(
          key: const Key('payment_done'),
          label: 'Done',
          onPressed: _finish,
        ),
      ],
    );
  }

  Widget _paymentDetailsCard(String status) {
    final payment = _payment;
    final rows = <(String, String)>[
      if ((payment?.id ?? '').isNotEmpty) ('Payment ID', _shortId(payment!.id)),
      if ((payment?.gatewayPaymentId ?? '').isNotEmpty)
        ('Gateway reference', payment!.gatewayPaymentId!),
      (
        'Amount',
        '₹${_money(payment?.amount ?? widget.booking.totalAmount)}'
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
      border: Border.all(
        color: FxColors.outlineVariant.withValues(alpha: 0.45),
      ),
      child: Column(
        children: [
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(row.$1, style: FxText.bodySm()),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      row.$2,
                      textAlign: TextAlign.right,
                      style: FxText.bodySm(color: FxColors.onSurface),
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
      case 'PENDING':
        return 'Pending';
      default:
        return status.isEmpty ? 'Unknown' : _titleCase(status);
    }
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
