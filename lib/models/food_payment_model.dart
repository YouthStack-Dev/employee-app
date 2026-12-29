/// A MealFleet payment — the union of the two documented shapes:
/// - `PaymentInitOut` (`POST /api/v1/bookings/{id}/payments`): `id`,
///   `payment_session_id`, `checkout_mode`, `checkout_environment`, `amount`,
///   `currency`, `status`.
/// - `PaymentStatusOut` (`GET /api/v1/payments/{id}` and reconcile):
///   `id`, `booking_id`, `gateway_code`, `gateway_order_id`, `amount`,
///   `currency`, `status`, `gateway_payment_id`, `paid_at`, `created_at`.
///
/// Ids and money are strings per the MealFleet contract. Every field stays
/// nullable so an older or partial server response never crashes the app.
class FoodPayment {
  final String? id;
  final String? bookingId;
  final List<String> bookingIds;
  final String? gatewayCode;
  final String? gatewayOrderId;
  final String? paymentSessionId;
  final String? checkoutMode;
  final String? checkoutEnvironment;
  final String? amount;
  final String? currency;
  final String? status;
  final String? gatewayPaymentId;
  final String? paidAt;
  final String? createdAt;

  const FoodPayment({
    this.id,
    this.bookingId,
    this.bookingIds = const <String>[],
    this.gatewayCode,
    this.gatewayOrderId,
    this.paymentSessionId,
    this.checkoutMode,
    this.checkoutEnvironment,
    this.amount,
    this.currency,
    this.status,
    this.gatewayPaymentId,
    this.paidAt,
    this.createdAt,
  });

  factory FoodPayment.fromJson(Map<String, dynamic> json) {
    return FoodPayment(
      id: json['id']?.toString(),
      bookingId: json['booking_id']?.toString(),
      bookingIds: json['booking_ids'] is List
          ? (json['booking_ids'] as List)
                .map((id) => id.toString())
                .where((id) => id.trim().isNotEmpty)
                .toList(growable: false)
          : const <String>[],
      gatewayCode: json['gateway_code']?.toString(),
      gatewayOrderId: json['gateway_order_id']?.toString(),
      paymentSessionId: json['payment_session_id']?.toString(),
      checkoutMode: json['checkout_mode']?.toString(),
      checkoutEnvironment: json['checkout_environment']?.toString(),
      amount: json['amount']?.toString(),
      currency: json['currency']?.toString(),
      status: json['status']?.toString(),
      gatewayPaymentId: json['gateway_payment_id']?.toString(),
      paidAt: json['paid_at']?.toString(),
      createdAt: json['created_at']?.toString(),
    );
  }

  String get _normalizedStatus => (status ?? '').trim().toUpperCase();

  bool get isSucceeded => _normalizedStatus == 'SUCCEEDED';

  bool get isFailed => _normalizedStatus == 'FAILED';

  bool get isExpired => _normalizedStatus == 'EXPIRED';

  bool get isPending => !isSucceeded && !isFailed && !isExpired;

  bool get hasUsableCheckout => (paymentSessionId ?? '').trim().isNotEmpty;

  /// All bookings covered by this payment, including legacy single-booking
  /// payments whose server response has no `booking_ids` array.
  List<String> get coveredBookingIds {
    if (bookingIds.isNotEmpty) return bookingIds;
    final id = (bookingId ?? '').trim();
    return id.isEmpty ? const <String>[] : <String>[id];
  }

  bool get coversMultipleBookings => coveredBookingIds.length > 1;

  FoodPayment copyWith({
    String? id,
    String? bookingId,
    List<String>? bookingIds,
    String? gatewayCode,
    String? gatewayOrderId,
    String? paymentSessionId,
    String? checkoutMode,
    String? checkoutEnvironment,
    String? amount,
    String? currency,
    String? status,
    String? gatewayPaymentId,
    String? paidAt,
    String? createdAt,
  }) {
    return FoodPayment(
      id: id ?? this.id,
      bookingId: bookingId ?? this.bookingId,
      bookingIds: bookingIds ?? this.bookingIds,
      gatewayCode: gatewayCode ?? this.gatewayCode,
      gatewayOrderId: gatewayOrderId ?? this.gatewayOrderId,
      paymentSessionId: paymentSessionId ?? this.paymentSessionId,
      checkoutMode: checkoutMode ?? this.checkoutMode,
      checkoutEnvironment: checkoutEnvironment ?? this.checkoutEnvironment,
      amount: amount ?? this.amount,
      currency: currency ?? this.currency,
      status: status ?? this.status,
      gatewayPaymentId: gatewayPaymentId ?? this.gatewayPaymentId,
      paidAt: paidAt ?? this.paidAt,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
