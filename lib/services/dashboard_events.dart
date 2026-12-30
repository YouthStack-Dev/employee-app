import 'package:flutter/material.dart';

/// A dashboard notification with a unique identity, so repeating the same
/// success message still reaches an already-mounted dashboard.
class DashboardMessage {
  const DashboardMessage({
    required this.id,
    required this.text,
    this.refreshBookings = false,
  });

  final int id;
  final String text;
  final bool refreshBookings;
}

class DashboardEvents {
  DashboardEvents._();

  static final ValueNotifier<DashboardMessage?> current =
      ValueNotifier<DashboardMessage?>(null);
  static int _nextId = 0;

  static void showBookingSuccess(String message) {
    _show(message, refreshBookings: true);
  }

  static void showMessage(String message) {
    _show(message);
  }

  static void _show(String message, {bool refreshBookings = false}) {
    final text = message.trim();
    if (text.isEmpty) return;
    current.value = DashboardMessage(
      id: ++_nextId,
      text: text,
      refreshBookings: refreshBookings,
    );
  }

  static DashboardMessage? consume() {
    final message = current.value;
    if (message != null) current.value = null;
    return message;
  }

  static void resetForTesting() {
    current.value = null;
  }
}

/// Returns to the existing authenticated dashboard instead of creating another
/// dashboard route. The app's authenticated home is always the first route.
void returnToDashboard(BuildContext context, {String? bookingSuccessMessage}) {
  if (bookingSuccessMessage != null &&
      bookingSuccessMessage.trim().isNotEmpty) {
    DashboardEvents.showBookingSuccess(bookingSuccessMessage);
  }
  Navigator.of(context).popUntil((route) => route.isFirst);
}
