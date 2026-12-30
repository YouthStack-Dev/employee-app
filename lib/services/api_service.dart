import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/api_constants.dart';
import '../constants/error_messages.dart';
import '../main.dart';
import 'session_events.dart';
import 'session_store.dart';

/// Thrown only when the refresh token itself is rejected. Network/server
/// failures during refresh must not log the user out.
class RefreshRejectedException implements Exception {
  const RefreshRejectedException(this.cause);
  final Object? cause;
}

class RefreshUnavailableException implements Exception {
  const RefreshUnavailableException(this.cause);
  final Object? cause;
}

/// The server rejected the refresh token. The local session is no longer valid.
class SessionExpiredException implements Exception {
  const SessionExpiredException();

  @override
  String toString() => 'Session expired';
}

/// The session could not be checked because refresh was unavailable or a 401
/// could not be attributed to token expiry. Existing tokens are preserved.
class SessionUnverifiedException implements Exception {
  const SessionUnverifiedException([this.cause]);
  final Object? cause;

  @override
  String toString() => 'Session could not be verified';
}

/// A refreshed session could not complete the retried business request. This is
/// a request failure, not proof that the new session is invalid.
class RequestFailedAfterRefreshException implements Exception {
  const RequestFailedAfterRefreshException(this.cause);
  final Object? cause;
}

String? responseErrorCode(dynamic data) {
  if (data is! Map) return null;
  final detail = data['detail'];
  if (detail is Map) {
    final value = detail['error_code'] ?? detail['code'];
    return value?.toString();
  }
  return data['error_code']?.toString() ?? data['code']?.toString();
}

bool isDefiniteSessionExpiry(DioException e) {
  if (e.error is SessionExpiredException) return true;
  final data = e.response?.data;
  if (AppErrorMessages.isSessionErrorCode(responseErrorCode(data))) return true;
  String? message;
  if (data is Map) {
    final detail = data['detail'];
    message = detail is Map
        ? detail['message']?.toString()
        : detail?.toString();
    message ??= data['message']?.toString();
  } else {
    message = data?.toString();
  }
  return AppErrorMessages.isSessionExpiryMessage(message);
}

DioException _withCause(DioException error, Object cause) {
  return error.copyWith(error: cause);
}

/// Persists tenant/app config returned by auth responses (login, select-tenant,
/// switch-tenant, refresh-token) as raw JSON. Missing keys are skipped, so
/// non-tenant-scoped responses (e.g. admin refresh) are handled gracefully.
Future<void> persistAppConfig(
  Map container, {
  bool clearMissing = false,
}) async {
  final prefs = await SharedPreferences.getInstance();
  for (final key in const [
    'active_modules',
    'tenant_config',
    'booking_policy',
    'available_tenants',
  ]) {
    final hasKey = container.containsKey(key);
    final value = container[key];
    if (value != null) {
      await prefs.setString(key, jsonEncode(value));
    } else if (hasKey || clearMissing) {
      await prefs.remove(key);
    }
  }
}

/// Parses the raw JSON string stored for `active_modules` in SharedPreferences.
/// Returns null when configuration is missing, null, malformed, or not a list;
/// otherwise returns a normalized list of recognized module codes.
List<String>? parseActiveModules(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return null;
    return decoded
        .whereType<String>()
        .map((item) => item.toString().trim().toLowerCase())
        .where((code) => code == 'd2d' || code == 'nodal')
        .toList();
  } catch (_) {
    return null;
  }
}

/// User-friendly error messages based on DioException type.
class ApiError {
  static String getUserMessage(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return AppErrorMessages.timeout;
      case DioExceptionType.connectionError:
        return AppErrorMessages.noInternet;
      case DioExceptionType.badResponse:
        return _parseServerError(e.response);
      case DioExceptionType.cancel:
        return 'Request was cancelled.';
      case DioExceptionType.unknown:
        if (e.error is SocketException) {
          return AppErrorMessages.noInternet;
        }
        return 'Something went wrong. Please try again.';
      default:
        return 'Something went wrong. Please try again.';
    }
  }

  /// Full error resolver: extracts error_code from response and maps to
  /// user-friendly message using AppErrorMessages.
  static String resolve(
    DioException e, {
    required String feature,
    String? fallback,
  }) {
    if (isNetworkError(e)) {
      return getUserMessage(e);
    }
    if (e.error is SessionExpiredException) {
      return AppErrorMessages.sessionExpired;
    }
    if (e.error is SessionUnverifiedException) {
      return AppErrorMessages.sessionUnverified;
    }
    if (e.error is RequestFailedAfterRefreshException) {
      return AppErrorMessages.fromStatusCode(
        e.response?.statusCode,
        context: fallback,
      );
    }

    final statusCode = e.response?.statusCode;
    final data = e.response?.data;
    String? errorCode;
    String? serverMessage;
    int? remainingAttempts;
    String? statusDetail;

    if (data is Map) {
      final detail = data['detail'];
      if (detail is Map) {
        errorCode =
            detail['error_code']?.toString() ?? detail['code']?.toString();
        serverMessage = detail['message']?.toString();
        remainingAttempts = _extractRemainingAttempts(
          detail['details'] ?? detail,
        );
        statusDetail = _extractStatusDetail(detail['details'] ?? detail);
      } else if (detail is String) {
        serverMessage = detail;
      }
      errorCode ??= data['error_code']?.toString() ?? data['code']?.toString();
      serverMessage ??= data['message']?.toString();
      remainingAttempts ??= _extractRemainingAttempts(data['details']);
      statusDetail ??= _extractStatusDetail(data['details']);
    }

    return AppErrorMessages.resolve(
      feature: feature,
      statusCode: statusCode,
      errorCode: errorCode,
      serverMessage: serverMessage,
      remainingAttempts: remainingAttempts,
      statusDetail: statusDetail,
      fallback: fallback,
    );
  }

  static String? _extractStatusDetail(dynamic details) {
    if (details is! Map) return null;
    return details['current_status']?.toString() ??
        details['booking_status']?.toString();
  }

  /// Pulls `remaining_attempts` out of an error `details` payload
  /// (e.g. INVALID_OTP responses include it per the auth API docs).
  static int? _extractRemainingAttempts(dynamic details) {
    if (details is! Map) return null;
    final value = details['remaining_attempts'];
    if (value is int) return value;
    if (value != null) return int.tryParse(value.toString());
    return null;
  }

  static String _parseServerError(Response? response) {
    if (response == null) return 'Something went wrong. Please try again.';
    return AppErrorMessages.fromStatusCode(response.statusCode);
  }

  /// Returns true if this error is a network/connectivity issue (retryable)
  static bool isNetworkError(DioException e) {
    return e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.connectionError ||
        (e.type == DioExceptionType.unknown && e.error is SocketException);
  }

  /// Returns true if this is a server-side error (5xx)
  static bool isServerError(DioException e) {
    final code = e.response?.statusCode ?? 0;
    return code >= 500 && code < 600;
  }
}

class ApiService {
  static Future<String?>? _refreshFuture;

  /// Allows tests to exercise the refresh flow without real network access.
  static Dio? refreshDioOverride;

  /// Lets tests bypass the shared connectivity pre-flight deterministically.
  static bool skipConnectivityCheckForTesting = false;

  late Dio _dio;

  /// Refreshes the access token once across all service instances. Concurrent
  /// 401s share the same refresh request instead of racing each other.
  static Future<String?> refreshAccessToken() {
    final inFlight = _refreshFuture;
    if (inFlight != null) return inFlight;
    final future = _performTokenRefresh();
    _refreshFuture = future;
    future.then(
      (_) {
        if (identical(_refreshFuture, future)) _refreshFuture = null;
      },
      onError: (_, _) {
        if (identical(_refreshFuture, future)) _refreshFuture = null;
      },
    );
    return future;
  }

  static Future<String?> _performTokenRefresh() async {
    final refreshToken = await SessionStore.readRefreshToken();
    if (refreshToken == null || refreshToken.trim().isEmpty) {
      throw const RefreshRejectedException('No refresh token');
    }

    final refreshDio =
        refreshDioOverride ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 10),
            validateStatus: (status) => status != null && status < 500,
          ),
        );

    Response<dynamic> response;
    try {
      response = await refreshDio.post(
        '${ApiConstants.baseUrl}${ApiConstants.refreshToken}',
        data: {'refresh_token': refreshToken},
        options: Options(headers: {'Content-Type': 'application/json'}),
      );
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 401 || status == 403) {
        throw RefreshRejectedException(e);
      }
      throw RefreshUnavailableException(e);
    }

    if (response.statusCode == 401 || response.statusCode == 403) {
      throw RefreshRejectedException(response.data);
    }
    if (response.statusCode != 200 && response.statusCode != 201) {
      throw RefreshUnavailableException(response.statusCode);
    }

    final body = response.data;
    final data = body is Map && body['data'] is Map ? body['data'] : body;
    if (data is! Map || data['access_token'] == null) {
      throw RefreshUnavailableException(
        'Invalid token refresh response format',
      );
    }

    final newAccessToken = data['access_token'].toString();
    final newRefreshToken = data['refresh_token']?.toString();

    final expiresIn = data['expires_in'] ?? data['expiresIn'];
    final expiresInSeconds = expiresIn is num
        ? expiresIn.toInt()
        : int.tryParse(expiresIn?.toString() ?? '');
    String? expiresAt;
    if (expiresInSeconds != null && expiresInSeconds > 0) {
      expiresAt = DateTime.now()
          .add(Duration(seconds: expiresInSeconds))
          .millisecondsSinceEpoch
          .toString();
    }
    await SessionStore.writeTokens(
      accessToken: newAccessToken,
      refreshToken: newRefreshToken,
      tokenExpiresAt: expiresAt,
    );

    await persistAppConfig(data);
    return newAccessToken;
  }

  static Future<void> clearExpiredSession() async {
    await _clearExpiredSession();
  }

  static Future<void>? _sessionClearFuture;

  static Future<void> _clearExpiredSession() {
    final existing = _sessionClearFuture;
    if (existing != null) return existing;
    final future = _performExpiredSessionClear();
    _sessionClearFuture = future;
    future.whenComplete(() {
      if (identical(_sessionClearFuture, future)) _sessionClearFuture = null;
    });
    return future;
  }

  static Future<void> _performExpiredSessionClear() async {
    await SessionStore.clearTokens();
    await SessionStore.clearSessionPreferences();
    await SessionStore.clearPendingPasswordReset();
    if (SessionEvents.onSessionExpired != null) {
      await SessionEvents.notifySessionExpired();
    } else if (SessionEvents.onSessionCleared != null) {
      await SessionEvents.notifySessionCleared();
    } else {
      navigatorKey.currentState?.pushNamedAndRemoveUntil(
        '/login',
        (route) => false,
        arguments: AppErrorMessages.sessionExpired,
      );
    }
  }

  ApiService() {
    _dio = Dio(
      BaseOptions(
        baseUrl: ApiConstants.baseUrl,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 15),
        sendTimeout: const Duration(seconds: 15),
        headers: {'Content-Type': 'application/json'},
      ),
    );

    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          // Connectivity is reported by the non-blocking offline banner. Do
          // not reject requests from a DNS-only pre-check: VPNs, captive
          // portals and briefly slow resolvers can have working internet even
          // when that check reports otherwise. Dio classifies real failures.

          // Pre-auth endpoints (login, OTP, tenant selection, forgot-password)
          // require no Authorization per the API docs. Never attach stale
          // session headers here — a leftover X-Tenant-Id could contradict the
          // tenant_id sent in the request body. (set-password is excluded: it
          // IS an authenticated call.)
          const preAuthPaths = [
            ApiConstants.login,
            ApiConstants.requestOtp,
            ApiConstants.verifyOtp,
            ApiConstants.selectTenant,
            ApiConstants.forgotPassword,
            ApiConstants.forgotPasswordVerify,
            // Manual logout already proceeds locally; a stale token must not
            // turn it into a separate "session expired" navigation event.
            ApiConstants.logout,
          ];
          final isPreAuthEndpoint = preAuthPaths.any(
            (p) => options.path.contains(p),
          );

          if (!isPreAuthEndpoint &&
              options.extra['useStoredSession'] != false) {
            final token = await SessionStore.readAccessToken();
            if (token != null) {
              options.headers['Authorization'] = 'Bearer $token';
            }

            // Attach tenant_id header for all authenticated requests unless the
            // request explicitly opts out (for example, switching tenant).
            final skipTenantHeader = options.extra['skipTenantHeader'] == true;
            final prefs = await SharedPreferences.getInstance();
            final tenantId = prefs.getString('tenant_id');
            if (tenantId != null && !skipTenantHeader) {
              options.headers['X-Tenant-Id'] = tenantId;
            }
          }

          return handler.next(options);
        },
        onError: (DioException e, handler) async {
          final authPaths = [
            ApiConstants.login,
            ApiConstants.requestOtp,
            ApiConstants.verifyOtp,
            ApiConstants.selectTenant,
            ApiConstants.forgotPassword,
            ApiConstants.forgotPasswordVerify,
          ];

          final requestPath = e.requestOptions.path;
          final isAuthEndpoint = authPaths.any((p) => requestPath.contains(p));

          if (isAuthEndpoint) {
            return handler.next(e);
          }

          if (e.response?.statusCode == 401 &&
              e.requestOptions.extra['_retry'] != true) {
            e.requestOptions.extra['_retry'] = true;
            final definiteExpiry = isDefiniteSessionExpiry(e);
            try {
              // A 401 on an authenticated request is an authentication
              // challenge, even when an intermediary has replaced its body.
              // Try one shared refresh rather than guessing that it expired.
              final newAccessToken = await refreshAccessToken();
              if (newAccessToken == null) {
                await _clearExpiredSession();
                return handler.reject(
                  _withCause(e, const SessionExpiredException()),
                );
              }

              final options = e.requestOptions;
              options.headers['Authorization'] = 'Bearer $newAccessToken';
              try {
                final retryResponse = await _dio.fetch(options);
                return handler.resolve(retryResponse);
              } catch (retryError) {
                // A failed retry is a request failure, not proof that the
                // refreshed session is invalid. Preserve the new tokens.
                if (retryError is DioException) {
                  if (retryError.response?.statusCode == 401) {
                    return handler.reject(
                      _withCause(
                        retryError,
                        const SessionUnverifiedException(
                          'The server rejected the request after refresh',
                        ),
                      ),
                    );
                  }
                  return handler.next(retryError);
                }
                return handler.next(
                  _withCause(e, RequestFailedAfterRefreshException(retryError)),
                );
              }
            } on RefreshRejectedException catch (cause) {
              // A missing refresh token only proves expiry when the original
              // response explicitly said so. Otherwise this is unverifiable.
              if (!definiteExpiry &&
                  cause.cause is String &&
                  cause.cause == 'No refresh token') {
                return handler.reject(
                  _withCause(e, SessionUnverifiedException(cause.cause)),
                );
              }
              await _clearExpiredSession();
              return handler.reject(
                _withCause(e, const SessionExpiredException()),
              );
            } catch (cause) {
              // Refresh unavailable (network/5xx): keep the existing session
              // and give the UI a truthful, retryable explanation.
              return handler.reject(
                _withCause(e, SessionUnverifiedException(cause)),
              );
            }
          }

          if (e.response?.statusCode == 401 && e.error == null) {
            // A 401 that remains after a successful refresh, or arrives from a
            // custom client, must not be mislabeled as an expired session.
            return handler.next(
              _withCause(e, const SessionUnverifiedException()),
            );
          }
          return handler.next(e);
        },
      ),
    );
  }

  Dio get dio => _dio;
}
