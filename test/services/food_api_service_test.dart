import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:employee_flutter/constants/api_constants.dart';
import 'package:employee_flutter/constants/error_messages.dart';
import 'package:employee_flutter/models/food_booking_request.dart';
import 'package:employee_flutter/services/food_api_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ResponseSpec {
  _ResponseSpec(this.body, {this.statusCode = 200});

  final dynamic body;
  final int statusCode;
}

class _QueueAdapter implements HttpClientAdapter {
  _QueueAdapter(this._responses);

  final List<_ResponseSpec> _responses;
  final List<String> capturedUris = <String>[];
  final List<String> capturedMethods = <String>[];
  final List<Map<String, String>> capturedHeaders = <Map<String, String>>[];
  final List<String?> capturedBodies = <String?>[];
  int callCount = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    capturedUris.add(options.uri.toString());
    capturedMethods.add(options.method);
    capturedHeaders.add({
      for (final entry in options.headers.entries)
        entry.key.toString(): entry.value.toString(),
    });
    final bytes = requestStream == null
        ? <int>[]
        : await requestStream.fold<List<int>>(
            <int>[],
            (previous, chunk) => previous..addAll(chunk),
          );
    capturedBodies.add(bytes.isEmpty ? null : utf8.decode(bytes));
    final index = callCount < _responses.length
        ? callCount
        : _responses.length - 1;
    final spec = _responses[index];
    callCount++;
    return ResponseBody.fromString(
      jsonEncode(spec.body),
      spec.statusCode,
      headers: {
        'content-type': ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

FoodApiService _serviceWith(_QueueAdapter adapter) {
  final service = FoodApiService();
  service.dio.httpClientAdapter = adapter;
  return service;
}

Future<DioException> _captureDioError(Future<dynamic> request) async {
  try {
    await request;
    fail('Expected a DioException but the request succeeded.');
  } on DioException catch (e) {
    return e;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'access_token': 'test-token'});
  });

  test('requests target the MealFleet host', () async {
    final adapter = _QueueAdapter([_ResponseSpec(<String, dynamic>{})]);

    await _serviceWith(adapter).dio.get(ApiConstants.foodSession);

    expect(adapter.capturedUris.single, startsWith(ApiConstants.foodBaseUrl));
    expect(adapter.capturedUris.single, contains('/api/v1/session'));
  });

  test('attaches the Fleet access token as a Bearer header', () async {
    final adapter = _QueueAdapter([_ResponseSpec(<String, dynamic>{})]);

    await _serviceWith(adapter).dio.get(ApiConstants.foodSession);

    expect(
      adapter.capturedHeaders.single['Authorization'],
      'Bearer test-token',
    );
  });

  test('never sends an X-Tenant-Id header', () async {
    final adapter = _QueueAdapter([_ResponseSpec(<String, dynamic>{})]);

    await _serviceWith(adapter).dio.get(ApiConstants.foodSession);

    final headerKeys = adapter.capturedHeaders.single.keys.map(
      (k) => k.toLowerCase(),
    );
    expect(headerKeys.contains('x-tenant-id'), isFalse);
    expect(headerKeys.contains('authorization'), isTrue);
  });

  test('omits the Authorization header when no token is stored', () async {
    SharedPreferences.setMockInitialValues({});
    final adapter = _QueueAdapter([_ResponseSpec(<String, dynamic>{})]);

    await _serviceWith(adapter).dio.get(ApiConstants.foodSession);

    expect(
      adapter.capturedHeaders.single.containsKey('Authorization'),
      isFalse,
    );
  });

  test(
    'a Food-specific 401 does not clear the Fleet session or claim expiry',
    () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(<String, dynamic>{
          'detail': 'unauthorized',
        }, statusCode: 401),
      ]);

      final error = await _captureDioError(
        _serviceWith(adapter).dio.get(ApiConstants.foodSession),
      );

      expect(error.response?.statusCode, 401);
      expect(FoodApiError.resolve(error), contains('Food ordering'));
      expect(
        FoodApiError.resolve(error),
        isNot(contains('session has expired')),
      );

      // No refresh / logout side effects: the Fleet session stays intact.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('access_token'), 'test-token');
      expect(prefs.getString('refresh_token'), isNull);
    },
  );

  test('parses FastAPI 422 validation errors (detail array)', () async {
    final adapter = _QueueAdapter([
      _ResponseSpec(<String, dynamic>{
        'detail': [
          {
            'loc': ['body', 'quantity'],
            'msg': 'ensure this value is less than or equal to 100',
            'type': 'greater_than',
          },
        ],
      }, statusCode: 422),
    ]);

    final error = await _captureDioError(
      _serviceWith(adapter).dio.get(ApiConstants.foodSession),
    );

    final message = FoodApiError.resolve(error);
    expect(message, contains('quantity'));
    expect(message, contains('ensure this value is less than or equal to 100'));
  });

  test('summarizes multi-field 422 validation errors', () async {
    final adapter = _QueueAdapter([
      _ResponseSpec(<String, dynamic>{
        'detail': [
          {
            'loc': ['body', 'a'],
            'msg': 'field one is invalid',
            'type': 'value_error',
          },
          {
            'loc': ['body', 'b'],
            'msg': 'field two is invalid',
            'type': 'value_error',
          },
        ],
      }, statusCode: 422),
    ]);

    final error = await _captureDioError(
      _serviceWith(adapter).dio.get(ApiConstants.foodSession),
    );

    final message = FoodApiError.resolve(error);
    expect(message, startsWith('2 fields are invalid'));
    expect(message, contains('a: field one is invalid'));
    expect(message, contains('b: field two is invalid'));
  });

  test('surfaces a structured INVALID_FOOD_IDENTITY auth error', () async {
    final adapter = _QueueAdapter([
      _ResponseSpec(<String, dynamic>{
        'detail': <String, dynamic>{
          'code': 'INVALID_FOOD_IDENTITY',
          'message': 'Fleet identity is not authorized for MealFleet',
        },
      }, statusCode: 401),
    ]);

    final error = await _captureDioError(
      _serviceWith(adapter).dio.get(ApiConstants.foodSession),
    );

    expect(error.response?.statusCode, 401);
    expect(
      FoodApiError.resolve(error),
      "Your account isn't authorized for the Food service.",
    );
  });

  test('surfaces another structured authentication error', () async {
    final adapter = _QueueAdapter([
      _ResponseSpec(<String, dynamic>{
        'detail': <String, dynamic>{
          'code': 'TENANT_NOT_PROVISIONED',
          'message': 'Tenant is not provisioned for MealFleet',
        },
      }, statusCode: 403),
    ]);

    final error = await _captureDioError(
      _serviceWith(adapter).dio.get(ApiConstants.foodSession),
    );

    expect(error.response?.statusCode, 403);
    expect(
      FoodApiError.resolve(error),
      'Tenant is not provisioned for MealFleet',
    );
  });

  test('uses the structured code when no message is provided', () async {
    final adapter = _QueueAdapter([
      _ResponseSpec(<String, dynamic>{
        'detail': <String, dynamic>{'code': 'INVALID_FOOD_IDENTITY'},
      }, statusCode: 401),
    ]);

    final error = await _captureDioError(
      _serviceWith(adapter).dio.get(ApiConstants.foodSession),
    );

    expect(
      FoodApiError.resolve(error),
      "Your account isn't authorized for the Food service.",
    );
  });

  test(
    'falls back to the status copy when a structured body is malformed',
    () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(<String, dynamic>{
          'detail': <String, dynamic>{
            'code': 123,
            'message': <String>['not', 'a', 'string'],
          },
        }, statusCode: 401),
      ]);

      final error = await _captureDioError(
        _serviceWith(adapter).dio.get(ApiConstants.foodSession),
      );

      expect(FoodApiError.resolve(error), contains('Food ordering'));
    },
  );

  test('falls back to the status copy for an empty response body', () async {
    final adapter = _QueueAdapter([_ResponseSpec(null, statusCode: 401)]);

    final error = await _captureDioError(
      _serviceWith(adapter).dio.get(ApiConstants.foodSession),
    );

    expect(FoodApiError.resolve(error), contains('Food ordering'));
  });

  test('falls back to shared status-code copy for 500', () async {
    final adapter = _QueueAdapter([
      _ResponseSpec(<String, dynamic>{}, statusCode: 500),
    ]);

    final error = await _captureDioError(
      _serviceWith(adapter).dio.get(ApiConstants.foodSession),
    );

    expect(FoodApiError.resolve(error), AppErrorMessages.fromStatusCode(500));
  });

  group('createBooking (POST /api/v1/bookings)', () {
    const bookingOutBody = <String, dynamic>{
      'id': 'bk_1',
      'publication_id': 'pub_1',
      'vendor_id': 'vend_1',
      'booked_by_employee_id': 'EMP001',
      'beneficiary_employee_id': 'EMP001',
      'office_id': 'OFF001',
      'service_date': '2026-12-20',
      'meal_type': 'LUNCH',
      'food_type': 'BOTH',
      'status': 'PENDING_PAYMENT',
      'fulfillment_status': null,
      'collection_status': null,
      'payer_type': 'EMPLOYEE',
      'total_amount': '51.00',
      'booked_at': '2026-12-18T10:00:00Z',
      'cancelled_at': null,
      'delivered_at': null,
      'delivered_by_type': null,
      'box_code': null,
      'items': <dynamic>[
        <String, dynamic>{
          'id': 'bi_1',
          'publication_item_id': 'pit_1',
          'item_name': 'Masala Dosa',
          'dietary_type': 'VEG',
          'unit_price': '25.50',
          'quantity': 2,
          'line_total': '51.00',
        },
      ],
    };

    FoodBookingRequest sampleRequest() => const FoodBookingRequest(
      publicationId: 'pub_1',
      items: [FoodBookingItemRequest(publicationItemId: 'pit_1', quantity: 2)],
    );

    test('POSTs to /api/v1/bookings with the exact contract body', () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(bookingOutBody, statusCode: 201),
      ]);

      await _serviceWith(adapter).createBooking(sampleRequest());

      expect(adapter.callCount, 1);
      expect(adapter.capturedMethods.single, 'POST');
      expect(
        adapter.capturedUris.single,
        '${ApiConstants.foodBaseUrl}/api/v1/bookings',
      );
      expect(jsonDecode(adapter.capturedBodies.single!), <String, dynamic>{
        'publication_id': 'pub_1',
        'items': <dynamic>[
          <String, dynamic>{'publication_item_id': 'pit_1', 'quantity': 2},
        ],
      });
      expect(
        adapter.capturedHeaders.single['Authorization'],
        'Bearer test-token',
      );
    });

    test('parses the HTTP 201 body into a FoodBooking', () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(bookingOutBody, statusCode: 201),
      ]);

      final booking = await _serviceWith(
        adapter,
      ).createBooking(sampleRequest());

      expect(booking.id, 'bk_1');
      expect(booking.publicationId, 'pub_1');
      expect(booking.status, 'PENDING_PAYMENT');
      expect(booking.serviceDate, '2026-12-20');
      expect(booking.totalAmount, '51.00');
      expect(booking.items.single.publicationItemId, 'pit_1');
      expect(booking.items.single.quantity, 2);
    });

    test('a 401 surfaces as DioException with Food-specific copy', () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(<String, dynamic>{
          'detail': 'unauthorized',
        }, statusCode: 401),
      ]);

      final error = await _captureDioError(
        _serviceWith(adapter).createBooking(sampleRequest()),
      );

      expect(error.response?.statusCode, 401);
      expect(FoodApiError.resolve(error), contains('Food ordering'));
    });

    test('a 422 validation error keeps the FastAPI detail message', () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(<String, dynamic>{
          'detail': [
            {
              'loc': ['body', 'items', 0, 'quantity'],
              'msg': 'ensure this value is less than or equal to 100',
              'type': 'greater_than_equal',
            },
          ],
        }, statusCode: 422),
      ]);

      final error = await _captureDioError(
        _serviceWith(adapter).createBooking(sampleRequest()),
      );

      expect(error.response?.statusCode, 422);
      final message = FoodApiError.resolve(error);
      expect(message, contains('quantity'));
      expect(
        message,
        contains('ensure this value is less than or equal to 100'),
      );
    });
  });

  group('cancellation and collection endpoints', () {
    const bookingBody = <String, dynamic>{
      'id': 'bk_1',
      'status': 'CANCELLED',
      'total_amount': '51.00',
    };
    const requestBody = <String, dynamic>{
      'id': 'cr_1',
      'booking_id': 'bk_1',
      'employee_id': 'EMP001',
      'reason': 'Out of office',
      'status': 'PENDING',
      'vendor_response': null,
      'refund_id': null,
      'requested_at': '2026-12-18T10:00:00Z',
      'reviewed_at': null,
    };
    const collectionBody = <String, dynamic>{
      'booking_id': 'bk_1',
      'status': 'PENDING',
      'service_date': '2026-12-20',
      'meal_type': 'LUNCH',
      'collection_deadline': '2026-12-20T14:00:00Z',
      'grace_period_minutes': 15,
    };

    test('cancelBooking POSTs to /bookings/{id}/cancel with no body', () async {
      final adapter = _QueueAdapter([_ResponseSpec(bookingBody)]);
      final booking = await _serviceWith(adapter).cancelBooking('bk_1');
      expect(adapter.capturedMethods.single, 'POST');
      expect(
        adapter.capturedUris.single,
        '${ApiConstants.foodBaseUrl}/api/v1/bookings/bk_1/cancel',
      );
      expect(adapter.capturedBodies.single, isNull);
      expect(booking.status, 'CANCELLED');
    });

    test('requestCancellation POSTs reason and Idempotency-Key header', () async {
      final adapter = _QueueAdapter([_ResponseSpec(requestBody)]);
      final request = await _serviceWith(adapter).requestCancellation(
        bookingId: 'bk_1',
        reason: 'Out of office',
        idempotencyKey: 'cancel-key-1',
      );
      expect(adapter.capturedMethods.single, 'POST');
      expect(
        adapter.capturedUris.single,
        '${ApiConstants.foodBaseUrl}/api/v1/bookings/bk_1/cancellation-requests',
      );
      expect(jsonDecode(adapter.capturedBodies.single!), <String, dynamic>{
        'reason': 'Out of office',
      });
      expect(adapter.capturedHeaders.single['Idempotency-Key'], 'cancel-key-1');
      expect(
        adapter.capturedHeaders.single['Authorization'],
        'Bearer test-token',
      );
      expect(request.status, 'PENDING');
      expect(request.id, 'cr_1');
    });

    test('fetchCancellationRequests GETs the booking request history', () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(<dynamic>[requestBody]),
      ]);
      final rows = await _serviceWith(
        adapter,
      ).fetchCancellationRequests('bk_1');
      expect(adapter.capturedMethods.single, 'GET');
      expect(
        adapter.capturedUris.single,
        '${ApiConstants.foodBaseUrl}/api/v1/bookings/bk_1/cancellation-requests',
      );
      expect(rows, hasLength(1));
      expect(rows.first.reason, 'Out of office');
    });

    test('fetchCollection GETs pickup details', () async {
      final adapter = _QueueAdapter([_ResponseSpec(collectionBody)]);
      final collection = await _serviceWith(adapter).fetchCollection('bk_1');
      expect(adapter.capturedMethods.single, 'GET');
      expect(
        adapter.capturedUris.single,
        '${ApiConstants.foodBaseUrl}/api/v1/bookings/bk_1/collection',
      );
      expect(collection.status, 'PENDING');
      expect(collection.gracePeriodMinutes, 15);
    });

    test(
      'maps known MealFleet cancellation error codes to friendly copy',
      () async {
        final adapter = _QueueAdapter([
          _ResponseSpec(<String, dynamic>{
            'detail': <String, dynamic>{
              'code': 'FOOD_CANCELLATION_CUTOFF_PASSED',
              'message': 'raw backend message',
            },
          }, statusCode: 409),
        ]);
        final error = await _captureDioError(
          _serviceWith(adapter).cancelBooking('bk_1'),
        );
        expect(
          FoodApiError.resolve(error),
          'The cancellation cutoff has passed.',
        );
      },
    );
  });
}
