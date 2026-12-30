import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/api_constants.dart';
import '../constants/error_messages.dart';
import '../models/user_model.dart';
import 'api_service.dart';
import 'session_store.dart';

/// Helper to extract user-friendly error from DioException for auth endpoints.
String _authError(DioException e, String fallback) {
  return ApiError.resolve(e, feature: 'auth', fallback: fallback);
}

String _sessionError(DioException e, String fallback) {
  return ApiError.resolve(e, feature: 'session', fallback: fallback);
}

class AuthService {
  static const List<String> sessionKeys = SessionStore.sessionPreferenceKeys;

  final ApiService _apiService;

  AuthService({ApiService? apiService})
    : _apiService = apiService ?? ApiService();

  Future<void> _writeOrRemove(
    SharedPreferences prefs,
    String key,
    String? value,
  ) async {
    if (value == null || value.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, value);
    }
  }

  String _canonicalTenantId(dynamic user, String fallback) {
    if (user is Map) {
      final direct = user['tenant_id']?.toString();
      if (direct != null && direct.trim().isNotEmpty) return direct.trim();
      final tenant = user['tenant'];
      if (tenant is Map) {
        final value = tenant['id'] ?? tenant['tenant_id'];
        if (value != null && value.toString().trim().isNotEmpty) {
          return value.toString().trim();
        }
      }
      final employee = user['employee'];
      if (employee is Map) {
        final value = employee['tenant_id'];
        if (value != null && value.toString().trim().isNotEmpty) {
          return value.toString().trim();
        }
      }
    }
    return fallback.trim();
  }

  /// Persists profile/config data returned by login, select-tenant,
  /// switch-tenant and forgot-password-verify responses. Missing profile fields
  /// are removed so data from a previous user or tenant never leaks.
  Future<void> _persistProfile(
    SharedPreferences prefs,
    dynamic user,
    String fallbackTenantId,
  ) async {
    final tenantId = _canonicalTenantId(user, fallbackTenantId);
    await _writeOrRemove(prefs, 'tenant_id', tenantId);
    if (tenantId.trim().isNotEmpty) {
      // Kept outside the session keys so an expiry/logout does not force the
      // employee to type their organization ID again.
      await prefs.setString('last_tenant_id', tenantId.trim());
    }

    Map<String, dynamic>? employee;
    Map<String, dynamic>? tenant;
    if (user is Map) {
      final rawEmployee = user['employee'];
      if (rawEmployee is Map) {
        employee = Map<String, dynamic>.from(rawEmployee);
      }
      final rawTenant = user['tenant'];
      if (rawTenant is Map) {
        tenant = Map<String, dynamic>.from(rawTenant);
      }
    }

    await _writeOrRemove(
      prefs,
      'employee_id',
      employee?['employee_id']?.toString(),
    );
    await _writeOrRemove(prefs, 'gender', employee?['gender']?.toString());
    await _writeOrRemove(prefs, 'name', employee?['name']?.toString());
    await _writeOrRemove(prefs, 'email', employee?['email']?.toString());
    final phone =
        employee?['contact_number'] ??
        employee?['phone_number'] ??
        employee?['phone'];
    await _writeOrRemove(prefs, 'phone', phone?.toString());
    final address = employee?['address'] ?? employee?['home_address'];
    await _writeOrRemove(prefs, 'address', address?.toString());
    await _writeOrRemove(
      prefs,
      'raw_employee_data',
      employee == null ? null : jsonEncode(employee),
    );
    await _writeOrRemove(prefs, 'tenant_name', tenant?['name']?.toString());

    final latitude = employee?['latitude'] ?? tenant?['latitude'];
    final longitude = employee?['longitude'] ?? tenant?['longitude'];
    await _writeOrRemove(prefs, 'latitude', latitude?.toString());
    await _writeOrRemove(prefs, 'longitude', longitude?.toString());

    if (user is Map) {
      await persistAppConfig(user, clearMissing: true);
    } else {
      await persistAppConfig(const <String, dynamic>{}, clearMissing: true);
    }
  }

  String? _validateAuthPayload(dynamic data) {
    if (data is! Map) return 'Invalid response from server';
    final accessToken = data['access_token'];
    final user = data['user'];
    if (accessToken == null || accessToken.toString().trim().isEmpty) {
      return 'Authentication token missing from server response';
    }
    if (user is! Map) return 'User profile missing from server response';
    final employee = user['employee'];
    if (employee is! Map || employee['employee_id'] == null) {
      return 'Employee profile missing from server response';
    }
    return null;
  }

  Future<void> _persistTokens(SharedPreferences prefs, dynamic data) async {
    if (data is! Map) return;
    final accessToken = data['access_token'];
    final refreshToken = data['refresh_token'];
    final expiresIn = data['expires_in'] ?? data['expiresIn'];
    final seconds = expiresIn is num
        ? expiresIn.toInt()
        : int.tryParse(expiresIn?.toString() ?? '');
    String? expiresAt;
    if (seconds != null && seconds > 0) {
      expiresAt = DateTime.now()
          .add(Duration(seconds: seconds))
          .millisecondsSinceEpoch
          .toString();
    }
    if (accessToken != null) {
      await SessionStore.writeTokens(
        accessToken: accessToken.toString(),
        refreshToken: refreshToken?.toString(),
        tokenExpiresAt: expiresAt,
      );
    }
  }

  Future<Map<String, dynamic>> login(
    String tenantId,
    String username,
    String password,
  ) async {
    try {
      final response = await _apiService.dio.post(
        ApiConstants.login,
        data: {
          'tenant_id': tenantId,
          'username': username,
          'password': password,
          'login_source': 'app',
        },
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = response.data['data'];
        final validationError = _validateAuthPayload(data);
        if (validationError != null) {
          return {'success': false, 'error': AppErrorMessages.loginFailed};
        }

        final prefs = await SharedPreferences.getInstance();
        await _persistTokens(prefs, data);
        await _persistProfile(prefs, data['user'], tenantId);
        await prefs.remove('password_change_required');

        return {
          'success': true,
          'user': User.fromJson(Map<String, dynamic>.from(data)),
          'access_token': data['access_token'],
        };
      }
      return {'success': false, 'error': 'Login failed'};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': _authError(e, AppErrorMessages.loginFailed),
      };
    } catch (_) {
      return {'success': false, 'error': AppErrorMessages.loginFailed};
    }
  }

  Future<Map<String, dynamic>> sendOtp(String phoneNumber) async {
    try {
      final response = await _apiService.dio.post(
        ApiConstants.requestOtp,
        data: {'username': phoneNumber},
      );

      if (response.statusCode == 200) {
        if (response.data['data'] == null) {
          return {'success': false, 'error': 'Empty response from server'};
        }
        return {'success': true, 'data': response.data['data']};
      }
      return {'success': false, 'error': 'Failed to send OTP'};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': _authError(e, AppErrorMessages.otpFailed),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  Future<Map<String, dynamic>> verifyOtp(String phoneNumber, String otp) async {
    try {
      final response = await _apiService.dio.post(
        ApiConstants.verifyOtp,
        data: {'username': phoneNumber, 'otp': otp},
      );

      if (response.statusCode == 200) {
        final data = response.data['data'];
        if (data is! Map) {
          return {'success': false, 'error': 'Empty response from server'};
        }
        return {'success': true, 'data': Map<String, dynamic>.from(data)};
      }
      return {'success': false, 'error': 'Invalid OTP'};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': _authError(
          e,
          'OTP verification failed. Please request a new OTP and try again.',
        ),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  Future<Map<String, dynamic>> selectTenant(
    String preAuthToken,
    String tenantId,
  ) async {
    try {
      final response = await _apiService.dio.post(
        ApiConstants.selectTenant,
        options: Options(headers: {'X-Pre-Auth-Token': preAuthToken}),
        data: {'tenant_id': tenantId},
      );

      if (response.statusCode == 200) {
        final data = response.data['data'];
        final validationError = _validateAuthPayload(data);
        if (validationError != null) {
          return {'success': false, 'error': validationError};
        }

        final prefs = await SharedPreferences.getInstance();
        await _persistTokens(prefs, data);
        await _persistProfile(prefs, data['user'], tenantId);
        await prefs.remove('password_change_required');

        return {
          'success': true,
          'user': User.fromJson(Map<String, dynamic>.from(data)),
          'access_token': data['access_token'],
        };
      }
      return {'success': false, 'error': 'Failed to select tenant'};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': _authError(
          e,
          'Failed to select organization. Please try again.',
        ),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// POST /api/v1/app/auth/employee/switch-tenant
  /// Switches tenant without re-authentication (Bearer attached by ApiService).
  /// The target tenant is sent explicitly and the stale tenant header is
  /// suppressed so the request cannot contradict its own body.
  Future<Map<String, dynamic>> switchTenant(String tenantId) async {
    try {
      final response = await _apiService.dio.post(
        ApiConstants.switchTenant,
        data: {'tenant_id': tenantId},
        options: Options(
          headers: {'X-Tenant-Id': tenantId},
          extra: {'skipTenantHeader': true},
        ),
      );

      if (response.statusCode == 200) {
        final data = response.data['data'];
        final validationError = _validateAuthPayload(data);
        if (validationError != null) {
          return {'success': false, 'error': validationError};
        }

        final prefs = await SharedPreferences.getInstance();
        await _persistTokens(prefs, data);
        await _persistProfile(prefs, data['user'], tenantId);
        await prefs.remove('password_change_required');

        return {
          'success': true,
          'user': User.fromJson(Map<String, dynamic>.from(data)),
          'access_token': data['access_token'],
        };
      }
      return {'success': false, 'error': 'Failed to switch organization'};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': _sessionError(
          e,
          'Failed to switch organization. Please try again.',
        ),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  // ---------------- Forgot password flow ----------------

  /// Step 1 — POST /api/v1/app/auth/employee/forgot-password
  /// Body: {tenant_id, email}. Always returns a generic message (enum-safe).
  Future<Map<String, dynamic>> forgotPassword(
    String tenantId,
    String email,
  ) async {
    try {
      final response = await _apiService.dio.post(
        ApiConstants.forgotPassword,
        data: {'tenant_id': tenantId, 'email': email},
      );
      if (response.statusCode == 200 || response.statusCode == 201) {
        return {
          'success': true,
          'message': response.data is Map ? response.data['message'] : null,
        };
      }
      return {'success': false, 'error': 'Failed to send reset OTP'};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': _parseError(e, 'Failed to send reset OTP'),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// Step 2 — POST /api/v1/app/auth/employee/forgot-password/verify.
  /// The issued token is only used to authenticate the password update. The
  /// `password_change_required` marker prevents cold-start auto-login until the
  /// new password has actually been set.
  Future<Map<String, dynamic>> verifyForgotPassword(
    String tenantId,
    String email,
    String otp,
  ) async {
    try {
      final response = await _apiService.dio.post(
        ApiConstants.forgotPasswordVerify,
        data: {'tenant_id': tenantId, 'email': email, 'otp': otp},
      );
      if (response.statusCode == 200) {
        final data = response.data['data'];
        if (data is! Map) {
          return {'success': false, 'error': 'Empty response from server'};
        }
        final validationError = _validateAuthPayload(data);
        if (validationError != null) {
          return {'success': false, 'error': validationError};
        }

        final prefs = await SharedPreferences.getInstance();
        await _persistTokens(prefs, data);
        await _persistProfile(prefs, data['user'], tenantId);
        final passwordSetToken = data['password_set_token']?.toString();
        await prefs.setBool('password_change_required', true);
        if (passwordSetToken != null && passwordSetToken.isNotEmpty) {
          await SessionStore.writePendingPasswordReset(
            tenantId: tenantId,
            email: email,
            passwordSetToken: passwordSetToken,
          );
        }

        return {
          'success': true,
          'user': User.fromJson(Map<String, dynamic>.from(data)),
          'password_set_token': passwordSetToken,
        };
      }
      return {'success': false, 'error': 'Invalid OTP'};
    } on DioException catch (e) {
      return {'success': false, 'error': _parseError(e, 'Invalid OTP')};
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// Step 3 — PUT /api/v1/app/auth/employee/password (Bearer).
  /// Body per API docs: {password_set_token, new_password}. The confirm value
  /// is validated client-side only — it is not part of the request contract.
  Future<Map<String, dynamic>> setNewPassword({
    required String passwordSetToken,
    required String newPassword,
    required String confirmPassword,
  }) async {
    if (newPassword != confirmPassword) {
      return {'success': false, 'error': 'Passwords do not match'};
    }
    try {
      final response = await _apiService.dio.put(
        ApiConstants.setPassword,
        data: {
          'password_set_token': passwordSetToken,
          'new_password': newPassword,
        },
      );
      if (response.statusCode == 200 || response.statusCode == 201) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('password_change_required');
        await SessionStore.clearPendingPasswordReset();
        return {
          'success': true,
          'message': response.data is Map ? response.data['message'] : null,
        };
      }
      return {'success': false, 'error': 'Failed to set password'};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': _sessionError(e, 'Failed to set password'),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// Shared error extractor for the fleet-manager response envelope.
  String _parseError(DioException e, String fallback) {
    return ApiError.resolve(e, feature: 'auth', fallback: fallback);
  }

  /// Clears only authentication/session data. User preferences and in-flight
  /// payment credentials are intentionally preserved.
  Future<void> logout() async {
    // Best-effort server-side session and refresh-token revocation. Capture
    // the current credentials so background cleanup cannot accidentally revoke
    // a newer login that starts immediately after the user signs out.
    final accessToken = await SessionStore.readAccessToken();
    final prefs = await SharedPreferences.getInstance();
    final tenantId = prefs.getString('tenant_id');
    try {
      await _apiService.dio
          .post(
            ApiConstants.logout,
            options: Options(
              headers: {
                if (accessToken != null && accessToken.isNotEmpty)
                  'Authorization': 'Bearer $accessToken',
                if (tenantId != null && tenantId.isNotEmpty)
                  'X-Tenant-Id': tenantId,
              },
              extra: {'useStoredSession': false},
            ),
          )
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      // Local logout must still succeed when the network is unavailable.
    }
    await SessionStore.clearTokens();
    await SessionStore.clearPendingPasswordReset();
    for (final key in sessionKeys) {
      await prefs.remove(key);
    }
  }
}
