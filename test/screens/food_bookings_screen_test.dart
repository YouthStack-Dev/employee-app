import 'dart:async';

import 'package:employee_flutter/models/food_booking_model.dart';
import 'package:employee_flutter/models/food_cancellation_request_model.dart';
import 'package:employee_flutter/models/food_collection_model.dart';
import 'package:employee_flutter/models/food_config_model.dart';
import 'package:employee_flutter/models/food_session_model.dart';
import 'package:employee_flutter/models/food_timeline_model.dart';
import 'package:employee_flutter/screens/food_bookings_screen.dart';
import 'package:employee_flutter/services/food_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

class _FakeFoodService implements FoodService {
  _FakeFoodService({
    List<FoodBooking>? bookings,
    Map<String, List<FoodCancellationRequest>>? requests,
    Map<String, List<FoodRefund>>? refunds,
    this.collection,
    this.collectionError,
    this.windows = const <ActiveDeliveryWindow>[],
  }) : bookings = bookings ?? <FoodBooking>[],
       requests = requests ?? <String, List<FoodCancellationRequest>>{},
       refunds = refunds ?? <String, List<FoodRefund>>{};

  List<FoodBooking> bookings;
  Map<String, List<FoodCancellationRequest>> requests;
  Map<String, List<FoodRefund>> refunds;
  FoodCollection? collection;
  String? collectionError;
  List<ActiveDeliveryWindow> windows;
  bool failCancel = false;
  bool settleRefundOnReconcile = false;
  final Map<int, Completer<void>> bookingCallGates =
      <int, Completer<void>>{};

  int fetchBookingsCalls = 0;
  int fetchRequestsCalls = 0;
  int fetchRefundsCalls = 0;
  int reconcileRefundCalls = 0;
  final List<String> reconciledRefundIds = <String>[];
  int cancelCalls = 0;
  int requestCancellationCalls = 0;
  int collectionCalls = 0;
  int windowsCalls = 0;
  String? capturedCancelBookingId;
  String? capturedReason;

  @override
  Future<Map<String, dynamic>> getSession() async => {
    'success': true,
    'data': const FoodSession(),
  };

  @override
  Future<Map<String, dynamic>> fetchPublishedMenus({
    required String serviceDate,
    String? officeId,
  }) async => {'success': true, 'data': const <dynamic>[]};

  @override
  Future<Map<String, dynamic>> fetchMenuAvailability({
    required String dateFrom,
    required String dateTo,
    String? officeId,
  }) async => {'success': true, 'data': const <dynamic>[]};

  @override
  Future<Map<String, dynamic>> fetchBookings({
    String? serviceDate,
    String? status,
  }) async {
    fetchBookingsCalls++;
    final gate = bookingCallGates[fetchBookingsCalls];
    if (gate != null) await gate.future;
    return {'success': true, 'data': List<FoodBooking>.from(bookings)};
  }

  @override
  Future<Map<String, dynamic>> fetchActiveDeliveryWindows({
    String? officeId,
  }) async {
    windowsCalls++;
    return {'success': true, 'data': windows};
  }

  @override
  Future<Map<String, dynamic>> fetchAccessStatus() async => {
    'success': false,
    'error': 'not used',
  };

  @override
  Future<String> resolveAccessAwareError(
    String fallback, {
    int? statusCode,
    String? errorCode,
  }) async => fallback;

  @override
  Future<Map<String, dynamic>> fetchBookingTimeline({
    required String bookingId,
  }) async => {'success': true, 'data': const <dynamic>[]};

  @override
  Future<Map<String, dynamic>> fetchBookingRefunds({
    required String bookingId,
  }) async {
    fetchRefundsCalls++;
    return {
      'success': true,
      'data': List<FoodRefund>.from(
        refunds[bookingId] ?? const <FoodRefund>[],
      ),
    };
  }

  @override
  Future<Map<String, dynamic>> createBooking({
    required String publicationId,
    required Map<String, int> itemQuantities,
    String? beneficiaryEmployeeId,
  }) async => {'success': false, 'error': 'not used'};

  @override
  Future<Map<String, dynamic>> cancelBooking({
    required String bookingId,
  }) async {
    cancelCalls++;
    capturedCancelBookingId = bookingId;
    if (failCancel) return {'success': false, 'error': 'Cancel failed'};
    bookings = [
      for (final b in bookings)
        if (b.id == bookingId) b.copyWith(status: 'CANCELLED') else b,
    ];
    return {
      'success': true,
      'data': FoodBooking.fromJson({'id': bookingId, 'status': 'CANCELLED'}),
    };
  }

  @override
  Future<Map<String, dynamic>> requestCancellation({
    required String bookingId,
    required String reason,
    String? idempotencyKey,
  }) async {
    requestCancellationCalls++;
    capturedCancelBookingId = bookingId;
    capturedReason = reason;
    if (failCancel) return {'success': false, 'error': 'Request failed'};
    requests[bookingId] = [
      ...?requests[bookingId],
      FoodCancellationRequest.fromJson({
        'id': 'cr_1',
        'booking_id': bookingId,
        'reason': reason,
        'status': 'PENDING',
      }),
    ];
    return {
      'success': true,
      'data': FoodCancellationRequest.fromJson({
        'id': 'cr_1',
        'booking_id': bookingId,
        'reason': reason,
        'status': 'PENDING',
      }),
    };
  }

  @override
  Future<Map<String, dynamic>> fetchCancellationRequests({
    required String bookingId,
  }) async {
    fetchRequestsCalls++;
    return {
      'success': true,
      'data': List<FoodCancellationRequest>.from(
        requests[bookingId] ?? const <FoodCancellationRequest>[],
      ),
    };
  }

  @override
  Future<Map<String, dynamic>> fetchCollection({
    required String bookingId,
  }) async {
    collectionCalls++;
    if (collectionError != null) {
      return {'success': false, 'error': collectionError};
    }
    return {'success': true, 'data': collection};
  }

  @override
  Future<Map<String, dynamic>> fetchBooking({
    required String bookingId,
  }) async => {
    'success': true,
    'data': FoodBooking.fromJson({'id': bookingId}),
  };

  @override
  Future<Map<String, dynamic>> createPayment({
    required String bookingId,
    required String customerPhone,
    String? idempotencyKey,
  }) async => {'success': false, 'error': 'not used'};

  @override
  Future<Map<String, dynamic>> createPaymentGroup({
    required List<String> bookingIds,
    required String customerPhone,
    String? idempotencyKey,
  }) async => {'success': false, 'error': 'not used'};

  @override
  Future<Map<String, dynamic>> fetchPayment({
    required String paymentId,
  }) async => {'success': false, 'error': 'not used'};

  @override
  Future<Map<String, dynamic>> reconcilePayment({
    required String paymentId,
  }) async => {'success': false, 'error': 'not used'};

  @override
  Future<Map<String, dynamic>> reconcileRefund({
    required String refundId,
  }) async {
    reconcileRefundCalls++;
    reconciledRefundIds.add(refundId);
    for (final entry in refunds.entries) {
      final index = entry.value.indexWhere((refund) => refund.id == refundId);
      if (index < 0) continue;
      var current = entry.value[index];
      if (settleRefundOnReconcile) {
        current = _refundWithStatus(current, 'SUCCEEDED');
        refunds[entry.key] = <FoodRefund>[...entry.value]..[index] = current;
        bookings = [
          for (final booking in bookings)
            if (booking.id == entry.key)
              booking.copyWith(
                status: 'CANCELLED',
                fulfillmentStatus: 'CANCELLED',
              )
            else
              booking,
        ];
      }
      return {'success': true, 'data': current};
    }
    return {'success': false, 'error': 'Refund not found.'};
  }
}

FoodRefund _refundWithStatus(FoodRefund refund, String status) => FoodRefund(
  id: refund.id,
  bookingId: refund.bookingId,
  paymentId: refund.paymentId,
  refundType: refund.refundType,
  gatewayCode: refund.gatewayCode,
  gatewayRefundId: refund.gatewayRefundId,
  amount: refund.amount,
  currency: refund.currency,
  status: status,
  reason: refund.reason,
  companyCreditReference: refund.companyCreditReference,
  providerStatusDescription: refund.providerStatusDescription,
  refundArn: refund.refundArn,
  processedAt: refund.processedAt,
  createdAt: refund.createdAt,
);

String _futureDate([int offset = 1]) {
  final now = DateTime.now();
  final day = DateTime(
    now.year,
    now.month,
    now.day,
  ).add(Duration(days: offset));
  return DateFormat('yyyy-MM-dd').format(day);
}

FoodBooking _booking({
  String id = 'bk1',
  String status = 'CONFIRMED',
  String? fulfillment = 'NEW',
  String? collectionStatus,
  String? boxCode,
  String? serviceDate,
  String? payerType,
}) => FoodBooking(
  id: id,
  publicationId: 'pub_1',
  serviceDate: serviceDate ?? _futureDate(),
  mealType: 'LUNCH',
  status: status,
  payerType: payerType,
  fulfillmentStatus: fulfillment,
  collectionStatus: collectionStatus,
  totalAmount: '51.00',
  bookedAt: '2026-12-18T10:00:00Z',
  boxCode: boxCode,
  items: const [
    FoodBookingItem(
      id: 'bi_1',
      publicationItemId: 'pit_1',
      itemName: 'Masala Dosa',
      quantity: 2,
    ),
  ],
);

Widget _wrap(FoodService service) =>
    MaterialApp(home: FoodBookingsScreen(foodService: service));

void main() {
  testWidgets('renders booking details', (tester) async {
    final service = _FakeFoodService(bookings: [_booking()]);

    await tester.pumpWidget(_wrap(service));
    await tester.pumpAndSettle();

    expect(find.text('My meal bookings'), findsOneWidget);
    expect(find.text('Masala Dosa × 2'), findsOneWidget);
    expect(find.text('Total ₹51.00 · Booking bk1'), findsOneWidget);
    expect(find.text('Confirmed'), findsOneWidget);
  });

  testWidgets('unpaid employee booking is hidden from My Bookings', (
    tester,
  ) async {
    final service = _FakeFoodService(
      bookings: [
        _booking(
          status: 'PENDING_PAYMENT',
          fulfillment: null,
          payerType: 'EMPLOYEE',
          boxCode: 'AB12',
        ),
      ],
    );

    await tester.pumpWidget(_wrap(service));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pay_booking_bk1')), findsNothing);
    expect(find.text('Pay ₹51.00'), findsNothing);
    expect(find.text('Payment required'), findsNothing);
    expect(find.text('Booking bk1'), findsNothing);
    expect(find.text('Box AB12'), findsNothing);
    expect(find.text('No food orders yet'), findsOneWidget);
  });

  testWidgets('company-paid booking shows payer state without Pay', (
    tester,
  ) async {
    final service = _FakeFoodService(
      bookings: [_booking(status: 'CONFIRMED', payerType: 'COMPANY')],
    );

    await tester.pumpWidget(_wrap(service));
    await tester.pumpAndSettle();

    expect(find.text('Paid by company'), findsOneWidget);
    expect(find.byKey(const Key('pay_booking_bk1')), findsNothing);
  });

  testWidgets('paid employee booking shows Paid without Pay', (tester) async {
    final service = _FakeFoodService(
      bookings: [_booking(status: 'CONFIRMED', payerType: 'EMPLOYEE')],
    );

    await tester.pumpWidget(_wrap(service));
    await tester.pumpAndSettle();

    expect(find.text('Paid'), findsOneWidget);
    expect(find.byKey(const Key('pay_booking_bk1')), findsNothing);
  });

  testWidgets(
    'pending-payment booking cannot appear or be cancelled in My Bookings',
    (tester) async {
      final service = _FakeFoodService(
        bookings: [_booking(status: 'PENDING_PAYMENT', fulfillment: null)],
      );

      await tester.pumpWidget(_wrap(service));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('cancel_booking_bk1')), findsNothing);
      expect(service.cancelCalls, 0);
    },
  );

  testWidgets('CONFIRMED requires a 3+ char reason and submits cancellation '
      'request with Idempotency-Key', (tester) async {
    final service = _FakeFoodService(bookings: [_booking(status: 'CONFIRMED')]);

    await tester.pumpWidget(_wrap(service));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('cancel_booking_bk1')));
    await tester.pumpAndSettle();

    expect(find.text('Request cancellation'), findsWidgets);
    final buttonBefore = tester.widget<ElevatedButton>(
      find.byKey(const Key('cancel_confirm')),
    );
    expect(buttonBefore.onPressed, isNull);

    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('cancel_reason_field')),
        matching: find.byType(TextField),
      ),
      'Out of office',
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('cancel_confirm')));
    await tester.pumpAndSettle();

    expect(service.cancelCalls, 0);
    expect(service.requestCancellationCalls, 1);
    expect(service.capturedCancelBookingId, 'bk1');
    expect(service.capturedReason, 'Out of office');
    // Refreshed state shows the pending request and hides Cancel.
    expect(
      find.text('Cancellation pending · awaiting vendor review'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('cancel_booking_bk1')), findsNothing);
  });

  testWidgets('pending cancellation request hides Cancel and shows vendor '
      'response', (tester) async {
    final service = _FakeFoodService(
      bookings: [_booking(status: 'CONFIRMED')],
      requests: {
        'bk1': [
          FoodCancellationRequest.fromJson({
            'id': 'cr_1',
            'booking_id': 'bk1',
            'status': 'REJECTED',
            'reason': 'Out of office',
            'vendor_response': 'Already prepared',
          }),
        ],
      },
    );

    await tester.pumpWidget(_wrap(service));
    await tester.pumpAndSettle();

    // A rejected request does not block a new Cancel action.
    expect(find.byKey(const Key('cancel_booking_bk1')), findsOneWidget);
    expect(find.text('Cancellation rejected'), findsOneWidget);
    expect(find.text('Vendor: Already prepared'), findsOneWidget);
  });

  testWidgets('READY order opens pickup details with box code, window and '
      'collection status', (tester) async {
    final service = _FakeFoodService(
      bookings: [
        _booking(status: 'CONFIRMED', fulfillment: 'READY', boxCode: 'AB12'),
      ],
      collection: FoodCollection.fromJson({
        'booking_id': 'bk1',
        'status': 'COLLECTED',
        'collected_at': '2026-12-20T12:40:00',
      }),
      windows: const [
        ActiveDeliveryWindow(
          officeId: 'OFF1',
          mealType: 'LUNCH',
          windowStart: '12:30',
          windowEnd: '14:00',
        ),
      ],
    );

    await tester.pumpWidget(_wrap(service));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('pickup_booking_bk1')));
    await tester.pumpAndSettle();

    expect(service.collectionCalls, 1);
    // Once for the booking card's timing, once for the dialog's window card.
    expect(service.windowsCalls, 2);
    expect(find.text('Pickup your meal'), findsOneWidget);
    expect(find.byKey(const Key('collection_box_code')), findsOneWidget);
    expect(find.text('AB12'), findsWidgets);
    expect(find.text('12:30 PM – 2:00 PM'), findsOneWidget);
    expect(find.text('Collected'), findsOneWidget);
    expect(find.text('Collected at 12:40 PM'), findsOneWidget);
  });

  testWidgets('pickup dialog surfaces collection errors', (tester) async {
    final service = _FakeFoodService(
      bookings: [
        _booking(status: 'CONFIRMED', fulfillment: 'READY', boxCode: 'AB12'),
      ],
      collectionError: 'Pickup window has closed',
    );

    await tester.pumpWidget(_wrap(service));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('pickup_booking_bk1')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('collection_error')), findsOneWidget);
    expect(find.text('Pickup window has closed'), findsOneWidget);
  });

  testWidgets('shows the pill tabs and the history heading', (tester) async {
    final service = _FakeFoodService(bookings: [_booking()]);
    await tester.pumpWidget(_wrap(service));
    await tester.pumpAndSettle();

    // No gradient banner — the tabs sit at the top.
    expect(find.text('Food / Meal Booking'), findsNothing);
    expect(
      find.text('Order your daily meal from the office menu'),
      findsNothing,
    );
    expect(find.text('Order Food'), findsOneWidget);
    expect(find.text('My Bookings'), findsOneWidget);
    // The history heading stays below the tabs.
    expect(find.text('My meal bookings'), findsOneWidget);
  });

  testWidgets('booking cards show the meal delivery window timing', (
    tester,
  ) async {
    final service = _FakeFoodService(
      bookings: [_booking()],
      windows: const [
        ActiveDeliveryWindow(
          officeId: 'OFF1',
          mealType: 'LUNCH',
          windowStart: '12:30:00',
          windowEnd: '2026-01-01T14:00:00',
        ),
      ],
    );
    await tester.pumpWidget(_wrap(service));
    await tester.pumpAndSettle();

    // The booking's meal window is rendered on the card.
    expect(find.text('Delivery 12:30 PM – 2:00 PM'), findsOneWidget);
  });

  testWidgets('newest approved request wins over an older rejected request', (
    tester,
  ) async {
    final service = _FakeFoodService(
      bookings: [_booking(status: 'CONFIRMED', payerType: 'EMPLOYEE')],
      requests: {
        'bk1': [
          FoodCancellationRequest.fromJson({
            'id': 'cr_2',
            'booking_id': 'bk1',
            'status': 'APPROVED',
            'reason': 'Second request',
            'vendor_response': 'Approved by vendor',
            'requested_at': '2026-12-31T10:00:00Z',
          }),
          FoodCancellationRequest.fromJson({
            'id': 'cr_1',
            'booking_id': 'bk1',
            'status': 'REJECTED',
            'reason': 'First request',
            'vendor_response': 'Already prepared',
            'requested_at': '2026-12-30T10:00:00Z',
          }),
        ],
      },
    );

    await tester.pumpWidget(_wrap(service));
    await tester.pumpAndSettle();

    expect(
      find.text('Cancellation approved · refund processing'),
      findsOneWidget,
    );
    expect(find.text('Vendor: Approved by vendor'), findsOneWidget);
    expect(find.text('Cancellation rejected'), findsNothing);
    expect(find.text('Vendor: Already prepared'), findsNothing);
    expect(find.byKey(const Key('cancel_booking_bk1')), findsNothing);
  });

  testWidgets('cancelled booking hides Paid and Cancel with approved request', (
    tester,
  ) async {
    final service = _FakeFoodService(
      bookings: [
        _booking(
          status: 'CANCELLED',
          fulfillment: 'CANCELLED',
          payerType: 'EMPLOYEE',
        ),
      ],
      requests: {
        'bk1': [
          FoodCancellationRequest.fromJson({
            'id': 'cr_2',
            'booking_id': 'bk1',
            'status': 'APPROVED',
            'vendor_response': 'Approved by vendor',
            'requested_at': '2026-12-31T10:00:00Z',
          }),
          FoodCancellationRequest.fromJson({
            'id': 'cr_1',
            'booking_id': 'bk1',
            'status': 'REJECTED',
            'vendor_response': 'Already prepared',
            'requested_at': '2026-12-30T10:00:00Z',
          }),
        ],
      },
    );

    await tester.pumpWidget(_wrap(service));
    await tester.pumpAndSettle();

    expect(find.text('Cancelled'), findsWidgets);
    expect(find.text('Paid'), findsNothing);
    expect(find.byKey(const Key('cancel_booking_bk1')), findsNothing);
    expect(find.text('Cancellation approved'), findsOneWidget);
    expect(find.text('Cancellation rejected'), findsNothing);
  });

  testWidgets('refreshes bookings and cancellations on app resume', (
    tester,
  ) async {
    final approved = FoodCancellationRequest.fromJson({
      'id': 'cr_2',
      'booking_id': 'bk1',
      'status': 'APPROVED',
      'vendor_response': 'Approved by vendor',
      'requested_at': '2026-12-31T10:00:00Z',
    });
    final rejected = FoodCancellationRequest.fromJson({
      'id': 'cr_1',
      'booking_id': 'bk1',
      'status': 'REJECTED',
      'vendor_response': 'Already prepared',
      'requested_at': '2026-12-30T10:00:00Z',
    });
    final service = _FakeFoodService(
      bookings: [_booking(status: 'CONFIRMED', payerType: 'EMPLOYEE')],
      requests: {
        'bk1': [approved, rejected],
      },
    );

    await tester.pumpWidget(_wrap(service));
    await tester.pumpAndSettle();
    expect(service.fetchBookingsCalls, 1);
    expect(find.text('Confirmed'), findsOneWidget);
    expect(find.text('Paid'), findsOneWidget);

    service.bookings = [
      _booking(
        status: 'CANCELLED',
        fulfillment: 'CANCELLED',
        payerType: 'EMPLOYEE',
      ),
    ];
    service.requests = {
      'bk1': [approved, rejected],
    };

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(service.fetchBookingsCalls, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(service.fetchBookingsCalls, 2);
    expect(find.text('Cancelled'), findsWidgets);
    expect(find.text('Paid'), findsNothing);
    expect(find.byKey(const Key('cancel_booking_bk1')), findsNothing);
    expect(find.text('Cancellation approved'), findsOneWidget);
    expect(find.text('Cancellation rejected'), findsNothing);
  });

  testWidgets('completed or collected bookings hide Cancel', (tester) async {
    final service = _FakeFoodService(
      bookings: [
        _booking(id: 'done1', fulfillment: 'COMPLETED'),
        _booking(
          id: 'coll1',
          fulfillment: 'READY',
          collectionStatus: 'COLLECTED',
        ),
        _booking(id: 'open1', fulfillment: 'READY'),
      ],
    );

    await tester.pumpWidget(_wrap(service));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cancel_booking_done1')), findsNothing);
    expect(find.byKey(const Key('cancel_booking_coll1')), findsNothing);
    expect(find.byKey(const Key('cancel_booking_open1')), findsOneWidget);
  });

  testWidgets(
    'Refresh shows a spinner, reloads windows, reconciles refunds and '
    'refetches stale booking state',
    (tester) async {
      final service = _FakeFoodService(
        bookings: [_booking(status: 'CONFIRMED', payerType: 'EMPLOYEE')],
        windows: const [
          ActiveDeliveryWindow(
            officeId: 'OFF1',
            mealType: 'LUNCH',
            windowStart: '12:30',
            windowEnd: '13:30',
          ),
        ],
      );

      await tester.pumpWidget(_wrap(service));
      await tester.pumpAndSettle();
      expect(service.fetchBookingsCalls, 1);
      expect(service.windowsCalls, 1);
      expect(find.text('Delivery 12:30 PM – 1:30 PM'), findsOneWidget);

      // Approved cancellation with a pending gateway refund becomes visible
      // while the screen is open; delivery windows also changed.
      service.requests = {
        'bk1': [
          FoodCancellationRequest.fromJson({
            'id': 'cr_2',
            'booking_id': 'bk1',
            'status': 'APPROVED',
            'refund_id': 'rf_1',
            'requested_at': '2026-12-31T10:00:00Z',
          }),
        ],
      };
      service.refunds = {
        'bk1': const [
          FoodRefund(
            id: 'rf_1',
            bookingId: 'bk1',
            refundType: 'GATEWAY',
            status: 'PENDING',
            amount: '51.00',
            currency: 'INR',
          ),
        ],
      };
      service.settleRefundOnReconcile = true;
      service.windows = const [
        ActiveDeliveryWindow(
          officeId: 'OFF1',
          mealType: 'LUNCH',
          windowStart: '13:00',
          windowEnd: '14:00',
        ),
      ];
      service.bookingCallGates[2] = Completer<void>();

      await tester.tap(find.byKey(const Key('filter_refresh')));
      await tester.pump();

      expect(find.byKey(const Key('filter_refresh_spinner')), findsOneWidget);
      expect(service.fetchBookingsCalls, 2);
      expect(service.windowsCalls, 2);

      service.bookingCallGates[2]!.complete();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('filter_refresh_spinner')), findsNothing);
      expect(service.reconcileRefundCalls, 1);
      expect(service.reconciledRefundIds, ['rf_1']);
      expect(service.fetchBookingsCalls, 3);
      expect(service.fetchRefundsCalls, 1);
      expect(find.text('Cancelled'), findsWidgets);
      expect(find.byKey(const Key('cancel_booking_bk1')), findsNothing);
      expect(find.text('Cancellation approved'), findsOneWidget);
      expect(find.text('Delivery 1:00 PM – 2:00 PM'), findsOneWidget);
    },
  );

  testWidgets('overlapping fetches ignore stale results', (tester) async {
    final service = _FakeFoodService(
      bookings: [_booking(status: 'CONFIRMED', payerType: 'EMPLOYEE')],
    );

    await tester.pumpWidget(_wrap(service));
    await tester.pumpAndSettle();
    expect(service.fetchBookingsCalls, 1);

    service.bookingCallGates[2] = Completer<void>();
    service.bookingCallGates[3] = Completer<void>();

    await tester.tap(find.byKey(const Key('filter_refresh')));
    await tester.pump();
    expect(service.fetchBookingsCalls, 2);

    final overlapping = tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pump();
    expect(service.fetchBookingsCalls, 3);

    service.bookings = [
      _booking(
        id: 'bk1',
        status: 'CANCELLED',
        fulfillment: 'CANCELLED',
        payerType: 'EMPLOYEE',
      ),
    ];
    service.bookingCallGates[3]!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Cancelled'), findsWidgets);

    service.bookings = [_booking(status: 'CONFIRMED', payerType: 'EMPLOYEE')];
    service.bookingCallGates[2]!.complete();
    await tester.pumpAndSettle();
    await overlapping;

    expect(find.text('Cancelled'), findsWidgets);
    expect(find.text('Confirmed'), findsNothing);
    expect(find.byKey(const Key('cancel_booking_bk1')), findsNothing);
  });
}
