import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:employee_flutter/constants/api_constants.dart';
import 'package:employee_flutter/services/api_service.dart';
import 'package:employee_flutter/services/session_events.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RefreshAdapter implements HttpClientAdapter {
  _RefreshAdapter({this.refreshStatus = 200, this.retryStatus = 200});

  final int refreshStatus;
  final int retryStatus;
  int refreshCalls = 0;
  int protectedCalls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.path;
    if (path.contains(ApiConstants.refreshToken)) {
      refreshCalls++;
      return ResponseBody.fromString(
        jsonEncode({
          'success': true,
          'data': {
            'access_token': 'new-access',
            'refresh_token': 'new-refresh',
            'expires_in': 3600,
          },
        }),
        refreshStatus,
        headers: {
          'content-type': ['application/json'],
        },
      );
    }

    protectedCalls++;
    final auth =
        (options.headers['Authorization'] ?? options.headers['authorization'])
            ?.toString() ??
        '';
    final isRetry = auth.contains('new-access');
    if (!isRetry) {
      return ResponseBody.fromString(
        jsonEncode({
          'detail': {'code': 'TOKEN_EXPIRED', 'message': 'Token expired'},
        }),
        401,
        headers: {
          'content-type': ['application/json'],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode({'ok': true}),
      retryStatus,
      headers: {
        'content-type': ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

ApiService _apiWithAdapter(_RefreshAdapter adapter) {
  final api = ApiService();
  api.dio.httpClientAdapter = adapter;
  ApiService.refreshDioOverride = Dio(
    BaseOptions(baseUrl: ApiConstants.baseUrl),
  )..httpClientAdapter = adapter;
  return api;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'access_token': 'old-access',
      'refresh_token': 'old-refresh',
      'tenant_id': 'TENANT001',
    });
    ApiService.refreshDioOverride = null;
    SessionEvents.onSessionCleared = null;
  });

  tearDown(() {
    ApiService.refreshDioOverride = null;
    SessionEvents.onSessionCleared = null;
  });

  test('concurrent 401s share one refresh and retry successfully', () async {
    final adapter = _RefreshAdapter();
    final api = _apiWithAdapter(adapter);

    final responses = await Future.wait([
      api.dio.get(
        '/protected',
        options: Options(extra: {'skipConnectivityCheck': true}),
      ),
      api.dio.get(
        '/protected',
        options: Options(extra: {'skipConnectivityCheck': true}),
      ),
    ]);

    expect(responses.map((r) => r.statusCode), [200, 200]);
    expect(adapter.refreshCalls, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('access_token'), 'new-access');
    expect(prefs.getString('refresh_token'), 'new-refresh');
  });

  test(
    'failed request retry after refresh does not log the user out',
    () async {
      final adapter = _RefreshAdapter(retryStatus: 500);
      final api = _apiWithAdapter(adapter);
      var sessionCleared = 0;
      SessionEvents.onSessionCleared = () async {
        sessionCleared++;
      };

      await expectLater(
        api.dio.get(
          '/protected',
          options: Options(extra: {'skipConnectivityCheck': true}),
        ),
        throwsA(isA<DioException>()),
      );

      expect(adapter.refreshCalls, 1);
      expect(sessionCleared, 0);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('access_token'), 'new-access');
      expect(prefs.getString('refresh_token'), 'new-refresh');
    },
  );

  test('rejected refresh token clears the session once', () async {
    final adapter = _RefreshAdapter(refreshStatus: 401);
    final api = _apiWithAdapter(adapter);
    var sessionCleared = 0;
    SessionEvents.onSessionCleared = () async {
      sessionCleared++;
    };

    await expectLater(
      api.dio.get(
        '/protected',
        options: Options(extra: {'skipConnectivityCheck': true}),
      ),
      throwsA(isA<DioException>()),
    );

    expect(sessionCleared, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('access_token'), isNull);
    expect(prefs.getString('refresh_token'), isNull);
  });
}
