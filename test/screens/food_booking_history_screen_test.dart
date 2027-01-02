import 'package:employee_flutter/models/food_booking_model.dart';
import 'package:employee_flutter/models/food_timeline_model.dart';
import 'package:employee_flutter/screens/food_booking_history_screen.dart';
import 'package:employee_flutter/services/food_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _HistoryFakeService implements FoodService {
  _HistoryFakeService({
    List<FoodBookingTimelineEvent> timeline = const [],
    List<FoodRefund> refunds = const [],
  }) : timeline = List<FoodBookingTimelineEvent>.of(timeline),
       refunds = List<FoodRefund>.of(refunds);

  List<FoodBookingTimelineEvent> timeline;
  List<FoodRefund> refunds;
  bool settleOnReconcile = false;
  final List<String> reconciledRefunds = <String>[];
  int timelineCalls = 0;
  int refundsCalls = 0;

  @override
  Future<Map<String, dynamic>> fetchBookingTimeline({
    required String bookingId,
  }) async {
    timelineCalls++;
    return {
      'success': true,
      'data': List<FoodBookingTimelineEvent>.of(timeline),
    };
  }

  @override
  Future<Map<String, dynamic>> fetchBookingRefunds({
    required String bookingId,
  }) async {
    refundsCalls++;
    return {'success': true, 'data': List<FoodRefund>.of(refunds)};
  }

  @override
  Future<Map<String, dynamic>> reconcileRefund({
    required String refundId,
  }) async {
    reconciledRefunds.add(refundId);
    final index = refunds.indexWhere((refund) => refund.id == refundId);
    if (index < 0) return {'success': false, 'error': 'Refund not found.'};
    final current = refunds[index];
    if (!settleOnReconcile) return {'success': true, 'data': current};
    final updated = FoodRefund(
      id: current.id,
      bookingId: current.bookingId,
      paymentId: current.paymentId,
      refundType: current.refundType,
      gatewayCode: current.gatewayCode,
      gatewayRefundId: current.gatewayRefundId,
      amount: current.amount,
      currency: current.currency,
      status: 'SUCCEEDED',
      reason: current.reason,
      companyCreditReference: current.companyCreditReference,
      providerStatusDescription: current.providerStatusDescription,
      refundArn: current.refundArn,
      processedAt: current.processedAt,
      createdAt: current.createdAt,
    );
    refunds = <FoodRefund>[...refunds]..[index] = updated;
    timeline = <FoodBookingTimelineEvent>[
      ...timeline,
      const FoodBookingTimelineEvent(
        id: 'event_refund',
        eventType: 'REFUND_SUCCEEDED',
        toStatus: 'SUCCEEDED',
        occurredAt: '2026-12-30T10:05:00Z',
      ),
    ];
    return {'success': true, 'data': updated};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('shows booking timeline and refund history', (tester) async {
    final booking = const FoodBooking(
      id: 'bk_1',
      serviceDate: '2026-12-30',
      mealType: 'LUNCH',
    );
    final service = _HistoryFakeService(
      timeline: const [
        FoodBookingTimelineEvent(
          id: 'event_1',
          eventType: 'BOOKING_CREATED',
          toStatus: 'CREATED',
          occurredAt: '2026-12-29T10:00:00Z',
        ),
        FoodBookingTimelineEvent(
          id: 'event_2',
          eventType: 'PAYMENT_SUCCEEDED',
          toStatus: 'SUCCEEDED',
          occurredAt: '2026-12-29T10:01:00Z',
        ),
      ],
      refunds: const [
        FoodRefund(
          id: 'refund_1',
          bookingId: 'bk_1',
          amount: '120.00',
          currency: 'INR',
          status: 'SUCCEEDED',
          reason: 'Booking cancelled',
          refundType: 'GATEWAY',
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: FoodBookingHistoryScreen(booking: booking, foodService: service),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Booking Created'), findsOneWidget);
    expect(find.text('Payment Succeeded'), findsOneWidget);
    expect(service.reconciledRefunds, isEmpty);

    await tester.tap(find.text('Refunds'));
    await tester.pumpAndSettle();

    expect(find.text('INR 120.00'), findsOneWidget);
    expect(find.text('Refunded'), findsOneWidget);
    expect(find.text('Booking cancelled'), findsOneWidget);
  });

  testWidgets('reconciles pending gateway refunds and refetches history', (
    tester,
  ) async {
    final booking = const FoodBooking(
      id: 'bk_1',
      serviceDate: '2026-12-30',
      mealType: 'LUNCH',
      status: 'CONFIRMED',
    );
    final service = _HistoryFakeService(
      timeline: const [
        FoodBookingTimelineEvent(
          id: 'event_1',
          eventType: 'BOOKING_CREATED',
          toStatus: 'CONFIRMED',
          occurredAt: '2026-12-29T10:00:00Z',
        ),
      ],
      refunds: const [
        FoodRefund(
          id: 'refund_1',
          bookingId: 'bk_1',
          amount: '120.00',
          currency: 'INR',
          status: 'PENDING',
          reason: 'Booking cancelled',
          refundType: 'GATEWAY',
        ),
      ],
    )..settleOnReconcile = true;

    await tester.pumpWidget(
      MaterialApp(
        home: FoodBookingHistoryScreen(booking: booking, foodService: service),
      ),
    );
    await tester.pumpAndSettle();

    expect(service.reconciledRefunds, ['refund_1']);
    expect(service.timelineCalls, 2);
    expect(service.refundsCalls, 2);
    expect(find.text('Refund Succeeded'), findsOneWidget);

    await tester.tap(find.text('Refunds'));
    await tester.pumpAndSettle();

    expect(find.text('Refunded'), findsOneWidget);
    expect(find.text('Pending'), findsNothing);
  });

  testWidgets('maps refund statuses and only reconciles pending gateways', (
    tester,
  ) async {
    final booking = const FoodBooking(id: 'bk_1');
    final service = _HistoryFakeService(
      refunds: const [
        FoodRefund(
          id: 'refund_recorded',
          bookingId: 'bk_1',
          amount: '50.00',
          currency: 'INR',
          status: 'RECORDED',
          refundType: 'COMPANY_CREDIT',
        ),
        FoodRefund(
          id: 'refund_pending',
          bookingId: 'bk_1',
          amount: '120.00',
          currency: 'INR',
          status: 'PENDING',
          refundType: 'GATEWAY',
        ),
        FoodRefund(
          id: 'refund_failed',
          bookingId: 'bk_1',
          amount: '80.00',
          currency: 'INR',
          status: 'FAILED',
          refundType: 'GATEWAY',
        ),
        FoodRefund(
          id: 'refund_succeeded',
          bookingId: 'bk_1',
          amount: '90.00',
          currency: 'INR',
          status: 'SUCCEEDED',
          refundType: 'GATEWAY',
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: FoodBookingHistoryScreen(booking: booking, foodService: service),
      ),
    );
    await tester.pumpAndSettle();

    expect(service.reconciledRefunds, ['refund_pending']);
    expect(service.timelineCalls, 1);
    expect(service.refundsCalls, 1);

    await tester.tap(find.text('Refunds'));
    await tester.pumpAndSettle();

    expect(find.text('Credited'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('Failed'), findsOneWidget);
    expect(find.text('Refunded'), findsOneWidget);
  });
}
