import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:employee_flutter/constants/api_constants.dart';
import 'package:employee_flutter/constants/error_messages.dart';
import 'package:employee_flutter/services/api_service.dart';
import 'package:employee_flutter/services/session_events.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SessionAdapter implements HttpClientAdapter {
  _SessionAdapter({
    this.protectedBody = const {'detail': 'Unauthorized'},
    this.refreshStatus = 200,
    this.refreshThrows = false,
    this.retryStatus = 200,
  });

  final dynamic protectedBody;
  final int refreshStatus;
  final bool refreshThrows;
  final int retryStatus;

  int refreshCalls = 0;
  int protectedCalls = 0;

  ResponseBody _json(dynamic body, int status) {
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        'content-type': ['application/json'],
      },
    );
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path.contains(ApiConstants.refreshToken)) {
      refreshCalls++;
      if (refreshThrows) {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
          error: 'offline',
        );
      }
      return _json(
        {
          'success': true,
          'data': {
            'access_token': 'new-access',
            'refresh_token': 'new-refresh',
            'expires_in': 3600,
          },
        },
        refreshStatus,
      );
    }

    protectedCalls++;
    final auth =
        (options.headers['Authorization'] ?? options.headers['authorization'])
            ?.toString() ??
        '';
    if (!auth.contains('new-access')) {
      return _json(protectedBody, 401);
    }
    return _json(const {'ok': true}, retryStatus);
  }

  @override
  void close({bool force = false}) {}
}

ApiService _apiWith(_SessionAdapter adapter) {
  final api = ApiService();
  api.dio.httpClientAdapter = adapter;
  ApiService.refreshDioOverride = Dio(
    BaseOptions(baseUrl: ApiConstants.baseUrl),
  )..httpClientAdapter = adapter;
  return api;
}

Future<DioException> _captureDioException(Future<dynamic> request) async {
  try {
    await request;
  } on DioException catch (e) {
    return e;
  }
  fail('Expected the request to throw a DioException');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'access_token': 'old-access',
      'refresh_token': 'old-refresh',
      'tenant_id': 'TENANT001',
      'employee_id': '42',
      'name': 'Test Employee',
      'available_tenants': '[]',
      'time_format_24h': true,
      'food_payment_bk1_id': 'pay_1',
    });
    ApiService.refreshDioOverride = null;
    SessionEvents.onSessionCleared = null;
    SessionEvents.onSessionExpired = null;
  });

  tearDown(() {
    ApiService.refreshDioOverride = null;
    SessionEvents.onSessionCleared = null;
    SessionEvents.onSessionExpired = null;
  });

  test('refresh network failure keeps the session and reports unverified',
      () async {
    final adapter = _SessionAdapter(refreshThrows: true);
    final api = _apiWith(adapter);
    var expiredCalls = 0;
    var clearedCalls = 0;
    SessionEvents.onSessionExpired = () async => expiredCalls++;
    SessionEvents.onSessionCleared = () async => clearedCalls++;

    final error = await _captureDioException(
      api.dio.get(
        '/protected',
        options: Options(extra: {'skipConnectivityCheck': true}),
      ),
    );

    expect(error.error, isA<SessionUnverifiedException>());
    expect(
      ApiError.resolve(
        error,
        feature: 'booking',
        fallback: AppErrorMessages.bookingLoadFailed,
      ),
      AppErrorMessages.sessionUnverified,
    );
    expect(adapter.refreshCalls, 1);
    expect(adapter.protectedCalls, 1);
    expect(expiredCalls, 0);
    expect(clearedCalls, 0);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('access_token'), 'old-access');
    expect(prefs.getString('refresh_token'), 'old-refresh');
    expect(prefs.getString('tenant_id'), 'TENANT001');
    expect(prefs.getString('employee_id'), '42');
  });

  test('refresh service 500 keeps the session and reports unverified',
      () async {
    final adapter = _SessionAdapter(refreshStatus: 500);
    final api = _apiWith(adapter);
    var expiredCalls = 0;
    SessionEvents.onSessionExpired = () async => expiredCalls++;

    final error = await _captureDioException(
      api.dio.get(
        '/protected',
        options: Options(extra: {'skipConnectivityCheck': true}),
      ),
    );

    expect(error.error, isA<SessionUnverifiedException>());
    expect(expiredCalls, 0);
    expect(adapter.refreshCalls, 1);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('access_token'), 'old-access');
    expect(prefs.getString('refresh_token'), 'old-refresh');
    expect(prefs.getString('tenant_id'), 'TENANT001');
  });

  test('rejected refresh clears tokens and preferences, then signals expiry',
      () async {
    final adapter = _SessionAdapter(refreshStatus: 401);
    final api = _apiWith(adapter);
    var expiredCalls = 0;
    var clearedCalls = 0;
    SessionEvents.onSessionExpired = () async => expiredCalls++;
    SessionEvents.onSessionCleared = () async => clearedCalls++;

    final error = await _captureDioException(
      api.dio.get(
        '/protected',
        options: Options(extra: {'skipConnectivityCheck': true}),
      ),
    );

    expect(error.error, isA<SessionExpiredException>());
    expect(
      ApiError.resolve(
        error,
        feature: 'booking',
        fallback: AppErrorMessages.bookingLoadFailed,
      ),
      AppErrorMessages.sessionExpired,
    );
    expect(expiredCalls, 1);
    expect(clearedCalls, 0);
    expect(adapter.refreshCalls, 1);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('access_token'), isNull);
    expect(prefs.getString('refresh_token'), isNull);
    expect(prefs.getString('tenant_id'), isNull);
    expect(prefs.getString('employee_id'), isNull);
    expect(prefs.getString('name'), isNull);
    expect(prefs.getString('available_tenants'), isNull);
    // Device preferences and resumable payment state must survive expiry.
    expect(prefs.getBool('time_format_24h'), isTrue);
    expect(prefs.getString('food_payment_bk1_id'), 'pay_1');
  });

  test('explicit expiry with no refresh token clears the session', () async {
    SharedPreferences.setMockInitialValues({
      'access_token': 'old-access',
      'tenant_id': 'TENANT001',
    });
    final adapter = _SessionAdapter(
      protectedBody: const {
        'detail': {'code': 'TOKEN_EXPIRED', 'message': 'Token expired'},
      },
    );
    final api = _apiWith(adapter);
    var expiredCalls = 0;
    SessionEvents.onSessionExpired = () async => expiredCalls++;

    final error = await _captureDioException(
      api.dio.get(
        '/protected',
        options: Options(extra: {'skipConnectivityCheck': true}),
      ),
    );

    expect(error.error, isA<SessionExpiredException>());
    expect(expiredCalls, 1);
    expect(adapter.refreshCalls, 0);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('access_token'), isNull);
    expect(prefs.getString('tenant_id'), isNull);
  });

  test('unlabelled 401 with no refresh token preserves the session',
      () async {
    SharedPreferences.setMockInitialValues({
      'access_token': 'old-access',
      'tenant_id': 'TENANT001',
    });
    final adapter = _SessionAdapter(
      protectedBody: const {'detail': 'Unauthorized'},
    );
    final api = _apiWith(adapter);
    var expiredCalls = 0;
    var clearedCalls = 0;
    SessionEvents.onSessionExpired = () async => expiredCalls++;
    SessionEvents.onSessionCleared = () async => clearedCalls++;

    final error = await _captureDioException(
      api.dio.get(
        '/protected',
        options: Options(extra: {'skipConnectivityCheck': true}),
      ),
    );

    expect(error.error, isA<SessionUnverifiedException>());
    expect(
      ApiError.resolve(
        error,
        feature: 'booking',
        fallback: AppErrorMessages.bookingLoadFailed,
      ),
      AppErrorMessages.sessionUnverified,
    );
    expect(expiredCalls, 0);
    expect(clearedCalls, 0);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('access_token'), 'old-access');
    expect(prefs.getString('tenant_id'), 'TENANT001');
  });

  test('401 after a successful refresh keeps refreshed tokens and reports unverified',
      () async {
    final adapter = _SessionAdapter(retryStatus: 401);
    final api = _apiWith(adapter);
    var expiredCalls = 0;
    var clearedCalls = 0;
    SessionEvents.onSessionExpired = () async => expiredCalls++;
    SessionEvents.onSessionCleared = () async => clearedCalls++;

    final error = await _captureDioException(
      api.dio.get(
        '/protected',
        options: Options(extra: {'skipConnectivityCheck': true}),
      ),
    );

    expect(error.error, isA<SessionUnverifiedException>());
    expect(
      ApiError.resolve(
        error,
        feature: 'booking',
        fallback: AppErrorMessages.bookingLoadFailed,
      ),
      AppErrorMessages.sessionUnverified,
    );
    expect(adapter.refreshCalls, 1);
    expect(adapter.protectedCalls, 2);
    expect(expiredCalls, 0);
    expect(clearedCalls, 0);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('access_token'), 'new-access');
    expect(prefs.getString('refresh_token'), 'new-refresh');
  });
}
