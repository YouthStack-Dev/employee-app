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
    // Tolerant parsing: the window may arrive under snake_case or camelCase
    // keys, and may be nested under a `window` object.
    final nested = json['window'];
    final nestedMap = nested is Map ? Map<String, dynamic>.from(nested) : null;
    String? pick(List<String> keys, [Map<String, dynamic>? source]) {
      for (final key in keys) {
        final value = (source ?? json)[key];
        if (value != null && value.toString().isNotEmpty) {
          return value.toString();
        }
      }
      return null;
    }

    return ActiveDeliveryWindow(
      officeId: pick(const ['office_id', 'officeId']),
      mealType: pick(const ['meal_type', 'mealType']),
      windowStart: pick(
        const ['window_start', 'windowStart', 'start_time', 'start'],
        nestedMap,
      ),
      windowEnd: pick(
        const ['window_end', 'windowEnd', 'end_time', 'end'],
        nestedMap,
      ),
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
