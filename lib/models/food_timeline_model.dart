/// One event returned by `GET /api/v1/bookings/{id}/timeline`.
class FoodBookingTimelineEvent {
  final String? id;
  final String? eventType;
  final String? fromStatus;
  final String? toStatus;
  final String? actorType;
  final String? occurredAt;
  final Map<String, dynamic>? details;

  const FoodBookingTimelineEvent({
    this.id,
    this.eventType,
    this.fromStatus,
    this.toStatus,
    this.actorType,
    this.occurredAt,
    this.details,
  });

  factory FoodBookingTimelineEvent.fromJson(Map<String, dynamic> json) {
    return FoodBookingTimelineEvent(
      id: json['id']?.toString(),
      eventType: json['event_type']?.toString(),
      fromStatus: json['from_status']?.toString(),
      toStatus: json['to_status']?.toString(),
      actorType: json['actor_type']?.toString(),
      occurredAt: json['occurred_at']?.toString(),
      details: json['details'] is Map
          ? Map<String, dynamic>.from(json['details'] as Map)
          : null,
    );
  }
}

/// One refund returned by `GET /api/v1/bookings/{id}/refunds`.
class FoodRefund {
  final String? id;
  final String? bookingId;
  final String? paymentId;
  final String? refundType;
  final String? gatewayCode;
  final String? gatewayRefundId;
  final String? amount;
  final String? currency;
  final String? status;
  final String? reason;
  final String? companyCreditReference;
  final String? providerStatusDescription;
  final String? refundArn;
  final String? processedAt;
  final String? createdAt;

  const FoodRefund({
    this.id,
    this.bookingId,
    this.paymentId,
    this.refundType,
    this.gatewayCode,
    this.gatewayRefundId,
    this.amount,
    this.currency,
    this.status,
    this.reason,
    this.companyCreditReference,
    this.providerStatusDescription,
    this.refundArn,
    this.processedAt,
    this.createdAt,
  });

  factory FoodRefund.fromJson(Map<String, dynamic> json) {
    return FoodRefund(
      id: json['id']?.toString(),
      bookingId: json['booking_id']?.toString(),
      paymentId: json['payment_id']?.toString(),
      refundType: json['refund_type']?.toString(),
      gatewayCode: json['gateway_code']?.toString(),
      gatewayRefundId: json['gateway_refund_id']?.toString(),
      amount: json['amount']?.toString(),
      currency: json['currency']?.toString(),
      status: json['status']?.toString(),
      reason: json['reason']?.toString(),
      companyCreditReference: json['company_credit_reference']?.toString(),
      providerStatusDescription: json['provider_status_description']
          ?.toString(),
      refundArn: json['refund_arn']?.toString(),
      processedAt: json['processed_at']?.toString(),
      createdAt: json['created_at']?.toString(),
    );
  }
}
