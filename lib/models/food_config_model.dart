/// Effective delivery window for one office and meal slot
/// (`ActiveDeliveryWindowOut` — *"office overrides the `*` tenant default"*).
///
/// The spec marks all four fields required, but this model keeps them
/// nullable and applies **no client-side defaults**: the app must display
/// only what the server actually sent.
class ActiveDeliveryWindow {
  final String? officeId;
  final String? mealType;
  final String? windowStart;
  final String? windowEnd;

  const ActiveDeliveryWindow({
    this.officeId,
    this.mealType,
    this.windowStart,
    this.windowEnd,
  });

  factory ActiveDeliveryWindow.fromJson(Map<String, dynamic> json) {
    return ActiveDeliveryWindow(
      officeId: json['office_id']?.toString(),
      mealType: json['meal_type']?.toString(),
      windowStart: json['window_start']?.toString(),
      windowEnd: json['window_end']?.toString(),
    );
  }

  ActiveDeliveryWindow copyWith({
    String? officeId,
    String? mealType,
    String? windowStart,
    String? windowEnd,
  }) {
    return ActiveDeliveryWindow(
      officeId: officeId ?? this.officeId,
      mealType: mealType ?? this.mealType,
      windowStart: windowStart ?? this.windowStart,
      windowEnd: windowEnd ?? this.windowEnd,
    );
  }
}
