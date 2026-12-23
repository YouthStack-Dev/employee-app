/// A MealFleet payment — the union of the two documented shapes:
/// - `PaymentInitOut` (POST /api/v1/bookings/{id}/payments): `id`,
///   `payment_session_id`, `checkout_mode`, `checkout_environment`, `amount`,
///   `currency`, `status`.
/// - `PaymentOut` (GET /api/v1/payments/{id}): `id`, `booking_id`, `amount`,
///   `currency`, `status`, `gateway_payment_id`, `paid_at`.
///
/// Ids and money are **strings** per the MealFleet contract and every field
/// is nullable: nothing is defaulted client-side. [status] is one of
/// `PENDING`, `SUCCEEDED`, `FAILED`.
class FoodPayment {
  final String? id;
  final String? bookingId;
  final String? paymentSessionId;
  final String? checkoutMode;
  final String? checkoutEnvironment;
  final String? amount;
  final String? currency;
  final String? status;
  final String? gatewayPaymentId;
  final String? paidAt;

  const FoodPayment({
    this.id,
    this.bookingId,
    this.paymentSessionId,
    this.checkoutMode,
    this.checkoutEnvironment,
    this.amount,
    this.currency,
    this.status,
    this.gatewayPaymentId,
    this.paidAt,
  });

  factory FoodPayment.fromJson(Map<String, dynamic> json) {
    return FoodPayment(
      id: json['id']?.toString(),
      bookingId: json['booking_id']?.toString(),
      paymentSessionId: json['payment_session_id']?.toString(),
      checkoutMode: json['checkout_mode']?.toString(),
      checkoutEnvironment: json['checkout_environment']?.toString(),
      amount: json['amount']?.toString(),
      currency: json['currency']?.toString(),
      status: json['status']?.toString(),
      gatewayPaymentId: json['gateway_payment_id']?.toString(),
      paidAt: json['paid_at']?.toString(),
    );
  }

  FoodPayment copyWith({
    String? id,
    String? bookingId,
    String? paymentSessionId,
    String? checkoutMode,
    String? checkoutEnvironment,
    String? amount,
    String? currency,
    String? status,
    String? gatewayPaymentId,
    String? paidAt,
  }) {
    return FoodPayment(
      id: id ?? this.id,
      bookingId: bookingId ?? this.bookingId,
      paymentSessionId: paymentSessionId ?? this.paymentSessionId,
      checkoutMode: checkoutMode ?? this.checkoutMode,
      checkoutEnvironment: checkoutEnvironment ?? this.checkoutEnvironment,
      amount: amount ?? this.amount,
      currency: currency ?? this.currency,
      status: status ?? this.status,
      gatewayPaymentId: gatewayPaymentId ?? this.gatewayPaymentId,
      paidAt: paidAt ?? this.paidAt,
    );
  }
}
