import 'dart:math';

import 'package:dio/dio.dart';

import '../constants/food_constants.dart';
import '../models/food_access_status_model.dart';
import '../models/food_booking_request.dart';
import 'food_api_service.dart';

/// Food API access for the MealFleet (Food) backend.
///
/// Follows the `BookingService` conventions: every method returns
/// `{'success': true, 'data': ...}` or `{'success': false, 'error': ...}`.
/// The food API has **no `{success, data}` envelope** — responses are bare
/// JSON arrays/objects, parsed defensively here.
///
/// Covers session, menu discovery, bookings, booking creation, direct
/// cancellation (PENDING_PAYMENT), vendor-reviewed cancellation requests
/// (CONFIRMED), pickup/collection details, active delivery windows, Cashfree
/// payments (create, status and reconcile) and owned gateway refund
/// reconciliation. Nothing is submitted automatically — callers invoke write
/// methods explicitly.
class FoodService {
  FoodService({FoodApiService? apiService})
    : _apiService = apiService ?? FoodApiService();

  final FoodApiService _apiService;

  static const List<String> _allowedStatuses = [
    'PENDING_PAYMENT',
    'CONFIRMED',
    'CANCELLED',
  ];

  static final Random _random = Random();

  /// Indian mobile numbers accepted by the payments API
  /// (`customer_phone` must match `^[6-9][0-9]{9}$`).
  static final RegExp customerPhonePattern = RegExp(r'^[6-9][0-9]{9}$');

  /// Normalizes pasted or formatted Indian mobile numbers to the contract's
  /// 10-digit `6-9…` form. Returns the trimmed input when it is not a valid
  /// number so callers can show their own validation message.
  static String normalizeCustomerPhone(String raw) {
    final trimmed = raw.trim();
    final digits = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length > 10) return digits.substring(digits.length - 10);
    return digits;
  }

  /// GET /api/v1/session — authenticated food session (open schema).
  Future<Map<String, dynamic>> getSession() async {
    try {
      final session = await _apiService.getSession();
      return {'success': true, 'data': session};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to load your food session. Please try again.',
        ),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// GET /api/v1/menus/published — menus published for [serviceDate].
  Future<Map<String, dynamic>> fetchPublishedMenus({
    required String serviceDate,
    String? officeId,
  }) async {
    try {
      final menus = await _apiService.fetchPublishedMenus(
        serviceDate: serviceDate,
        officeId: officeId,
      );
      return {'success': true, 'data': menus};
    } on DioException catch (e) {
      return _dioFailure(
        e,
        fallback: 'Unable to load menus. Please try again.',
      );
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// GET /api/v1/menus/availability — calendar view of published menus in
  /// the inclusive range [dateFrom]..[dateTo].
  Future<Map<String, dynamic>> fetchMenuAvailability({
    required String dateFrom,
    required String dateTo,
    String? officeId,
  }) async {
    try {
      final rows = await _apiService.fetchMenuAvailability(
        dateFrom: dateFrom,
        dateTo: dateTo,
        officeId: officeId,
      );
      return {'success': true, 'data': rows};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to load menu availability. Please try again.',
        ),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// GET /api/v1/bookings — the authenticated employee's food bookings.
  /// [status] is client-restricted to the spec enum
  /// `PENDING_PAYMENT | CONFIRMED | CANCELLED`.
  Future<Map<String, dynamic>> fetchBookings({
    String? serviceDate,
    String? status,
  }) async {
    if (status != null && !_allowedStatuses.contains(status)) {
      return {'success': false, 'error': 'Invalid booking status filter.'};
    }
    try {
      final bookings = await _apiService.fetchBookings(
        serviceDate: serviceDate,
        status: status,
      );
      return {'success': true, 'data': bookings};
    } on DioException catch (e) {
      return _dioFailure(
        e,
        fallback: 'Unable to load your food bookings. Please try again.',
      );
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// GET /api/v1/food-config/delivery-windows/active — effective delivery
  /// windows (for employees and vendors).
  Future<Map<String, dynamic>> fetchActiveDeliveryWindows({
    String? officeId,
  }) async {
    try {
      final windows = await _apiService.fetchActiveDeliveryWindows(
        officeId: officeId,
      );
      return {'success': true, 'data': windows};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to load delivery windows. Please try again.',
        ),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// GET /api/v1/food-config/access-status — effective Food access decision.
  Future<Map<String, dynamic>> fetchAccessStatus() async {
    try {
      final status = await _apiService.fetchAccessStatus();
      return {'success': true, 'data': status};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to check Food access. Please try again.',
        ),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// Returns a specific Food access explanation only for an otherwise
  /// unexplained access failure. Network errors, expired sessions and known
  /// Food error codes already have the right copy and must not trigger another
  /// potentially slow request.
  Future<String> resolveAccessAwareError(
    String fallback, {
    int? statusCode,
    String? errorCode,
  }) async {
    final hasSpecificFoodError =
        errorCode != null && foodErrorMessages.containsKey(errorCode);
    if (statusCode != 403 || hasSpecificFoodError) return fallback;
    final result = await fetchAccessStatus();
    if (result['success'] != true || result['data'] is! FoodAccessStatus) {
      return fallback;
    }
    final status = result['data'] as FoodAccessStatus;
    if (!status.isAllowed && (status.message ?? '').trim().isNotEmpty) {
      return status.message!.trim();
    }
    return fallback;
  }

  Map<String, dynamic> _dioFailure(DioException e, {required String fallback}) {
    return {
      'success': false,
      'error': FoodApiError.resolve(e, fallback: fallback),
      if (e.response?.statusCode != null) 'statusCode': e.response!.statusCode,
      if (FoodApiError.code(e) != null) 'errorCode': FoodApiError.code(e),
    };
  }

  /// GET /api/v1/bookings/{id}/timeline — booking and payment event history.
  Future<Map<String, dynamic>> fetchBookingTimeline({
    required String bookingId,
  }) async {
    final id = bookingId.trim();
    if (id.isEmpty) {
      return {'success': false, 'error': 'Booking not found.'};
    }
    try {
      final events = await _apiService.fetchBookingTimeline(id);
      return {'success': true, 'data': events};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to load the booking timeline. Please try again.',
        ),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// GET /api/v1/bookings/{id}/refunds — employee-visible refund history.
  Future<Map<String, dynamic>> fetchBookingRefunds({
    required String bookingId,
  }) async {
    final id = bookingId.trim();
    if (id.isEmpty) {
      return {'success': false, 'error': 'Booking not found.'};
    }
    try {
      final refunds = await _apiService.fetchBookingRefunds(id);
      return {'success': true, 'data': refunds};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to load refunds. Please try again.',
        ),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// POST /api/v1/refunds/{id}/reconcile — authoritative provider check for a
  /// pending gateway refund owned by the employee.
  Future<Map<String, dynamic>> reconcileRefund({
    required String refundId,
  }) async {
    final id = refundId.trim();
    if (id.isEmpty) {
      return {'success': false, 'error': 'Refund not found.'};
    }
    try {
      final refund = await _apiService.reconcileRefund(id);
      return {'success': true, 'data': refund};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to check the refund status. Please try again.',
        ),
        if (FoodApiError.code(e) != null) 'code': FoodApiError.code(e),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// POST /api/v1/bookings — creates **one** booking for [publicationId]
  /// (a single date + meal) from [itemQuantities]
  /// (`publication_item_id` → quantity, contract range 1..100).
  ///
  /// Optional [beneficiaryEmployeeId] books on behalf of another employee
  /// (server enforces `food_booking.book_for_others`); blank values are
  /// normalized to absent so normal employee booking behaviour is unchanged.
  /// The request is validated client-side first — invalid input returns an
  /// error envelope **without** a network call. Never invoked automatically.
  Future<Map<String, dynamic>> createBooking({
    required String publicationId,
    required Map<String, int> itemQuantities,
    String? beneficiaryEmployeeId,
  }) async {
    final beneficiary = beneficiaryEmployeeId?.trim();
    final request = FoodBookingRequest(
      publicationId: publicationId.trim(),
      items: [
        for (final entry in itemQuantities.entries)
          FoodBookingItemRequest(
            publicationItemId: entry.key,
            quantity: entry.value,
          ),
      ],
      beneficiaryEmployeeId: beneficiary == null || beneficiary.isEmpty
          ? null
          : beneficiary,
    );

    final validationError = request.validate();
    if (validationError != null) {
      return {'success': false, 'error': validationError};
    }

    try {
      final booking = await _apiService.createBooking(request);
      return {'success': true, 'data': booking};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to create your booking. Please try again.',
        ),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// POST /api/v1/bookings/{id}/cancel — direct cancellation for
  /// `PENDING_PAYMENT` bookings (no request body).
  Future<Map<String, dynamic>> cancelBooking({
    required String bookingId,
  }) async {
    final id = bookingId.trim();
    if (id.isEmpty) {
      return {'success': false, 'error': 'Booking not found.'};
    }
    try {
      final booking = await _apiService.cancelBooking(id);
      return {'success': true, 'data': booking};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to cancel your booking. Please try again.',
        ),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// POST /api/v1/bookings/{id}/cancellation-requests — vendor-reviewed
  /// cancellation for `CONFIRMED` bookings. Requires a 3..500 character
  /// [reason] and sends an `Idempotency-Key` header.
  Future<Map<String, dynamic>> requestCancellation({
    required String bookingId,
    required String reason,
    String? idempotencyKey,
  }) async {
    final id = bookingId.trim();
    final trimmedReason = reason.trim();
    if (id.isEmpty) {
      return {'success': false, 'error': 'Booking not found.'};
    }
    if (trimmedReason.length < 3) {
      return {
        'success': false,
        'error': 'Please provide a reason with at least 3 characters.',
      };
    }
    if (trimmedReason.length > 500) {
      return {
        'success': false,
        'error': 'Reason must be 500 characters or fewer.',
      };
    }
    final key = (idempotencyKey ?? '').trim().isNotEmpty
        ? idempotencyKey!.trim()
        : _newIdempotencyKey(id);

    try {
      final request = await _apiService.requestCancellation(
        bookingId: id,
        reason: trimmedReason,
        idempotencyKey: key,
      );
      return {'success': true, 'data': request};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback:
              'Unable to submit your cancellation request. Please try again.',
        ),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// GET /api/v1/bookings/{id}/cancellation-requests — cancellation request
  /// history for a booking.
  Future<Map<String, dynamic>> fetchCancellationRequests({
    required String bookingId,
  }) async {
    final id = bookingId.trim();
    if (id.isEmpty) {
      return {'success': false, 'error': 'Booking not found.'};
    }
    try {
      final requests = await _apiService.fetchCancellationRequests(id);
      return {'success': true, 'data': requests};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to load cancellation requests. Please try again.',
        ),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// GET /api/v1/bookings/{id}/collection — pickup status for a READY order.
  Future<Map<String, dynamic>> fetchCollection({
    required String bookingId,
  }) async {
    final id = bookingId.trim();
    if (id.isEmpty) {
      return {'success': false, 'error': 'Booking not found.'};
    }
    try {
      final collection = await _apiService.fetchCollection(id);
      return {'success': true, 'data': collection};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to load pickup details. Please try again.',
        ),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// GET /api/v1/bookings/{id} — latest state of one employee booking.
  Future<Map<String, dynamic>> fetchBooking({required String bookingId}) async {
    final id = bookingId.trim();
    if (id.isEmpty) {
      return {'success': false, 'error': 'Booking not found.'};
    }
    try {
      final booking = await _apiService.fetchBooking(id);
      return {'success': true, 'data': booking};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to load your booking. Please try again.',
        ),
        if (FoodApiError.code(e) != null) 'code': FoodApiError.code(e),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// POST /api/v1/bookings/{id}/payments — starts a Cashfree payment for a
  /// `PENDING_PAYMENT` booking. [customerPhone] must match
  /// `^[6-9][0-9]{9}$`; it is normalized and validated before any network
  /// call.
  ///
  /// The `Idempotency-Key` header (8..100 chars) is a UUID: pass the same
  /// key when retrying an attempt whose outcome is unknown so the server
  /// never creates two payments for one booking, and a fresh key (or omit
  /// [idempotencyKey]) only for a genuinely new payment attempt.
  Future<Map<String, dynamic>> createPayment({
    required String bookingId,
    required String customerPhone,
    String? idempotencyKey,
  }) async {
    final id = bookingId.trim();
    if (id.isEmpty) {
      return {'success': false, 'error': 'Booking not found.'};
    }
    final phone = normalizeCustomerPhone(customerPhone);
    if (!customerPhonePattern.hasMatch(phone)) {
      return {
        'success': false,
        'error': 'Please enter a valid 10-digit mobile number.',
      };
    }
    final key = (idempotencyKey ?? '').trim().isNotEmpty
        ? idempotencyKey!.trim()
        : newPaymentIdempotencyKey();
    try {
      final payment = await _apiService.createPayment(
        bookingId: id,
        customerPhone: phone,
        idempotencyKey: key,
      );
      return {'success': true, 'data': payment};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to start the payment. Please try again.',
        ),
        if (FoodApiError.code(e) != null) 'code': FoodApiError.code(e),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// POST /api/v1/payments/checkout — starts one Cashfree payment covering
  /// multiple pending bookings from the same vendor. The server calculates the
  /// total and confirms every booking together after a successful payment.
  Future<Map<String, dynamic>> createPaymentGroup({
    required List<String> bookingIds,
    required String customerPhone,
    String? idempotencyKey,
  }) async {
    final ids = <String>[];
    for (final raw in bookingIds) {
      final id = raw.trim();
      if (id.isNotEmpty && !ids.contains(id)) ids.add(id);
    }
    if (ids.isEmpty) {
      return {'success': false, 'error': 'No bookings selected for payment.'};
    }
    final phone = normalizeCustomerPhone(customerPhone);
    if (!customerPhonePattern.hasMatch(phone)) {
      return {
        'success': false,
        'error': 'Please enter a valid 10-digit mobile number.',
      };
    }
    final key = (idempotencyKey ?? '').trim().isNotEmpty
        ? idempotencyKey!.trim()
        : newPaymentIdempotencyKey();
    try {
      final payment = await _apiService.createPaymentGroup(
        bookingIds: ids,
        customerPhone: phone,
        idempotencyKey: key,
      );
      return {'success': true, 'data': payment};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to start the payment. Please try again.',
        ),
        if (FoodApiError.code(e) != null) 'code': FoodApiError.code(e),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// GET /api/v1/payments/{id} — payment status, used to poll the outcome
  /// after the Cashfree checkout returns to the app.
  Future<Map<String, dynamic>> fetchPayment({required String paymentId}) async {
    final id = paymentId.trim();
    if (id.isEmpty) {
      return {'success': false, 'error': 'Payment not found.'};
    }
    try {
      final payment = await _apiService.fetchPayment(id);
      return {'success': true, 'data': payment};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to load the payment status. Please try again.',
        ),
        if (FoodApiError.code(e) != null) 'code': FoodApiError.code(e),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  /// POST /api/v1/payments/{id}/reconcile — authoritative provider check used
  /// by the explicit "Check status" action and after checkout returns.
  Future<Map<String, dynamic>> reconcilePayment({
    required String paymentId,
  }) async {
    final id = paymentId.trim();
    if (id.isEmpty) {
      return {'success': false, 'error': 'Payment not found.'};
    }
    try {
      final payment = await _apiService.reconcilePayment(id);
      return {'success': true, 'data': payment};
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to verify the payment. Please try again.',
        ),
        if (FoodApiError.code(e) != null) 'code': FoodApiError.code(e),
      };
    } catch (_) {
      return {
        'success': false,
        'error': 'Something went wrong. Please try again.',
      };
    }
  }

  static String _newIdempotencyKey(String bookingId) {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final suffix = _random.nextInt(1 << 32).toRadixString(36);
    return 'cancel-$bookingId-$timestamp-$suffix';
  }

  /// A random RFC-4122 version-4 UUID for payment `Idempotency-Key`
  /// headers (36 chars, inside the 8..100 contract range). Idempotency
  /// keys are not secrets, so `Random.secure()` is not required.
  static String newPaymentIdempotencyKey() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40; // version 4
    bytes[8] = (bytes[8] & 0x3f) | 0x80; // RFC-4122 variant
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20, 32)}';
  }

  /// Maps a known MealFleet payment error to its friendly copy.
  static String paymentErrorMessage(String? code) {
    final normalized = (code ?? '').trim();
    return foodErrorMessages[normalized] ??
        'Unable to complete the payment. Please try again.';
  }
}
