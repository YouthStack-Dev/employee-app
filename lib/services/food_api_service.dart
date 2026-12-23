import 'dart:io';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/api_constants.dart';
import '../constants/error_messages.dart';
import '../models/food_booking_model.dart';
import '../models/food_booking_request.dart';

/// Isolated error handling for the MealFleet (Food) API.
///
/// The food backend follows FastAPI conventions: a `422` response body is
/// `{detail: [{loc, msg, type}, ...]}` — a JSON **array**, unlike the Fleet
/// API whose `detail` is a map. This resolver decodes that shape locally so
/// shared Fleet error handling (`ApiError` / `AppErrorMessages`) never has to
/// change. All other status codes delegate to the existing shared mapper.
class FoodApiError {
  FoodApiError._();

  static const String _genericFallback =
      'Something went wrong. Please try again.';

  /// Converts a food-API [DioException] into a user-friendly message.
  static String resolve(
    DioException e, {
    String fallback = _genericFallback,
  }) {
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return AppErrorMessages.timeout;
    }
    if (e.type == DioExceptionType.connectionError ||
        (e.type == DioExceptionType.unknown && e.error is SocketException)) {
      return AppErrorMessages.noInternet;
    }

    final statusCode = e.response?.statusCode;
    final data = e.response?.data;

    if (statusCode == 422) {
      final message = _fromValidationDetail(data);
      if (message != null) return message;
    }

    if (statusCode != null && statusCode >= 400) {
      final structured = _fromStructuredDetail(data);
      if (structured != null) return structured;
      return AppErrorMessages.resolve(
        feature: 'food',
        statusCode: statusCode,
        fallback: fallback,
      );
    }

    return fallback;
  }

  /// Decodes FastAPI `422` bodies: `{detail: [{loc, msg, type}, ...]}`.
  /// Returns null when the body is missing or not the expected shape so the
  /// caller can fall through to the status-code based message.
  static String? _fromValidationDetail(dynamic data) {
    if (data is! Map) return null;
    final detail = data['detail'];
    if (detail is! List || detail.isEmpty) return null;

    final messages = <String>[];
    for (final item in detail) {
      if (item is Map && item['msg'] != null) {
        final field = _fieldName(item['loc']);
        final msg = item['msg'].toString();
        messages.add(field == null ? msg : '$field: $msg');
      }
    }

    if (messages.isEmpty) {
      return 'Some of the information provided is invalid. Please check and try again.';
    }
    if (messages.length == 1) return messages.first;

    final shown = messages.take(3).join('; ');
    final suffix = messages.length > 3 ? '…' : '';
    return '${messages.length} fields are invalid: $shown$suffix';
  }

  /// Pulls the last segment of a FastAPI `loc` array (e.g.
  /// `['body', 'quantity']` → `quantity`) for context in error copy.
  static String? _fieldName(dynamic loc) {
    if (loc is! List || loc.isEmpty) return null;
    final last = loc.last;
    if (last is String && last.isNotEmpty) return last;
    return null;
  }

  /// Extracts a user-facing message from a structured FastAPI error body
  /// such as `{"detail": {"code": "INVALID_FOOD_IDENTITY",
  /// "message": "Fleet identity is not authorized for MealFleet"}}`.
  /// Prefers `message`, falls back to `code`, and returns null for missing,
  /// malformed or empty bodies so callers fall back to status-code copy.
  /// Never throws; only echoes server-provided strings (no tokens, tenant
  /// ids or personal data are read here).
  static String? _fromStructuredDetail(dynamic data) {
    if (data is! Map) return null;
    final detail = data['detail'];
    if (detail is! Map) return null;

    final message = detail['message'];
    if (message is String && message.trim().isNotEmpty) {
      return message.trim();
    }

    final code = detail['code'];
    if (code is String && code.trim().isNotEmpty) {
      return code.trim();
    }

    return null;
  }
}

/// HTTP client for the MealFleet (Food) backend.
///
/// Deliberately independent from the Fleet [ApiService]:
/// - Own `Dio` instance pointed at [ApiConstants.foodBaseUrl].
/// - Bearer-only auth: attaches the existing Fleet `access_token` read-only.
///   Never sends `X-Tenant-Id` (the food API derives tenancy from the token).
/// - **No** 401 token-refresh and **no** forced logout: session lifecycle
///   stays exclusively with the Fleet client so food errors cannot log the
///   user out of the app.
class FoodApiService {
  FoodApiService({Dio? dio}) : _dio = dio ?? _buildDefaultDio();

  final Dio _dio;

  Dio get dio => _dio;

  /// POST /api/v1/bookings — creates **one** booking for a single
  /// publication (one date + one meal) with 1..100 items.
  ///
  /// Uses the existing Dio instance (Bearer header, no `X-Tenant-Id`, no
  /// refresh/logout). Success is the spec's HTTP 201 body, parsed with the
  /// read-side [FoodBooking] model. Non-2xx responses surface as the usual
  /// [DioException] so [FoodApiError.resolve] keeps handling 401/422 copy;
  /// a 2xx body that is not a JSON object is treated as a bad response so
  /// callers retain a single error path. Never called automatically.
  Future<FoodBooking> createBooking(FoodBookingRequest request) async {
    final response = await _dio.post(
      ApiConstants.foodBookings,
      data: request.toJson(),
    );
    final data = response.data;
    if ((response.statusCode == 201 || response.statusCode == 200) &&
        data is Map) {
      return FoodBooking.fromJson(Map<String, dynamic>.from(data));
    }
    throw DioException(
      requestOptions: response.requestOptions,
      response: response,
      type: DioExceptionType.badResponse,
      error: 'Unexpected response from server',
    );
  }

  static Dio _buildDefaultDio() {
    final dio = Dio(
      BaseOptions(
        baseUrl: ApiConstants.foodBaseUrl,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 15),
        sendTimeout: const Duration(seconds: 15),
        headers: {'Content-Type': 'application/json'},
      ),
    );

    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          final prefs = await SharedPreferences.getInstance();
          final token = prefs.getString('access_token');
          if (token != null) {
            options.headers['Authorization'] = 'Bearer $token';
          }
          // No X-Tenant-Id by design — tenant is embedded in the JWT.
          return handler.next(options);
        },
        // No onError hook: 401s pass through untouched (no refresh, no
        // logout, no SharedPreferences writes). See FoodApiError.resolve.
      ),
    );

    return dio;
  }
}
