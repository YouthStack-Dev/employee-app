import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Secure storage for authentication tokens.
///
/// Existing installs are migrated from the legacy SharedPreferences keys on
/// first read. If secure storage is unavailable (for example in widget tests),
/// the legacy store remains a functional fallback instead of breaking login.
class SessionStore {
  SessionStore._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  static const String accessTokenKey = 'access_token';
  static const String refreshTokenKey = 'refresh_token';
  static const String tokenExpiresAtKey = 'token_expires_at';
  static const String pendingResetTenantKey = 'pending_password_reset_tenant';
  static const String pendingResetEmailKey = 'pending_password_reset_email';
  static const String pendingResetPasswordTokenKey =
      'pending_password_set_token';

  /// Authentication/profile keys that must not survive logout or a confirmed
  /// session expiry. Device preferences and resumable payment credentials are
  /// intentionally not included.
  static const List<String> sessionPreferenceKeys = <String>[
    'tenant_id',
    'tenant_name',
    'employee_id',
    'name',
    'email',
    'phone',
    'address',
    'gender',
    'latitude',
    'longitude',
    'raw_employee_data',
    'active_modules',
    'tenant_config',
    'booking_policy',
    'available_tenants',
    'push_registration_id',
    'password_change_required',
  ];

  static Future<String?> _read(String key) async {
    try {
      final secureValue = await _storage.read(key: key);
      if (secureValue != null && secureValue.isNotEmpty) return secureValue;
    } catch (_) {
      // Fall through to legacy storage.
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final legacyValue = prefs.getString(key);
      if (legacyValue == null || legacyValue.isEmpty) return null;
      try {
        await _storage.write(key: key, value: legacyValue);
        await prefs.remove(key);
      } catch (_) {
        // Keep the legacy value if secure storage is unavailable.
      }
      return legacyValue;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> readAccessToken() => _read(accessTokenKey);

  static Future<String?> readRefreshToken() => _read(refreshTokenKey);

  static Future<String?> readTokenExpiresAt() => _read(tokenExpiresAtKey);

  static Future<void> writeTokens({
    required String accessToken,
    String? refreshToken,
    String? tokenExpiresAt,
  }) async {
    final values = <String, String>{
      accessTokenKey: accessToken,
      if (refreshToken != null && refreshToken.isNotEmpty)
        refreshTokenKey: refreshToken,
      if (tokenExpiresAt != null && tokenExpiresAt.isNotEmpty)
        tokenExpiresAtKey: tokenExpiresAt,
    };

    var wroteSecurely = false;
    try {
      for (final entry in values.entries) {
        await _storage.write(key: entry.key, value: entry.value);
      }
      wroteSecurely = true;
    } catch (_) {
      wroteSecurely = false;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      if (wroteSecurely) {
        for (final key in values.keys) {
          await prefs.remove(key);
        }
        if (refreshToken == null || refreshToken.isEmpty) {
          await _storage.delete(key: refreshTokenKey);
          await prefs.remove(refreshTokenKey);
        }
        if (tokenExpiresAt == null || tokenExpiresAt.isEmpty) {
          await _storage.delete(key: tokenExpiresAtKey);
          await prefs.remove(tokenExpiresAtKey);
        }
      } else {
        for (final entry in values.entries) {
          await prefs.setString(entry.key, entry.value);
        }
      }
    } catch (_) {
      // Token storage failure is handled by the caller's auth error path.
    }
  }

  static Future<void> clearTokens() async {
    for (final key in [accessTokenKey, refreshTokenKey, tokenExpiresAtKey]) {
      try {
        await _storage.delete(key: key);
      } catch (_) {}
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in [accessTokenKey, refreshTokenKey, tokenExpiresAtKey]) {
        await prefs.remove(key);
      }
    } catch (_) {}
  }

  static Future<void> migrateLegacyTokens() async {
    await readAccessToken();
    await readRefreshToken();
    await readTokenExpiresAt();
  }

  static Future<void> clearSessionPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in sessionPreferenceKeys) {
        await prefs.remove(key);
      }
    } catch (_) {
      // In-memory state is still cleared by the session coordinator.
    }
  }

  static Future<void> writePendingPasswordReset({
    required String tenantId,
    required String email,
    required String passwordSetToken,
  }) async {
    final values = <String, String>{
      pendingResetTenantKey: tenantId,
      pendingResetEmailKey: email,
      pendingResetPasswordTokenKey: passwordSetToken,
    };
    var wroteSecurely = false;
    try {
      for (final entry in values.entries) {
        await _storage.write(key: entry.key, value: entry.value);
      }
      wroteSecurely = true;
    } catch (_) {
      wroteSecurely = false;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final entry in values.entries) {
        if (wroteSecurely) {
          await prefs.remove(entry.key);
        } else {
          await prefs.setString(entry.key, entry.value);
        }
      }
    } catch (_) {}
  }

  static Future<Map<String, String?>?> readPendingPasswordReset() async {
    final tenantId = await _read(pendingResetTenantKey);
    final email = await _read(pendingResetEmailKey);
    final passwordSetToken = await _read(pendingResetPasswordTokenKey);
    if (tenantId == null ||
        tenantId.isEmpty ||
        email == null ||
        email.isEmpty ||
        passwordSetToken == null ||
        passwordSetToken.isEmpty) {
      return null;
    }
    return {
      'tenant_id': tenantId,
      'email': email,
      'password_set_token': passwordSetToken,
    };
  }

  static Future<void> clearPendingPasswordReset() async {
    for (final key in [
      pendingResetTenantKey,
      pendingResetEmailKey,
      pendingResetPasswordTokenKey,
    ]) {
      try {
        await _storage.delete(key: key);
      } catch (_) {}
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(key);
      } catch (_) {}
    }
  }
}
