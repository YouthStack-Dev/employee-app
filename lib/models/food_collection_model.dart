/// Pickup / collection details for a booking (`MealCollectionOut`).
///
/// Tokens are deprecated for pickup: the employee identifies their food box
/// by the 4-character `box_code` carried on the booking. Collection status
/// and timestamps come from `GET /bookings/{id}/collection`.
class FoodCollection {
  final String? bookingId;
  final String? status;
  final String? serviceDate;
  final String? mealType;
  final String? windowStart;
  final String? windowEnd;
  final String? collectionDeadline;
  final int? gracePeriodMinutes;
  final String? collectedAt;
  final String? noShowAt;
  final String? noShowNote;

  const FoodCollection({
    this.bookingId,
    this.status,
    this.serviceDate,
    this.mealType,
    this.windowStart,
    this.windowEnd,
    this.collectionDeadline,
    this.gracePeriodMinutes,
    this.collectedAt,
    this.noShowAt,
    this.noShowNote,
  });

  factory FoodCollection.fromJson(Map<String, dynamic> json) {
    return FoodCollection(
      bookingId: json['booking_id']?.toString(),
      status: json['status']?.toString(),
      serviceDate: json['service_date']?.toString(),
      mealType: json['meal_type']?.toString(),
      windowStart: json['window_start']?.toString(),
      windowEnd: json['window_end']?.toString(),
      collectionDeadline: json['collection_deadline']?.toString(),
      gracePeriodMinutes: json['grace_period_minutes'] is int
          ? json['grace_period_minutes'] as int
          : int.tryParse(json['grace_period_minutes']?.toString() ?? ''),
      collectedAt: json['collected_at']?.toString(),
      noShowAt: json['no_show_at']?.toString(),
      noShowNote: json['no_show_note']?.toString(),
    );
  }

  FoodCollection copyWith({
    String? bookingId,
    String? status,
    String? serviceDate,
    String? mealType,
    String? windowStart,
    String? windowEnd,
    String? collectionDeadline,
    int? gracePeriodMinutes,
    String? collectedAt,
    String? noShowAt,
    String? noShowNote,
  }) {
    return FoodCollection(
      bookingId: bookingId ?? this.bookingId,
      status: status ?? this.status,
      serviceDate: serviceDate ?? this.serviceDate,
      mealType: mealType ?? this.mealType,
      windowStart: windowStart ?? this.windowStart,
      windowEnd: windowEnd ?? this.windowEnd,
      collectionDeadline: collectionDeadline ?? this.collectionDeadline,
      gracePeriodMinutes: gracePeriodMinutes ?? this.gracePeriodMinutes,
      collectedAt: collectedAt ?? this.collectedAt,
      noShowAt: noShowAt ?? this.noShowAt,
      noShowNote: noShowNote ?? this.noShowNote,
    );
  }
}
