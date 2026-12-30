import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:employee_flutter/constants/api_constants.dart';
import 'package:employee_flutter/providers/auth_provider.dart';
import 'package:employee_flutter/services/api_service.dart';
import 'package:employee_flutter/services/auth_service.dart';
import 'package:employee_flutter/services/session_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter({required this.responseBody, required this.statusCode});

  final dynamic responseBody;
  final int statusCode;
  String? capturedUri;
  String? capturedMethod;
  Map<String, dynamic>? capturedBody;
  Map<String, dynamic>? capturedHeaders;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    capturedUri = options.uri.toString();
    capturedMethod = options.method;
    capturedHeaders = Map<String, dynamic>.from(options.headers);
    final data = options.data;
    if (data is Map) {
      capturedBody = Map<String, dynamic>.from(data);
    } else if (data is String) {
      capturedBody = jsonDecode(data) as Map<String, dynamic>;
    }
    return ResponseBody.fromString(
      jsonEncode(responseBody),
      statusCode,
      headers: {
        'content-type': ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _FakeApiService extends ApiService {
  _FakeApiService(this._fakeDio);
  final Dio _fakeDio;
  @override
  Dio get dio => _fakeDio;
}

class _FakeAuthService extends AuthService {
  _FakeAuthService({this.verifyOtpResult});

  final Map<String, dynamic>? verifyOtpResult;

  @override
  Future<Map<String, dynamic>> verifyOtp(String phoneNumber, String otp) async {
    return verifyOtpResult ?? {'success': false, 'error': 'invalid'};
  }
}

Map<String, dynamic> _authBody({String? canonicalTenantId}) => {
  'success': true,
  'data': {
    'access_token': 'access-token',
    'refresh_token': 'refresh-token',
    'expires_in': 3600,
    'user': {
      'tenant_id': canonicalTenantId ?? 'TENANT-CANONICAL',
      'employee': {
        'employee_id': 42,
        'name': 'Test Employee',
        'email': 'employee@example.com',
        'gender': 'female',
        'contact_number': '9876543210',
        'address': 'Test Address',
      },
      'tenant': {
        'id': canonicalTenantId ?? 'TENANT-CANONICAL',
        'name': 'Canonical Tenant',
      },
      'active_modules': ['bookings'],
      'available_tenants': [],
    },
  },
};

AuthService _serviceWith(
  _RecordingAdapter adapter, {
  bool withInterceptor = false,
}) {
  final dio = Dio(
    BaseOptions(
      baseUrl: ApiConstants.baseUrl,
      headers: {'Content-Type': 'application/json'},
    ),
  )..httpClientAdapter = adapter;
  if (withInterceptor) {
    final api = ApiService();
    api.dio.httpClientAdapter = adapter;
    return AuthService(apiService: api);
  }
  return AuthService(apiService: _FakeApiService(dio));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiService.skipConnectivityCheckForTesting = true;
  });

  tearDown(() {
    ApiService.skipConnectivityCheckForTesting = false;
  });

  test(
    'logout removes session keys but preserves preferences and payment state',
    () async {
      SharedPreferences.setMockInitialValues({
        'access_token': 'a',
        'refresh_token': 'r',
        'tenant_id': 'tenant',
        'employee_id': '42',
        'name': 'Test',
        'email': 'e@example.com',
        'phone': '9876543210',
        'address': 'Address',
        'gender': 'female',
        'latitude': '1',
        'longitude': '2',
        'raw_employee_data': '{}',
        'active_modules': '[]',
        'tenant_config': '{}',
        'booking_policy': '{}',
        'available_tenants': '[]',
        'push_registration_id': 'push',
        'password_change_required': true,
        'time_format_24h': true,
        'food_payment_bk1_id': 'pay_1',
        'food_payment_bk1_key': 'idem_1',
        'food_payment_bk1_phone': '9876543210',
      });

      await AuthService().logout();
      final prefs = await SharedPreferences.getInstance();

      expect(prefs.getString('access_token'), isNull);
      expect(prefs.getString('refresh_token'), isNull);
      expect(prefs.getString('tenant_id'), isNull);
      expect(prefs.getBool('time_format_24h'), isTrue);
      expect(prefs.getString('food_payment_bk1_id'), 'pay_1');
      expect(prefs.getString('food_payment_bk1_key'), 'idem_1');
      expect(prefs.getString('food_payment_bk1_phone'), '9876543210');
    },
  );

  test(
    'login persists the canonical tenant id returned by the server',
    () async {
      final adapter = _RecordingAdapter(
        responseBody: _authBody(canonicalTenantId: 'TENANT-CANONICAL'),
        statusCode: 200,
      );

      final result = await _serviceWith(
        adapter,
      ).login('tenant-typed-by-user', 'employee@example.com', 'password');

      final prefs = await SharedPreferences.getInstance();
      expect(result['success'], isTrue);
      expect(prefs.getString('tenant_id'), 'TENANT-CANONICAL');
    },
  );

  test('login rejects malformed user data without writing tokens', () async {
    final adapter = _RecordingAdapter(
      responseBody: {
        'success': true,
        'data': {
          'access_token': 'access-token',
          'refresh_token': 'refresh-token',
          'user': null,
        },
      },
      statusCode: 200,
    );

    final result = await _serviceWith(
      adapter,
    ).login('TENANT001', 'employee@example.com', 'password');

    final prefs = await SharedPreferences.getInstance();
    expect(result['success'], isFalse);
    expect(prefs.getString('access_token'), isNull);
    expect(prefs.getString('tenant_id'), isNull);
  });

  test(
    'switchTenant sends target tenant without stale tenant header',
    () async {
      SharedPreferences.setMockInitialValues({
        'access_token': 'old-token',
        'refresh_token': 'old-refresh',
        'tenant_id': 'TENANT-OLD',
      });
      final adapter = _RecordingAdapter(
        responseBody: _authBody(canonicalTenantId: 'TENANT-NEW'),
        statusCode: 200,
      );

      final result = await _serviceWith(
        adapter,
        withInterceptor: true,
      ).switchTenant('TENANT-NEW');

      expect(result['success'], isTrue);
      expect(adapter.capturedHeaders?['X-Tenant-Id'], 'TENANT-NEW');
      expect(adapter.capturedBody?['tenant_id'], 'TENANT-NEW');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('tenant_id'), 'TENANT-NEW');
    },
  );

  test('checkLoginStatus rejects an invalid employee id', () async {
    SharedPreferences.setMockInitialValues({
      'access_token': 'token',
      'tenant_id': 'TENANT001',
      'employee_id': 'not-a-number',
    });

    final provider = AuthProvider();
    expect(await provider.checkLoginStatus(), isFalse);
    expect(provider.user, isNull);
  });

  test(
    'verifyOtp handles a malformed response without hanging loading state',
    () async {
      final provider = AuthProvider(
        authService: _FakeAuthService(
          verifyOtpResult: {'success': true, 'data': 'unexpected'},
        ),
      );

      final result = await provider.verifyOtp('9876543210', '123456');

      expect(result, isFalse);
      expect(provider.isLoading, isFalse);
      expect(provider.error, isNotNull);
    },
  );

  test(
    'logout revokes the server session before clearing local tokens',
    () async {
      SharedPreferences.setMockInitialValues({
        'access_token': 'access-token',
        'refresh_token': 'refresh-token',
        'tenant_id': 'TENANT001',
      });
      final adapter = _RecordingAdapter(
        responseBody: {'success': true},
        statusCode: 200,
      );
      final dio = Dio(BaseOptions(baseUrl: ApiConstants.baseUrl))
        ..httpClientAdapter = adapter;
      final service = AuthService(apiService: _FakeApiService(dio));

      await service.logout();

      expect(adapter.capturedUri, contains('/api/v1/auth/logout'));
      expect(adapter.capturedMethod, 'POST');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('access_token'), isNull);
    },
  );

  test(
    'pending password reset survives a cold start without auto-login',
    () async {
      SharedPreferences.setMockInitialValues({
        'access_token': 'reset-access-token',
        'refresh_token': 'reset-refresh-token',
        'tenant_id': 'TENANT001',
        'employee_id': '42',
        'password_change_required': true,
      });
      await SessionStore.writePendingPasswordReset(
        tenantId: 'TENANT001',
        email: 'employee@example.com',
        passwordSetToken: 'one-time-set-token',
      );

      final provider = AuthProvider();
      final restored = await provider.checkLoginStatus();

      expect(restored, isFalse);
      expect(provider.hasPendingPasswordReset, isTrue);
      expect(provider.passwordSetToken, 'one-time-set-token');
      expect(provider.pendingPasswordResetTenantId, 'TENANT001');
      expect(provider.pendingPasswordResetEmail, 'employee@example.com');
    },
  );
}
