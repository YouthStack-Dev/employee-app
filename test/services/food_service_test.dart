import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:employee_flutter/models/food_booking_model.dart';
import 'package:employee_flutter/models/food_cancellation_request_model.dart';
import 'package:employee_flutter/models/food_collection_model.dart';
import 'package:employee_flutter/models/food_config_model.dart';
import 'package:employee_flutter/models/food_access_status_model.dart';
import 'package:employee_flutter/models/food_menu_model.dart';
import 'package:employee_flutter/models/food_timeline_model.dart';
import 'package:employee_flutter/models/food_payment_model.dart';
import 'package:employee_flutter/models/food_session_model.dart';
import 'package:employee_flutter/services/food_api_service.dart';
import 'package:employee_flutter/services/food_service.dart';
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
  final List<String?> capturedBodies = <String?>[];
  final List<Map<String, String>> capturedHeaders = <Map<String, String>>[];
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

FoodService _serviceWith(_QueueAdapter adapter) {
  final foodApiService = FoodApiService()..dio.httpClientAdapter = adapter;
  return FoodService(apiService: foodApiService);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'access_token': 'test-token'});
  });

  test('getSession parses an open object and keeps unknown fields', () async {
    final adapter = _QueueAdapter([
      _ResponseSpec(<String, dynamic>{
        'employee_id': 'EMP001',
        'tenant_id': 'TEN001',
        'role': 'EMPLOYEE',
        'office_id': 'OFF001',
        'undocumented_field': 'kept',
      }),
    ]);

    final result = await _serviceWith(adapter).getSession();

    expect(result['success'], isTrue);
    final session = result['data'] as FoodSession;
    expect(session.employeeId, 'EMP001');
    expect(session.tenantId, 'TEN001');
    expect(session.role, 'EMPLOYEE');
    expect(session.officeId, 'OFF001');
    expect(session.raw['undocumented_field'], 'kept');
  });

  test(
    'fetchPublishedMenus parses a bare array with string ids and prices',
    () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(<dynamic>[
          <String, dynamic>{
            'id': 'pub_1',
            'menu_id': 'menu_1',
            'vendor_id': 'vend_1',
            'service_date': '2026-12-20',
            'meal_type': 'LUNCH',
            'food_type': 'BOTH',
            'status': 'PUBLISHED',
            'items': <dynamic>[
              <String, dynamic>{
                'id': 'pit_1',
                'menu_item_id': 'mi_1',
                'item_name': 'Masala Dosa',
                'price': '25.50',
                'is_available': true,
                'dietary_type': 'VEG',
                'sort_order': 1,
              },
            ],
          },
        ]),
      ]);

      final result = await _serviceWith(
        adapter,
      ).fetchPublishedMenus(serviceDate: '2026-12-20');

      expect(result['success'], isTrue);
      expect(adapter.capturedUris.single, contains('service_date=2026-12-20'));
      final menus = result['data'] as List<MenuPublication>;
      expect(menus, hasLength(1));
      expect(menus.first.id, 'pub_1');
      expect(menus.first.items.single.price, '25.50');
      expect(menus.first.items.single.itemName, 'Masala Dosa');
    },
  );

  test('fetchMenuAvailability sends required dates and parses rows', () async {
    final adapter = _QueueAdapter([
      _ResponseSpec(<dynamic>[
        <String, dynamic>{
          'service_date': '2026-12-21',
          'publication_id': 'pub_2',
          'menu_id': 'menu_2',
          'menu_name': 'Weekly Special',
          'office_id': 'OFF001',
          'office_name': 'HQ',
          'meal_type': 'BREAKFAST',
          'food_type': 'VEG',
          'status': 'PUBLISHED',
        },
      ]),
    ]);

    final result = await _serviceWith(
      adapter,
    ).fetchMenuAvailability(dateFrom: '2026-12-20', dateTo: '2026-12-26');

    expect(result['success'], isTrue);
    expect(adapter.capturedUris.single, contains('date_from=2026-12-20'));
    expect(adapter.capturedUris.single, contains('date_to=2026-12-26'));
    final rows = result['data'] as List<MenuAvailability>;
    expect(rows, hasLength(1));
    expect(rows.first.publicationId, 'pub_2');
    expect(rows.first.mealType, 'BREAKFAST');
  });

  test(
    'fetchBookings parses a bare array and forwards the status filter',
    () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(<dynamic>[
          <String, dynamic>{
            'id': 'bk_1',
            'publication_id': 'pub_1',
            'service_date': '2026-12-20',
            'meal_type': 'LUNCH',
            'food_type': 'BOTH',
            'status': 'CONFIRMED',
            'fulfillment_status': 'NEW',
            'payer_type': 'COMPANY',
            'total_amount': '51.00',
            'box_code': 'AB12',
            'items': <dynamic>[
              <String, dynamic>{
                'id': 'bi_1',
                'publication_item_id': 'pit_1',
                'item_name': 'Masala Dosa',
                'unit_price': '25.50',
                'quantity': 2,
                'line_total': '51.00',
              },
            ],
          },
        ]),
      ]);

      final result = await _serviceWith(
        adapter,
      ).fetchBookings(serviceDate: '2026-12-20', status: 'CONFIRMED');

      expect(result['success'], isTrue);
      expect(adapter.capturedUris.single, contains('status=CONFIRMED'));
      expect(adapter.capturedUris.single, contains('service_date=2026-12-20'));
      final bookings = result['data'] as List<FoodBooking>;
      expect(bookings, hasLength(1));
      expect(bookings.first.status, 'CONFIRMED');
      expect(bookings.first.totalAmount, '51.00');
      expect(bookings.first.items.single.quantity, 2);
    },
  );

  test(
    'fetchBookings rejects a status outside the spec enum without a call',
    () async {
      final adapter = _QueueAdapter([_ResponseSpec(<dynamic>[])]);

      final result = await _serviceWith(adapter).fetchBookings(status: 'BOGUS');

      expect(result['success'], isFalse);
      expect(result['error'], isA<String>());
      expect(adapter.callCount, 0);
    },
  );

  test('fetchActiveDeliveryWindows keeps omitted fields null', () async {
    final adapter = _QueueAdapter([
      _ResponseSpec(<dynamic>[
        <String, dynamic>{
          'office_id': 'OFF001',
          'meal_type': 'LUNCH',
          'window_start': '12:30',
          // window_end intentionally omitted — no client-side default
        },
      ]),
    ]);

    final result = await _serviceWith(adapter).fetchActiveDeliveryWindows();

    expect(result['success'], isTrue);
    final windows = result['data'] as List<ActiveDeliveryWindow>;
    expect(windows, hasLength(1));
    expect(windows.first.windowStart, '12:30');
    expect(windows.first.windowEnd, isNull);
  });

  test('empty bare arrays yield success with an empty list', () async {
    final adapter = _QueueAdapter([_ResponseSpec(<dynamic>[])]);

    final result = await _serviceWith(adapter).fetchBookings();

    expect(result['success'], isTrue);
    expect(result['data'], isEmpty);
  });

  test('maps server errors to a non-empty user-facing message', () async {
    final adapter = _QueueAdapter([
      _ResponseSpec(<String, dynamic>{}, statusCode: 500),
    ]);

    final result = await _serviceWith(adapter).getSession();

    expect(result['success'], isFalse);
    expect(result['error'], isA<String>());
    expect((result['error'] as String).isNotEmpty, isTrue);
  });

  test(
    'maps FastAPI 422 responses to a non-empty user-facing message',
    () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(<String, dynamic>{
          'detail': [
            {
              'loc': ['query', 'service_date'],
              'msg': 'field required',
              'type': 'missing',
            },
          ],
        }, statusCode: 422),
      ]);

      final result = await _serviceWith(
        adapter,
      ).fetchPublishedMenus(serviceDate: '2026-12-20');

      expect(result['success'], isFalse);
      expect(result['error'], contains('service_date'));
      expect(result['error'], contains('field required'));
    },
  );

  group('createBooking', () {
    const bookingOutBody = <String, dynamic>{
      'id': 'bk_9',
      'publication_id': 'pub_9',
      'vendor_id': 'vend_1',
      'booked_by_employee_id': 'EMP001',
      'beneficiary_employee_id': null,
      'office_id': 'OFF001',
      'service_date': '2026-12-22',
      'meal_type': 'BREAKFAST',
      'food_type': 'VEG',
      'status': 'PENDING_PAYMENT',
      'total_amount': '76.50',
      'items': <dynamic>[
        <String, dynamic>{
          'id': 'bi_9',
          'publication_item_id': 'pit_9',
          'item_name': 'Idli',
          'unit_price': '25.50',
          'quantity': 3,
          'line_total': '76.50',
        },
      ],
    };

    test(
      'delegates one POST per call with publication id and quantities',
      () async {
        final adapter = _QueueAdapter([
          _ResponseSpec(bookingOutBody, statusCode: 201),
        ]);

        final result = await _serviceWith(adapter).createBooking(
          publicationId: 'pub_9',
          itemQuantities: {'pit_9': 3, 'pit_10': 1},
        );

        expect(result['success'], isTrue);
        expect(adapter.callCount, 1);
        expect(adapter.capturedMethods.single, 'POST');
        expect(adapter.capturedUris.single, contains('/api/v1/bookings'));
        final body =
            jsonDecode(adapter.capturedBodies.single!) as Map<String, dynamic>;
        expect(body['publication_id'], 'pub_9');
        expect(body['items'], hasLength(2));
        expect(body['items'][0], {
          'publication_item_id': 'pit_9',
          'quantity': 3,
        });
        expect(
          body.keys,
          isNot(contains(anyOf('price', 'total_amount', 'service_date'))),
        );
      },
    );

    test('returns the parsed FoodBooking response', () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(bookingOutBody, statusCode: 201),
      ]);

      final result = await _serviceWith(
        adapter,
      ).createBooking(publicationId: 'pub_9', itemQuantities: {'pit_9': 3});

      expect(result['success'], isTrue);
      final booking = result['data'] as FoodBooking;
      expect(booking.id, 'bk_9');
      expect(booking.status, 'PENDING_PAYMENT');
      expect(booking.mealType, 'BREAKFAST');
      expect(booking.items.single.quantity, 3);
    });

    test('forwards beneficiary_employee_id when provided', () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(bookingOutBody, statusCode: 201),
      ]);

      final result = await _serviceWith(adapter).createBooking(
        publicationId: 'pub_9',
        itemQuantities: {'pit_9': 3},
        beneficiaryEmployeeId: 'EMP002',
      );

      expect(result['success'], isTrue);
      final body =
          jsonDecode(adapter.capturedBodies.single!) as Map<String, dynamic>;
      expect(body['beneficiary_employee_id'], 'EMP002');
    });

    test('omits a blank beneficiary without changing normal booking', () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(bookingOutBody, statusCode: 201),
      ]);

      final result = await _serviceWith(adapter).createBooking(
        publicationId: 'pub_9',
        itemQuantities: {'pit_9': 3},
        beneficiaryEmployeeId: '   ',
      );

      expect(result['success'], isTrue);
      final body =
          jsonDecode(adapter.capturedBodies.single!) as Map<String, dynamic>;
      expect(body.keys, isNot(contains('beneficiary_employee_id')));
    });

    test('rejects invalid input without any network call', () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(bookingOutBody, statusCode: 201),
      ]);
      final service = _serviceWith(adapter);

      final emptyItems = await service.createBooking(
        publicationId: 'pub_9',
        itemQuantities: const {},
      );
      final blankPublication = await service.createBooking(
        publicationId: '  ',
        itemQuantities: {'pit_9': 3},
      );
      final zeroQuantity = await service.createBooking(
        publicationId: 'pub_9',
        itemQuantities: {'pit_9': 0},
      );
      final overQuantity = await service.createBooking(
        publicationId: 'pub_9',
        itemQuantities: {'pit_9': 101},
      );

      for (final result in [
        emptyItems,
        blankPublication,
        zeroQuantity,
        overQuantity,
      ]) {
        expect(result['success'], isFalse);
        expect(result['error'], isA<String>());
        expect((result['error'] as String).isNotEmpty, isTrue);
      }
      expect(adapter.callCount, 0);
    });

    test('propagates a 422 API error as a resolved message', () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(<String, dynamic>{
          'detail': [
            {
              'loc': ['body', 'publication_id'],
              'msg': 'Publication is not open for booking',
              'type': 'value_error',
            },
          ],
        }, statusCode: 422),
      ]);

      final result = await _serviceWith(
        adapter,
      ).createBooking(publicationId: 'pub_9', itemQuantities: {'pit_9': 3});

      expect(result['success'], isFalse);
      expect(result['error'], contains('Publication is not open for booking'));
    });

    test('propagates a 401 auth error without touching the session', () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(<String, dynamic>{
          'detail': 'unauthorized',
        }, statusCode: 401),
      ]);

      final result = await _serviceWith(
        adapter,
      ).createBooking(publicationId: 'pub_9', itemQuantities: {'pit_9': 3});

      expect(result['success'], isFalse);
      expect(result['error'], contains('Food ordering'));
      expect(result['error'], isNot(contains('session has expired')));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('access_token'), 'test-token');
      expect(prefs.getString('refresh_token'), isNull);
    });
  });

  group('cancellation and collection', () {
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

    test(
      'cancelBooking POSTs direct cancel and parses the cancelled booking',
      () async {
        final adapter = _QueueAdapter([
          _ResponseSpec(<String, dynamic>{
            'id': 'bk_1',
            'status': 'CANCELLED',
            'total_amount': '51.00',
          }),
        ]);

        final result = await _serviceWith(
          adapter,
        ).cancelBooking(bookingId: 'bk_1');

        expect(result['success'], isTrue);
        final booking = result['data'] as FoodBooking;
        expect(booking.status, 'CANCELLED');
        expect(adapter.capturedMethods.single, 'POST');
        expect(
          adapter.capturedUris.single,
          endsWith('/api/v1/bookings/bk_1/cancel'),
        );
      },
    );

    test('cancelBooking rejects a blank id without a network call', () async {
      final adapter = _QueueAdapter([_ResponseSpec(<dynamic>[])]);
      final result = await _serviceWith(adapter).cancelBooking(bookingId: '  ');
      expect(result['success'], isFalse);
      expect(result['error'], isA<String>());
      expect(adapter.callCount, 0);
    });

    test(
      'requestCancellation validates reason and sends Idempotency-Key',
      () async {
        final adapter = _QueueAdapter([_ResponseSpec(requestBody)]);

        final shortReason = await _serviceWith(
          adapter,
        ).requestCancellation(bookingId: 'bk_1', reason: ' x ');
        expect(shortReason['success'], isFalse);
        expect(adapter.callCount, 0);

        final result = await _serviceWith(
          adapter,
        ).requestCancellation(bookingId: 'bk_1', reason: 'Out of office');
        expect(result['success'], isTrue);
        final request = result['data'] as FoodCancellationRequest;
        expect(request.status, 'PENDING');
        expect(adapter.capturedMethods.single, 'POST');
        expect(
          adapter.capturedUris.single,
          endsWith('/api/v1/bookings/bk_1/cancellation-requests'),
        );
        expect(jsonDecode(adapter.capturedBodies.single!), {
          'reason': 'Out of office',
        });
        final key = adapter.capturedHeaders.single['Idempotency-Key'];
        expect(key, isNotNull);
        expect(key, startsWith('cancel-bk_1-'));
      },
    );

    test('requestCancellation forwards an explicit Idempotency-Key', () async {
      final adapter = _QueueAdapter([_ResponseSpec(requestBody)]);
      await _serviceWith(adapter).requestCancellation(
        bookingId: 'bk_1',
        reason: 'Out of office',
        idempotencyKey: 'my-key',
      );
      expect(adapter.capturedHeaders.single['Idempotency-Key'], 'my-key');
    });

    test('requestCancellation maps completed-booking rejection copy', () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(<String, dynamic>{
          'detail': {
            'code': 'FOOD_BOOKING_ALREADY_COMPLETED',
            'message': 'Completed bookings cannot be cancelled',
          },
        }, statusCode: 409),
      ]);

      final result = await _serviceWith(
        adapter,
      ).requestCancellation(bookingId: 'bk_1', reason: 'Out of office');

      expect(result['success'], isFalse);
      expect(result['error'], 'Completed bookings cannot be cancelled.');
    });

    test(
      'fetchCancellationRequests and fetchCollection parse responses',
      () async {
        final adapter = _QueueAdapter([
          _ResponseSpec(<dynamic>[requestBody]),
          _ResponseSpec(<String, dynamic>{
            'booking_id': 'bk_1',
            'status': 'COLLECTED',
            'collected_at': '2026-12-20T12:40:00Z',
          }),
        ]);

        final requests = await _serviceWith(
          adapter,
        ).fetchCancellationRequests(bookingId: 'bk_1');
        expect(requests['success'], isTrue);
        final rows = requests['data'] as List<FoodCancellationRequest>;
        expect(rows.single.status, 'PENDING');

        final collection = await _serviceWith(
          adapter,
        ).fetchCollection(bookingId: 'bk_1');
        expect(collection['success'], isTrue);
        final details = collection['data'] as FoodCollection;
        expect(details.status, 'COLLECTED');
        expect(details.collectedAt, '2026-12-20T12:40:00Z');
      },
    );
  });

  group('payments', () {
    test(
      'createPayment rejects an invalid phone without a network call',
      () async {
        final adapter = _QueueAdapter([_ResponseSpec(<String, dynamic>{})]);

        final result = await _serviceWith(
          adapter,
        ).createPayment(bookingId: 'bk_1', customerPhone: '12345');

        expect(result['success'], isFalse);
        expect(result['error'], contains('valid 10-digit'));
        expect(adapter.callCount, 0);
      },
    );

    test(
      'createPayment normalizes the phone and sends Idempotency-Key',
      () async {
        final adapter = _QueueAdapter([
          _ResponseSpec(<String, dynamic>{
            'id': 'pay_1',
            'booking_id': 'bk_1',
            'payment_session_id': 'session_1',
            'checkout_environment': 'SANDBOX',
            'amount': '240.00',
            'currency': 'INR',
            'status': 'PENDING',
          }),
        ]);

        final result = await _serviceWith(adapter).createPayment(
          bookingId: 'bk_1',
          customerPhone: '+91 98765 43210',
          idempotencyKey: 'idem-key-123',
        );

        expect(result['success'], isTrue);
        final payment = result['data'] as FoodPayment;
        expect(payment.id, 'pay_1');
        expect(payment.paymentSessionId, 'session_1');
        expect(adapter.capturedMethods.single, 'POST');
        expect(
          adapter.capturedUris.single,
          endsWith('/api/v1/bookings/bk_1/payments'),
        );
        expect(jsonDecode(adapter.capturedBodies.single!), {
          'customer_phone': '9876543210',
        });
        expect(
          adapter.capturedHeaders.single['Idempotency-Key'],
          'idem-key-123',
        );
      },
    );

    test('createPaymentGroup sends all booking ids in one checkout', () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(<String, dynamic>{
          'id': 'pay_group',
          'booking_id': 'bk_1',
          'booking_ids': <dynamic>['bk_1', 'bk_2'],
          'payment_session_id': 'session_group',
          'amount': '240.00',
          'currency': 'INR',
          'status': 'PENDING',
        }),
      ]);

      final result = await _serviceWith(adapter).createPaymentGroup(
        bookingIds: const ['bk_1', 'bk_2'],
        customerPhone: '+91 98765 43210',
        idempotencyKey: 'group-key-123',
      );

      expect(result['success'], isTrue);
      final payment = result['data'] as FoodPayment;
      expect(payment.coversMultipleBookings, isTrue);
      expect(payment.coveredBookingIds, ['bk_1', 'bk_2']);
      expect(jsonDecode(adapter.capturedBodies.single!), {
        'booking_ids': ['bk_1', 'bk_2'],
        'customer_phone': '9876543210',
      });
      expect(
        adapter.capturedHeaders.single['Idempotency-Key'],
        'group-key-123',
      );
    });

    test(
      'createPaymentGroup rejects an empty booking list without a network call',
      () async {
        final adapter = _QueueAdapter([_ResponseSpec(<String, dynamic>{})]);

        final result = await _serviceWith(adapter).createPaymentGroup(
          bookingIds: const [' ', ''],
          customerPhone: '9876543210',
        );

        expect(result['success'], isFalse);
        expect(adapter.callCount, 0);
      },
    );

    test('createPayment returns the MealFleet error code', () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(<String, dynamic>{
          'detail': {
            'code': 'FOOD_COMPANY_PAID_BOOKING',
            'message': 'Company paid',
          },
        }, statusCode: 409),
      ]);

      final result = await _serviceWith(
        adapter,
      ).createPayment(bookingId: 'bk_1', customerPhone: '9876543210');

      expect(result['success'], isFalse);
      expect(result['code'], 'FOOD_COMPANY_PAID_BOOKING');
    });

    test('reconcilePayment POSTs to the reconcile endpoint', () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(<String, dynamic>{
          'id': 'pay_1',
          'booking_id': 'bk_1',
          'status': 'SUCCEEDED',
          'amount': '240.00',
          'currency': 'INR',
        }),
      ]);

      final result = await _serviceWith(
        adapter,
      ).reconcilePayment(paymentId: 'pay_1');

      expect(result['success'], isTrue);
      final payment = result['data'] as FoodPayment;
      expect(payment.status, 'SUCCEEDED');
      expect(adapter.capturedMethods.single, 'POST');
      expect(
        adapter.capturedUris.single,
        endsWith('/api/v1/payments/pay_1/reconcile'),
      );
    });

    test('fetchBooking parses payer type and latest status', () async {
      final adapter = _QueueAdapter([
        _ResponseSpec(<String, dynamic>{
          'id': 'bk_1',
          'status': 'CONFIRMED',
          'payer_type': 'EMPLOYEE',
          'total_amount': '240.00',
        }),
      ]);

      final result = await _serviceWith(
        adapter,
      ).fetchBooking(bookingId: 'bk_1');

      expect(result['success'], isTrue);
      final booking = result['data'] as FoodBooking;
      expect(booking.isConfirmed, isTrue);
      expect(booking.isEmployeePaid, isTrue);
      expect(adapter.capturedMethods.single, 'GET');
      expect(adapter.capturedUris.single, endsWith('/api/v1/bookings/bk_1'));
    });
  });

  test('fetchAccessStatus parses the effective access decision', () async {
    final adapter = _QueueAdapter([
      _ResponseSpec(<String, dynamic>{
        'allowed': false,
        'code': 'FOOD_EMPLOYEE_ACCESS_DISABLED',
        'message': 'Employee is not enabled for Food service at this office',
        'office_id': 'office-1',
        'tenant_enabled': true,
        'office_enabled': true,
        'employee_access_configured': true,
        'employee_access_enabled': false,
      }),
    ]);

    final result = await _serviceWith(adapter).fetchAccessStatus();

    expect(result['success'], isTrue);
    final status = result['data'] as FoodAccessStatus;
    expect(status.isAllowed, isFalse);
    expect(status.code, 'FOOD_EMPLOYEE_ACCESS_DISABLED');
    expect(status.employeeAccessEnabled, isFalse);
  });

  test('fetchBookingTimeline parses booking and payment events', () async {
    final adapter = _QueueAdapter([
      _ResponseSpec(<dynamic>[
        <String, dynamic>{
          'id': 'event_1',
          'event_type': 'BOOKING_CREATED',
          'to_status': 'CREATED',
          'occurred_at': '2026-12-29T10:00:00Z',
          'details': <String, dynamic>{'meal_type': 'LUNCH'},
        },
      ]),
    ]);

    final result = await _serviceWith(
      adapter,
    ).fetchBookingTimeline(bookingId: 'bk_1');

    expect(result['success'], isTrue);
    final events = result['data'] as List<FoodBookingTimelineEvent>;
    expect(events.single.eventType, 'BOOKING_CREATED');
    expect(events.single.details?['meal_type'], 'LUNCH');
  });

  test('fetchBookingRefunds parses employee refund history', () async {
    final adapter = _QueueAdapter([
      _ResponseSpec(<dynamic>[
        <String, dynamic>{
          'id': 'refund_1',
          'booking_id': 'bk_1',
          'amount': '120.00',
          'currency': 'INR',
          'status': 'SUCCEEDED',
          'reason': 'Booking cancelled',
          'refund_type': 'GATEWAY',
        },
      ]),
    ]);

    final result = await _serviceWith(
      adapter,
    ).fetchBookingRefunds(bookingId: 'bk_1');

    expect(result['success'], isTrue);
    final refunds = result['data'] as List<FoodRefund>;
    expect(refunds.single.id, 'refund_1');
    expect(refunds.single.amount, '120.00');
  });

  test('reconcileRefund POSTs to the refund reconcile endpoint', () async {
    final adapter = _QueueAdapter([
      _ResponseSpec(<String, dynamic>{
        'id': 'refund_1',
        'booking_id': 'bk_1',
        'amount': '120.00',
        'currency': 'INR',
        'status': 'SUCCEEDED',
        'refund_type': 'GATEWAY',
        'refund_arn': 'arn-1',
      }),
    ]);

    final result = await _serviceWith(
      adapter,
    ).reconcileRefund(refundId: 'refund_1');

    expect(result['success'], isTrue);
    final refund = result['data'] as FoodRefund;
    expect(refund.id, 'refund_1');
    expect(refund.status, 'SUCCEEDED');
    expect(refund.refundArn, 'arn-1');
    expect(adapter.capturedMethods.single, 'POST');
    expect(
      adapter.capturedUris.single,
      endsWith('/api/v1/refunds/refund_1/reconcile'),
    );
  });

  test('reconcileRefund rejects a blank id without a network call', () async {
    final adapter = _QueueAdapter([_ResponseSpec(<dynamic>[])]);
    final result = await _serviceWith(adapter).reconcileRefund(refundId: ' ');
    expect(result['success'], isFalse);
    expect(adapter.callCount, 0);
  });
}
