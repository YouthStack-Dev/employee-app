/// One cancellation request for a confirmed booking
/// (`CancellationRequestOut`).
///
/// Confirmed bookings are cancelled through vendor review: the employee
/// submits a reason and the vendor approves or rejects it. Every field stays
/// nullable so missing server fields are never invented client-side.
class FoodCancellationRequest {
  final String? id;
  final String? bookingId;
  final String? employeeId;
  final String? reason;
  final String? status;
  final String? vendorResponse;
  final String? refundId;
  final String? requestedAt;
  final String? reviewedAt;

  const FoodCancellationRequest({
    this.id,
    this.bookingId,
    this.employeeId,
    this.reason,
    this.status,
    this.vendorResponse,
    this.refundId,
    this.requestedAt,
    this.reviewedAt,
  });

  factory FoodCancellationRequest.fromJson(Map<String, dynamic> json) {
    return FoodCancellationRequest(
      id: json['id']?.toString(),
      bookingId: json['booking_id']?.toString(),
      employeeId: json['employee_id']?.toString(),
      reason: json['reason']?.toString(),
      status: json['status']?.toString(),
      vendorResponse: json['vendor_response']?.toString(),
      refundId: json['refund_id']?.toString(),
      requestedAt: json['requested_at']?.toString(),
      reviewedAt: json['reviewed_at']?.toString(),
    );
  }

  FoodCancellationRequest copyWith({
    String? id,
    String? bookingId,
    String? employeeId,
    String? reason,
    String? status,
    String? vendorResponse,
    String? refundId,
    String? requestedAt,
    String? reviewedAt,
  }) {
    return FoodCancellationRequest(
      id: id ?? this.id,
      bookingId: bookingId ?? this.bookingId,
      employeeId: employeeId ?? this.employeeId,
      reason: reason ?? this.reason,
      status: status ?? this.status,
      vendorResponse: vendorResponse ?? this.vendorResponse,
      refundId: refundId ?? this.refundId,
      requestedAt: requestedAt ?? this.requestedAt,
      reviewedAt: reviewedAt ?? this.reviewedAt,
    );
  }
}
