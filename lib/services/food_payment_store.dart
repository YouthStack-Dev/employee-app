import 'package:shared_preferences/shared_preferences.dart';

/// Small on-device store for one in-flight payment attempt per booking.
///
/// The MealFleet API is the source of truth for payment state. This store only
/// prevents avoidable duplicate checkout sessions when the user backgrounds the
/// app, navigates away, or retries after an unknown network outcome. Failures
/// are intentionally swallowed so payment screens also work in tests and on
/// platforms where preferences are unavailable.
class FoodPaymentStore {
  FoodPaymentStore._();

  static String _scope(String bookingId) => 'food_payment_${bookingId.trim()}';

  static Future<String?> readPaymentId(String bookingId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('${_scope(bookingId)}_id');
    } catch (_) {
      return null;
    }
  }

  static Future<void> savePaymentId(String bookingId, String paymentId) async {
    if (bookingId.trim().isEmpty || paymentId.trim().isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('${_scope(bookingId)}_id', paymentId.trim());
    } catch (_) {
      // Persistence is best-effort only.
    }
  }

  static Future<String?> readIdempotencyKey(String bookingId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('${_scope(bookingId)}_key');
    } catch (_) {
      return null;
    }
  }

  static Future<String?> readIdempotencyPhone(String bookingId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('${_scope(bookingId)}_phone');
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveIdempotencyAttempt({
    required String bookingId,
    required String key,
    required String phone,
  }) async {
    if (bookingId.trim().isEmpty || key.trim().isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('${_scope(bookingId)}_key', key.trim());
      await prefs.setString('${_scope(bookingId)}_phone', phone.trim());
    } catch (_) {
      // Persistence is best-effort only.
    }
  }

  static Future<void> clearIdempotencyAttempt(String bookingId) async {
    if (bookingId.trim().isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('${_scope(bookingId)}_key');
      await prefs.remove('${_scope(bookingId)}_phone');
    } catch (_) {
      // Persistence is best-effort only.
    }
  }

  static Future<void> clearAttempt(String bookingId) async {
    if (bookingId.trim().isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('${_scope(bookingId)}_key');
      await prefs.remove('${_scope(bookingId)}_phone');
      await prefs.remove('${_scope(bookingId)}_id');
    } catch (_) {
      // Persistence is best-effort only.
    }
  }
}
