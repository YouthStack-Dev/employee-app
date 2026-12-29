import 'dart:async';

/// Coordinates forced session teardown across services and providers.
///
/// API interceptors cannot depend on `AuthProvider` without creating a circular
/// import, so they call this hook when a refresh token is definitively invalid.
class SessionEvents {
  SessionEvents._();

  static FutureOr<void> Function()? onSessionCleared;

  static Future<void> notifySessionCleared() async {
    final callback = onSessionCleared;
    if (callback != null) {
      await callback();
    }
  }
}
