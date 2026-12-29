import 'package:employee_flutter/models/food_booking_model.dart';
import 'package:employee_flutter/models/food_timeline_model.dart';
import 'package:employee_flutter/screens/food_booking_history_screen.dart';
import 'package:employee_flutter/services/food_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _HistoryFakeService implements FoodService {
  _HistoryFakeService({this.timeline = const [], this.refunds = const []});

  final List<FoodBookingTimelineEvent> timeline;
  final List<FoodRefund> refunds;

  @override
  Future<Map<String, dynamic>> fetchBookingTimeline({
    required String bookingId,
  }) async => {'success': true, 'data': timeline};

  @override
  Future<Map<String, dynamic>> fetchBookingRefunds({
    required String bookingId,
  }) async => {'success': true, 'data': refunds};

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

    await tester.tap(find.text('Refunds'));
    await tester.pumpAndSettle();

    expect(find.text('INR 120.00'), findsOneWidget);
    expect(find.text('Succeeded'), findsOneWidget);
    expect(find.text('Booking cancelled'), findsOneWidget);
  });
}
