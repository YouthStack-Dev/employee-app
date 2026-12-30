import 'dart:async';

/// Coordinates forced session teardown across services and providers.
///
/// API interceptors cannot depend on `AuthProvider` without creating a circular
/// import, so they call this hook when a refresh token is definitively invalid.
class SessionEvents {
  SessionEvents._();

  static FutureOr<void> Function()? onSessionCleared;
  static FutureOr<void> Function()? onSessionExpired;

  static Future<void> notifySessionCleared() async {
    final callback = onSessionCleared;
    if (callback != null) {
      await callback();
    }
  }

  /// Called only after a refresh token was definitively rejected. Manual logout
  /// continues to use [notifySessionCleared], so its copy stays neutral.
  static Future<void> notifySessionExpired() async {
    final callback = onSessionExpired;
    if (callback != null) {
      await callback();
    } else {
      await notifySessionCleared();
    }
  }
}
