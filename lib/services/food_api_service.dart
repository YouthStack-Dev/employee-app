import 'dart:io';

import 'package:dio/dio.dart';

import '../constants/api_constants.dart';
import '../constants/error_messages.dart';
import '../constants/food_constants.dart';
import '../models/food_access_status_model.dart';
import '../models/food_booking_model.dart';
import '../models/food_booking_request.dart';
import '../models/food_cancellation_request_model.dart';
import '../models/food_collection_model.dart';
import '../models/food_config_model.dart';
import '../models/food_menu_model.dart';
import '../models/food_payment_model.dart';
import '../models/food_session_model.dart';
import '../models/food_timeline_model.dart';
import 'api_service.dart';
import 'session_store.dart';

/// Isolated error handling for the MealFleet (Food) API.
///
/// MealFleet follows FastAPI conventions:
/// - application errors: `{detail: {code, message}}`
/// - validation errors: `{detail: [{loc, msg, type}, ...]}`
///
/// This resolver decodes both shapes locally so shared Fleet error handling
/// (`ApiError` / `AppErrorMessages`) never has to change. Known application
/// codes are mapped through [foodErrorMessages] (web parity); anything
/// unmapped falls back to the server message, then status-code copy.
class FoodApiError {
  FoodApiError._();

  static const String _genericFallback =
      'Something went wrong. Please try again.';
  static const String foodUnavailable =
      'Food ordering isn\'t available for your account right now. '
      'Please try again or contact your transport admin.';
  static const String foodUnverified =
      'We couldn\'t verify your Food access right now. Please try again.';

  /// Converts a food-API [DioException] into a user-friendly message.
  static String resolve(DioException e, {String fallback = _genericFallback}) {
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

    if (statusCode == 401) {
      // Only explicit token/session expiry may use Fleet's session copy.
      // A plain MealFleet 401 may instead mean that Food is not provisioned
      // for this employee, organization or office.
      if (isDefiniteSessionExpiry(e)) return AppErrorMessages.sessionExpired;
      final code = data is Map && data['detail'] is Map
          ? _codeFromDetailMap(data['detail'] as Map<dynamic, dynamic>)
          : null;
      final mapped = code == null ? null : foodErrorMessages[code];
      if (mapped != null) return mapped;
      if (e.error is SessionUnverifiedException) return foodUnverified;
      return foodUnavailable;
    }

    // Structured `{detail: {...}}` and plain string `{detail: "..."}` bodies.
    final structured = _fromDetail(data);
    if (structured != null) return structured;

    if (statusCode != null && statusCode >= 400) {
      return AppErrorMessages.statusMessage(statusCode, context: fallback);
    }

    return fallback;
  }

  /// Decodes FastAPI `422` bodies: `{detail: [{loc, msg, type}, ...]}`.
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

  /// Extracts a user-facing message from `{detail: {...}}`. Known `code`
  /// values map through [foodErrorMessages]; otherwise the server message or
  /// code is used. Returns null for missing, malformed or empty bodies (and
  /// non-string codes/messages) so callers fall back to status-code copy.
  static String? _fromDetail(dynamic data) {
    if (data is! Map) return null;
    final detail = data['detail'];
    if (detail is! Map) return null;

    final code = _codeFromDetailMap(detail);
    final rawMessage = detail['message'];
    final message = rawMessage is String ? rawMessage.trim() : '';

    if (code != null && code.isNotEmpty) {
      final mapped = foodErrorMessages[code];
      if (mapped != null) return mapped;
    }
    if (message.isNotEmpty) return message;
    if (code != null && code.isNotEmpty) return code;
    return null;
  }

  /// Extracts the MealFleet error code from a FastAPI error response, if any.
  static String? code(DioException e) {
    final data = e.response?.data;
    if (data is! Map) return null;
    final detail = data['detail'];
    if (detail is! Map) return null;
    return _codeFromDetailMap(detail);
  }

  static String? _codeFromDetailMap(Map<dynamic, dynamic> detail) {
    final rawCode = detail['code'] ?? detail['error_code'];
    if (rawCode is! String) return null;
    final code = rawCode.trim();
    return code.isEmpty ? null : code;
  }
}

/// HTTP client for the MealFleet (Food) backend.
///
/// Deliberately independent from the Fleet [ApiService]:
/// - Own `Dio` instance pointed at [ApiConstants.foodBaseUrl].
/// - Bearer-only auth: attaches the existing Fleet `access_token` read-only.
///   Never sends `X-Tenant-Id` (the food API derives tenancy from the token).
/// - Shares the Fleet single-flight token refresh. Only a definitively
///   rejected refresh token clears the session; Food-specific 401s and
///   temporary refresh failures never masquerade as a Fleet session expiry.
class FoodApiService {
  FoodApiService({Dio? dio}) : _dio = dio ?? _buildDefaultDio();

  final Dio _dio;

  Dio get dio => _dio;

  /// GET /api/v1/session — authenticated food identity + permissions.
  Future<FoodSession> getSession() async {
    final data = await _getObject(ApiConstants.foodSession);
    return FoodSession.fromJson(data);
  }

  /// GET /api/v1/menus/published?service_date=YYYY-MM-DD.
  Future<List<MenuPublication>> fetchPublishedMenus({
    required String serviceDate,
    String? officeId,
  }) async {
    final data = await _getList(
      ApiConstants.foodPublishedMenus,
      queryParameters: {
        'service_date': serviceDate,
        if (officeId != null && officeId.isNotEmpty) 'office_id': officeId,
      },
    );
    return data
        .map((item) => MenuPublication.fromJson(item))
        .toList(growable: false);
  }

  /// GET /api/v1/menus/availability?date_from=&date_to=.
  Future<List<MenuAvailability>> fetchMenuAvailability({
    required String dateFrom,
    required String dateTo,
    String? officeId,
  }) async {
    final data = await _getList(
      ApiConstants.foodMenuAvailability,
      queryParameters: {
        'date_from': dateFrom,
        'date_to': dateTo,
        if (officeId != null && officeId.isNotEmpty) 'office_id': officeId,
      },
    );
    return data
        .map((item) => MenuAvailability.fromJson(item))
        .toList(growable: false);
  }

  /// GET /api/v1/bookings — optional `service_date` / `status` filters.
  Future<List<FoodBooking>> fetchBookings({
    String? serviceDate,
    String? status,
  }) async {
    final data = await _getList(
      ApiConstants.foodBookings,
      queryParameters: {
        if (serviceDate != null && serviceDate.isNotEmpty)
          'service_date': serviceDate,
        if (status != null && status.isNotEmpty) 'status': status,
      },
    );
    return data
        .map((item) => FoodBooking.fromJson(item))
        .toList(growable: false);
  }

  /// GET /api/v1/food-config/delivery-windows/active.
  Future<List<ActiveDeliveryWindow>> fetchActiveDeliveryWindows({
    String? officeId,
  }) async {
    final data = await _getList(
      ApiConstants.foodDeliveryWindowsActive,
      queryParameters: {
        if (officeId != null && officeId.isNotEmpty) 'office_id': officeId,
      },
    );
    return data
        .map((item) => ActiveDeliveryWindow.fromJson(item))
        .toList(growable: false);
  }

  /// GET /api/v1/food-config/access-status — explains why Food is unavailable.
  Future<FoodAccessStatus> fetchAccessStatus() async {
    final data = await _getObject(ApiConstants.foodAccessStatus);
    return FoodAccessStatus.fromJson(data);
  }

  /// GET /api/v1/bookings/{id}/timeline — booking and payment event history.
  Future<List<FoodBookingTimelineEvent>> fetchBookingTimeline(
    String bookingId,
  ) async {
    final data = await _getList(ApiConstants.foodBookingTimeline(bookingId));
    return data
        .map((item) => FoodBookingTimelineEvent.fromJson(item))
        .toList(growable: false);
  }

  /// GET /api/v1/bookings/{id}/refunds — employee-visible refund history.
  Future<List<FoodRefund>> fetchBookingRefunds(String bookingId) async {
    final data = await _getList(ApiConstants.foodBookingRefunds(bookingId));
    return data
        .map((item) => FoodRefund.fromJson(item))
        .toList(growable: false);
  }

  /// POST /api/v1/refunds/{id}/reconcile — asks the server to re-check a
  /// pending gateway refund with Cashfree. Employees may reconcile refunds
  /// belonging to their own bookings.
  Future<FoodRefund> reconcileRefund(String refundId) async {
    final data = await _postObject(ApiConstants.foodRefundReconcile(refundId));
    return FoodRefund.fromJson(data);
  }

  /// POST /api/v1/bookings — creates **one** booking for a single
  /// publication (one date + one meal) with 1..100 items.
  Future<FoodBooking> createBooking(FoodBookingRequest request) async {
    final data = await _postObject(
      ApiConstants.foodBookings,
      data: request.toJson(),
    );
    return FoodBooking.fromJson(data);
  }

  /// POST /api/v1/bookings/{id}/cancel — direct cancellation for
  /// `PENDING_PAYMENT` bookings (no body).
  Future<FoodBooking> cancelBooking(String bookingId) async {
    final data = await _postObject(ApiConstants.foodBookingCancel(bookingId));
    return FoodBooking.fromJson(data);
  }

  /// POST /api/v1/bookings/{id}/cancellation-requests — vendor-reviewed
  /// cancellation for `CONFIRMED` bookings. Requires a reason and an
  /// `Idempotency-Key` header.
  Future<FoodCancellationRequest> requestCancellation({
    required String bookingId,
    required String reason,
    required String idempotencyKey,
  }) async {
    final data = await _postObject(
      ApiConstants.foodBookingCancellationRequests(bookingId),
      data: {'reason': reason},
      headers: {'Idempotency-Key': idempotencyKey},
    );
    return FoodCancellationRequest.fromJson(data);
  }

  /// GET /api/v1/bookings/{id}/cancellation-requests.
  Future<List<FoodCancellationRequest>> fetchCancellationRequests(
    String bookingId,
  ) async {
    final data = await _getList(
      ApiConstants.foodBookingCancellationRequests(bookingId),
    );
    return data
        .map((item) => FoodCancellationRequest.fromJson(item))
        .toList(growable: false);
  }

  /// GET /api/v1/bookings/{id}/collection — pickup status for a READY order.
  Future<FoodCollection> fetchCollection(String bookingId) async {
    final data = await _getObject(
      ApiConstants.foodBookingCollection(bookingId),
    );
    return FoodCollection.fromJson(data);
  }

  /// GET /api/v1/bookings/{id} — latest state of one employee booking.
  Future<FoodBooking> fetchBooking(String bookingId) async {
    final data = await _getObject(ApiConstants.foodBookingDetail(bookingId));
    return FoodBooking.fromJson(data);
  }

  /// POST /api/v1/bookings/{id}/payments — starts a Cashfree payment for a
  /// `PENDING_PAYMENT` booking. Requires an `Idempotency-Key` header
  /// (8..100 chars) and the payer's `customer_phone`.
  Future<FoodPayment> createPayment({
    required String bookingId,
    required String customerPhone,
    required String idempotencyKey,
  }) async {
    final data = await _postObject(
      ApiConstants.foodBookingPayments(bookingId),
      data: {'customer_phone': customerPhone},
      headers: {'Idempotency-Key': idempotencyKey},
    );
    return FoodPayment.fromJson(data);
  }

  /// POST /api/v1/payments/checkout — one hosted checkout for multiple
  /// pending bookings from the same vendor.
  Future<FoodPayment> createPaymentGroup({
    required List<String> bookingIds,
    required String customerPhone,
    required String idempotencyKey,
  }) async {
    final data = await _postObject(
      ApiConstants.foodPaymentCheckout,
      data: {'booking_ids': bookingIds, 'customer_phone': customerPhone},
      headers: {'Idempotency-Key': idempotencyKey},
    );
    return FoodPayment.fromJson(data);
  }

  /// GET /api/v1/payments/{id} — payment status (for post-checkout polling).
  Future<FoodPayment> fetchPayment(String paymentId) async {
    final data = await _getObject(ApiConstants.foodPayment(paymentId));
    return FoodPayment.fromJson(data);
  }

  /// POST /api/v1/payments/{id}/reconcile — asks the server to re-check the
  /// payment with Cashfree. Browser callbacks alone never confirm payment.
  Future<FoodPayment> reconcilePayment(String paymentId) async {
    final data = await _postObject(
      ApiConstants.foodPaymentReconcile(paymentId),
    );
    return FoodPayment.fromJson(data);
  }

  Future<List<Map<String, dynamic>>> _getList(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) async {
    final response = await _dio.get(
      path,
      queryParameters: queryParameters == null || queryParameters.isEmpty
          ? null
          : queryParameters,
    );
    final body = response.data;
    if (body is! List) {
      throw _badResponse(response, 'Unexpected response from server');
    }
    return body
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> _getObject(String path) async {
    final response = await _dio.get(path);
    return _asObject(response);
  }

  Future<Map<String, dynamic>> _postObject(
    String path, {
    dynamic data,
    Map<String, dynamic>? headers,
  }) async {
    final response = await _dio.post(
      path,
      data: data,
      options: headers == null ? null : Options(headers: headers),
    );
    return _asObject(response);
  }

  Map<String, dynamic> _asObject(Response<dynamic> response) {
    final body = response.data;
    if ((response.statusCode == 200 || response.statusCode == 201) &&
        body is Map) {
      return Map<String, dynamic>.from(body);
    }
    throw _badResponse(response, 'Unexpected response from server');
  }

  DioException _badResponse(Response<dynamic> response, String message) {
    return DioException(
      requestOptions: response.requestOptions,
      response: response,
      type: DioExceptionType.badResponse,
      error: message,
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
          final token = await SessionStore.readAccessToken();
          if (token != null) {
            options.headers['Authorization'] = 'Bearer $token';
          }
          // No X-Tenant-Id by design — tenant is embedded in the JWT.
          return handler.next(options);
        },
        onError: (e, handler) async {
          // MealFleet shares the Fleet access token. Use the same single-flight
          // refresh path, but keep Food authorization failures independent from
          // the employee's Fleet session.
          if (e.response?.statusCode == 401 &&
              e.requestOptions.extra['_retry'] != true) {
            e.requestOptions.extra['_retry'] = true;
            final definiteExpiry = isDefiniteSessionExpiry(e);
            try {
              final refreshToken = await SessionStore.readRefreshToken();
              if (refreshToken == null || refreshToken.isEmpty) {
                if (definiteExpiry) {
                  await ApiService.clearExpiredSession();
                  return handler.reject(
                    e.copyWith(error: const SessionExpiredException()),
                  );
                }
                return handler.next(e);
              }

              final newToken = await ApiService.refreshAccessToken();
              if (newToken == null) {
                await ApiService.clearExpiredSession();
                return handler.reject(
                  e.copyWith(error: const SessionExpiredException()),
                );
              }
              final options = e.requestOptions;
              options.headers['Authorization'] = 'Bearer $newToken';
              try {
                final retryResponse = await dio.fetch(options);
                return handler.resolve(retryResponse);
              } catch (retryError) {
                if (retryError is DioException) {
                  return handler.next(retryError);
                }
                return handler.next(e);
              }
            } on RefreshRejectedException catch (cause) {
              if (!definiteExpiry &&
                  cause.cause is String &&
                  cause.cause == 'No refresh token') {
                return handler.next(
                  e.copyWith(error: SessionUnverifiedException(cause.cause)),
                );
              }
              await ApiService.clearExpiredSession();
              return handler.reject(
                e.copyWith(error: const SessionExpiredException()),
              );
            } catch (cause) {
              return handler.reject(
                e.copyWith(error: SessionUnverifiedException(cause)),
              );
            }
          }
          return handler.next(e);
        },
      ),
    );

    return dio;
  }
}
