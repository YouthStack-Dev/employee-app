import 'package:dio/dio.dart';

import '../constants/api_constants.dart';
import '../models/food_booking_model.dart';
import '../models/food_booking_request.dart';
import '../models/food_config_model.dart';
import '../models/food_menu_model.dart';
import '../models/food_session_model.dart';
import 'food_api_service.dart';

/// Food API access for the MealFleet (Food) backend.
///
/// Follows the [BookingService] conventions: every method returns
/// `{'success': true, 'data': ...}` or `{'success': false, 'error': ...}`.
/// The food API has **no `{success, data}` envelope** — responses are bare
/// JSON arrays/objects, parsed defensively here. Reads plus
/// [createBooking] exist; cancel / pay operations do not — nothing is ever
/// submitted automatically, callers must invoke write methods explicitly.
class FoodService {
  FoodService({FoodApiService? apiService})
      : _apiService = apiService ?? FoodApiService();

  final FoodApiService _apiService;

  static const List<String> _allowedStatuses = [
    'PENDING_PAYMENT',
    'CONFIRMED',
    'CANCELLED',
  ];

  /// GET /api/v1/session — authenticated food session (open schema).
  Future<Map<String, dynamic>> getSession() async {
    try {
      final response = await _apiService.dio.get(ApiConstants.foodSession);
      if (response.statusCode == 200) {
        final data = response.data;
        if (data is! Map) {
          return {'success': false, 'error': 'Empty response from server'};
        }
        return {
          'success': true,
          'data': FoodSession.fromJson(Map<String, dynamic>.from(data)),
        };
      }
      return {
        'success': false,
        'error': 'Unable to load your food session. Please try again.',
      };
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to load your food session. Please try again.',
        ),
      };
    } catch (_) {
      return {'success': false, 'error': 'Something went wrong. Please try again.'};
    }
  }

  /// GET /api/v1/menus/published — menus published for [serviceDate].
  Future<Map<String, dynamic>> fetchPublishedMenus({
    required String serviceDate,
    String? officeId,
  }) async {
    try {
      final response = await _apiService.dio.get(
        ApiConstants.foodPublishedMenus,
        queryParameters: {
          'service_date': serviceDate,
          if (officeId != null && officeId.isNotEmpty) 'office_id': officeId,
        },
      );
      if (response.statusCode == 200) {
        final data = response.data;
        if (data is! List) {
          return {'success': false, 'error': 'Empty response from server'};
        }
        final menus = data
            .whereType<Map>()
            .map((item) => MenuPublication.fromJson(Map<String, dynamic>.from(item)))
            .toList();
        return {'success': true, 'data': menus};
      }
      return {
        'success': false,
        'error': 'Unable to load today\'s menu. Please try again.',
      };
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to load today\'s menu. Please try again.',
        ),
      };
    } catch (_) {
      return {'success': false, 'error': 'Something went wrong. Please try again.'};
    }
  }

  /// GET /api/v1/menus/availability — calendar view of published menus in
  /// the inclusive range [dateFrom]..[dateTo] (spec: `date`, required).
  Future<Map<String, dynamic>> fetchMenuAvailability({
    required String dateFrom,
    required String dateTo,
    String? officeId,
  }) async {
    try {
      final response = await _apiService.dio.get(
        ApiConstants.foodMenuAvailability,
        queryParameters: {
          'date_from': dateFrom,
          'date_to': dateTo,
          if (officeId != null && officeId.isNotEmpty) 'office_id': officeId,
        },
      );
      if (response.statusCode == 200) {
        final data = response.data;
        if (data is! List) {
          return {'success': false, 'error': 'Empty response from server'};
        }
        final rows = data
            .whereType<Map>()
            .map((item) =>
                MenuAvailability.fromJson(Map<String, dynamic>.from(item)))
            .toList();
        return {'success': true, 'data': rows};
      }
      return {
        'success': false,
        'error': 'Unable to load menu availability. Please try again.',
      };
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to load menu availability. Please try again.',
        ),
      };
    } catch (_) {
      return {'success': false, 'error': 'Something went wrong. Please try again.'};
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
      return {
        'success': false,
        'error': 'Invalid booking status filter.',
      };
    }
    try {
      final response = await _apiService.dio.get(
        ApiConstants.foodBookings,
        queryParameters: {
          if (serviceDate != null && serviceDate.isNotEmpty)
            'service_date': serviceDate,
          if (status != null && status.isNotEmpty) 'status': status,
        },
      );
      if (response.statusCode == 200) {
        final data = response.data;
        if (data is! List) {
          return {'success': false, 'error': 'Empty response from server'};
        }
        final bookings = data
            .whereType<Map>()
            .map((item) => FoodBooking.fromJson(Map<String, dynamic>.from(item)))
            .toList();
        return {'success': true, 'data': bookings};
      }
      return {
        'success': false,
        'error': 'Unable to load your food bookings. Please try again.',
      };
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to load your food bookings. Please try again.',
        ),
      };
    } catch (_) {
      return {'success': false, 'error': 'Something went wrong. Please try again.'};
    }
  }

  /// GET /api/v1/food-config/delivery-windows/active — effective delivery
  /// windows (spec: explicitly *"for employees and vendors"*).
  Future<Map<String, dynamic>> fetchActiveDeliveryWindows({
    String? officeId,
  }) async {
    try {
      final response = await _apiService.dio.get(
        ApiConstants.foodDeliveryWindowsActive,
        queryParameters: {
          if (officeId != null && officeId.isNotEmpty) 'office_id': officeId,
        },
      );
      if (response.statusCode == 200) {
        final data = response.data;
        if (data is! List) {
          return {'success': false, 'error': 'Empty response from server'};
        }
        final windows = data
            .whereType<Map>()
            .map((item) =>
                ActiveDeliveryWindow.fromJson(Map<String, dynamic>.from(item)))
            .toList();
        return {'success': true, 'data': windows};
      }
      return {
        'success': false,
        'error': 'Unable to load delivery windows. Please try again.',
      };
    } on DioException catch (e) {
      return {
        'success': false,
        'error': FoodApiError.resolve(
          e,
          fallback: 'Unable to load delivery windows. Please try again.',
        ),
      };
    } catch (_) {
      return {'success': false, 'error': 'Something went wrong. Please try again.'};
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
      beneficiaryEmployeeId:
          beneficiary == null || beneficiary.isEmpty ? null : beneficiary,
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
      return {'success': false, 'error': 'Something went wrong. Please try again.'};
    }
  }
}
