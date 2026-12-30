import 'package:dio/dio.dart';
import 'package:employee_flutter/constants/error_messages.dart';
import 'package:employee_flutter/services/api_service.dart';
import 'package:flutter_test/flutter_test.dart';

DioException _serverError(
  int? status,
  dynamic body, {
  Object? cause,
  String path = '/api/v1/app/bookings',
}) {
  final options = RequestOptions(path: path);
  return DioException(
    requestOptions: options,
    response: Response(requestOptions: options, statusCode: status, data: body),
    type: DioExceptionType.badResponse,
    error: cause,
  );
}

void main() {
  group('Session expiry resolution', () {
    test('explicit session error codes map to sessionExpired', () {
      for (final code in const [
        'TOKEN_EXPIRED',
        'INVALID_TOKEN',
        'TOKEN_INVALID',
        'SESSION_EXPIRED',
        'UNAUTHENTICATED',
        'NOT_AUTHENTICATED',
      ]) {
        expect(AppErrorMessages.isSessionErrorCode(code), isTrue, reason: code);
        expect(
          AppErrorMessages.resolve(
            feature: 'booking',
            statusCode: 401,
            errorCode: code,
            fallback: AppErrorMessages.bookingLoadFailed,
          ),
          AppErrorMessages.sessionExpired,
          reason: code,
        );
      }
    });

    test('plain server expiry messages map to sessionExpired', () {
      for (final message in const [
        'Token expired',
        'Token has expired',
        'Session expired',
        'Your session has expired',
        'Invalid token',
        'JWT expired',
      ]) {
        expect(
          AppErrorMessages.isSessionExpiryMessage(message),
          isTrue,
          reason: message,
        );
        expect(
          AppErrorMessages.resolve(
            feature: 'booking',
            statusCode: 401,
            serverMessage: message,
            fallback: AppErrorMessages.bookingLoadFailed,
          ),
          AppErrorMessages.sessionExpired,
          reason: message,
        );
      }
    });

    test('unattributed 401 without a fallback uses sessionUnverified', () {
      final message = AppErrorMessages.resolve(
        feature: 'booking',
        statusCode: 401,
        serverMessage: 'Unauthorized',
      );
      expect(message, AppErrorMessages.sessionUnverified);
      expect(message, isNot(AppErrorMessages.sessionExpired));
    });

    test('unattributed 401 keeps a feature-specific fallback', () {
      final message = AppErrorMessages.resolve(
        feature: 'booking',
        statusCode: 401,
        serverMessage: 'Unauthorized',
        fallback: AppErrorMessages.bookingLoadFailed,
      );
      expect(message, AppErrorMessages.bookingLoadFailed);
      expect(message, isNot(AppErrorMessages.sessionExpired));
    });

    test('auth 401 stays an invalid-credentials response when unlabelled', () {
      final message = AppErrorMessages.resolve(
        feature: 'auth',
        statusCode: 401,
        serverMessage: 'Invalid credentials',
        fallback: AppErrorMessages.loginFailed,
      );
      expect(message, AppErrorMessages.loginFailed);
      expect(message, isNot(AppErrorMessages.sessionExpired));
    });

    test('explicit expiry code wins even when the server returns 403', () {
      final message = AppErrorMessages.resolve(
        feature: 'booking',
        statusCode: 403,
        errorCode: 'TOKEN_EXPIRED',
        fallback: AppErrorMessages.bookingLoadFailed,
      );
      expect(message, AppErrorMessages.sessionExpired);
    });
  });

  group('Actionable HTTP statuses are not hidden by generic fallbacks', () {
    test('429 surfaces the rate-limit message over a standard fallback', () {
      expect(
        AppErrorMessages.statusMessage(
          429,
          context: AppErrorMessages.bookingLoadFailed,
        ),
        AppErrorMessages.fromStatusCode(429),
      );
      expect(
        AppErrorMessages.statusMessage(
          429,
          context: AppErrorMessages.bookingLoadFailed,
        ),
        contains('too many requests'),
      );
    });

    test('405/502/503/504 surface temporary unavailability', () {
      for (final status in const [405, 502, 503, 504]) {
        expect(
          AppErrorMessages.statusMessage(
            status,
            context: AppErrorMessages.loginFailed,
          ),
          AppErrorMessages.fromStatusCode(status),
          reason: '$status',
        );
      }
    });

    test('422 and 500 surface specific messages over a standard fallback', () {
      expect(
        AppErrorMessages.statusMessage(
          422,
          context: AppErrorMessages.bookingUpdateFailed,
        ),
        AppErrorMessages.fromStatusCode(422),
      );
      expect(
        AppErrorMessages.statusMessage(
          500,
          context: AppErrorMessages.bookingUpdateFailed,
        ),
        AppErrorMessages.fromStatusCode(500),
      );
    });

    test('non-standard caller context still wins on actionable statuses', () {
      const custom = 'Your ride could not be saved. Please try again.';
      expect(
        AppErrorMessages.statusMessage(500, context: custom),
        custom,
      );
      expect(AppErrorMessages.statusMessage(429, context: custom), custom);
    });

    test('403 with no context gives permission copy, never session expiry', () {
      final message = AppErrorMessages.resolve(
        feature: 'booking',
        statusCode: 403,
        serverMessage: 'Forbidden',
      );
      expect(message, contains('permission'));
      expect(message, isNot(AppErrorMessages.sessionExpired));
    });
  });

  group('Session exception causes', () {
    test('SessionExpiredException resolves to sessionExpired', () {
      final error = _serverError(
        401,
        {'detail': 'Unauthorized'},
        cause: const SessionExpiredException(),
      );
      expect(
        ApiError.resolve(
          error,
          feature: 'booking',
          fallback: AppErrorMessages.bookingLoadFailed,
        ),
        AppErrorMessages.sessionExpired,
      );
    });

    test('SessionUnverifiedException resolves to sessionUnverified', () {
      final error = _serverError(
        401,
        {'detail': 'Unauthorized'},
        cause: const SessionUnverifiedException(),
      );
      expect(
        ApiError.resolve(
          error,
          feature: 'booking',
          fallback: AppErrorMessages.bookingLoadFailed,
        ),
        AppErrorMessages.sessionUnverified,
      );
    });

    test('RequestFailedAfterRefreshException stays a request failure', () {
      final error = _serverError(
        500,
        {'detail': 'Internal Server Error'},
        cause: const RequestFailedAfterRefreshException('boom'),
      );
      expect(
        ApiError.resolve(
          error,
          feature: 'booking',
          fallback: AppErrorMessages.bookingLoadFailed,
        ),
        AppErrorMessages.bookingLoadFailed,
      );
    });
  });

  group('isDefiniteSessionExpiry', () {
    test('recognises explicit session codes and messages', () {
      expect(
        isDefiniteSessionExpiry(
          _serverError(401, {
            'detail': {'code': 'TOKEN_EXPIRED', 'message': 'expired'},
          }),
        ),
        isTrue,
      );
      expect(
        isDefiniteSessionExpiry(_serverError(401, {'detail': 'Token expired'})),
        isTrue,
      );
      expect(
        isDefiniteSessionExpiry(
          _serverError(
            401,
            {'detail': 'Unauthorized'},
            cause: const SessionExpiredException(),
          ),
        ),
        isTrue,
      );
    });

    test('does not treat an unlabelled 401 as confirmed expiry', () {
      expect(
        isDefiniteSessionExpiry(
          _serverError(401, {'detail': 'Unauthorized'}),
        ),
        isFalse,
      );
      expect(
        isDefiniteSessionExpiry(
          _serverError(401, {'detail': 'Forbidden'}),
        ),
        isFalse,
      );
      expect(
        isDefiniteSessionExpiry(
          _serverError(
            401,
            {'detail': 'Unauthorized'},
            cause: const SessionUnverifiedException(),
          ),
        ),
        isFalse,
      );
    });
  });
}
