import 'package:employee_flutter/models/food_booking_model.dart';
import 'package:employee_flutter/models/food_cancellation_request_model.dart';
import 'package:employee_flutter/models/food_collection_model.dart';
import 'package:employee_flutter/models/food_config_model.dart';
import 'package:employee_flutter/models/food_payment_model.dart';
import 'package:employee_flutter/models/food_session_model.dart';
import 'package:employee_flutter/screens/food_group_payment_screen.dart';
import 'package:employee_flutter/screens/food_payment_screen.dart'
    show FoodCheckoutLauncher;
import 'package:employee_flutter/services/food_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _GroupFakeService implements FoodService {
  Map<String, dynamic> createPaymentGroupResult = {
    'success': false,
    'error': 'not used',
  };
  Map<String, dynamic> reconcilePaymentResult = {
    'success': false,
    'error': 'not used',
  };
  Map<String, dynamic> fetchPaymentResult = {
    'success': false,
    'error': 'not used',
  };
  Map<String, FoodBooking> refreshedBookings = <String, FoodBooking>{};

  int createPaymentGroupCalls = 0;
  int createPaymentCalls = 0;
  int reconcileCalls = 0;
  List<String>? capturedBookingIds;
  String? capturedPhone;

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
  }) async => {'success': true, 'data': const <FoodBooking>[]};

  @override
  Future<Map<String, dynamic>> fetchActiveDeliveryWindows({
    String? officeId,
  }) async => {'success': true, 'data': const <ActiveDeliveryWindow>[]};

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
  }) async => {'success': true, 'data': const <dynamic>[]};

  @override
  Future<Map<String, dynamic>> createBooking({
    required String publicationId,
    required Map<String, int> itemQuantities,
    String? beneficiaryEmployeeId,
  }) async => {'success': false, 'error': 'not used'};

  @override
  Future<Map<String, dynamic>> cancelBooking({
    required String bookingId,
  }) async => {
    'success': true,
    'data': FoodBooking.fromJson({'id': bookingId}),
  };

  @override
  Future<Map<String, dynamic>> requestCancellation({
    required String bookingId,
    required String reason,
    String? idempotencyKey,
  }) async => {'success': true, 'data': const FoodCancellationRequest()};

  @override
  Future<Map<String, dynamic>> fetchCancellationRequests({
    required String bookingId,
  }) async => {'success': true, 'data': const <FoodCancellationRequest>[]};

  @override
  Future<Map<String, dynamic>> fetchCollection({
    required String bookingId,
  }) async => {'success': true, 'data': const FoodCollection()};

  @override
  Future<Map<String, dynamic>> fetchBooking({
    required String bookingId,
  }) async => {
    'success': true,
    'data':
        refreshedBookings[bookingId] ?? FoodBooking.fromJson({'id': bookingId}),
  };

  @override
  Future<Map<String, dynamic>> createPayment({
    required String bookingId,
    required String customerPhone,
    String? idempotencyKey,
  }) async {
    createPaymentCalls++;
    return {'success': false, 'error': 'not used'};
  }

  @override
  Future<Map<String, dynamic>> createPaymentGroup({
    required List<String> bookingIds,
    required String customerPhone,
    String? idempotencyKey,
  }) async {
    createPaymentGroupCalls++;
    capturedBookingIds = List<String>.from(bookingIds);
    capturedPhone = customerPhone;
    return createPaymentGroupResult;
  }

  @override
  Future<Map<String, dynamic>> fetchPayment({
    required String paymentId,
  }) async => fetchPaymentResult;

  @override
  Future<Map<String, dynamic>> reconcilePayment({
    required String paymentId,
  }) async {
    reconcileCalls++;
    return reconcilePaymentResult;
  }

  @override
  Future<Map<String, dynamic>> reconcileRefund({
    required String refundId,
  }) async => {'success': false, 'error': 'not used'};
}

FoodBooking _booking(String id, {String total = '120.00'}) => FoodBooking(
  id: id,
  publicationId: 'pub_$id',
  vendorId: 'vendor_1',
  serviceDate: '2026-12-30',
  mealType: id.endsWith('2') ? 'LUNCH' : 'BREAKFAST',
  status: 'PENDING_PAYMENT',
  payerType: 'EMPLOYEE',
  totalAmount: total,
  items: [
    FoodBookingItem(
      id: 'item_$id',
      itemName: 'Meal $id',
      dietaryType: 'VEG',
      quantity: 1,
      lineTotal: total,
    ),
  ],
);

Widget _wrap(
  List<FoodBooking> bookings,
  FoodService service, {
  FoodCheckoutLauncher? checkoutLauncher,
}) => MaterialApp(
  home: FoodGroupPaymentScreen(
    bookings: bookings,
    foodService: service,
    checkoutLauncher: checkoutLauncher,
  ),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'phone': '9876543210'});
  });

  testWidgets(
    'shows one combined total and one Pay action for multiple meals',
    (tester) async {
      final service = _GroupFakeService();

      await tester.pumpWidget(
        _wrap([_booking('bk_1'), _booking('bk_2')], service),
      );
      await tester.pumpAndSettle();

      expect(find.text('2 meals · one payment'), findsOneWidget);
      expect(find.text('₹240.00'), findsWidgets);
      expect(find.byKey(const Key('group_payment_pay')), findsOneWidget);
      expect(find.text('Pay ₹240.00'), findsOneWidget);
      expect(service.createPaymentCalls, 0);
    },
  );

  testWidgets('successful combined payment confirms the order', (tester) async {
    final service = _GroupFakeService()
      ..createPaymentGroupResult = {
        'success': true,
        'data': const FoodPayment(
          id: 'pay_group',
          bookingId: 'bk_1',
          bookingIds: ['bk_1', 'bk_2'],
          status: 'SUCCEEDED',
          amount: '240.00',
          currency: 'INR',
        ),
      }
      ..refreshedBookings = {
        'bk_1': _booking('bk_1').copyWith(status: 'CONFIRMED'),
        'bk_2': _booking('bk_2').copyWith(status: 'CONFIRMED'),
      };

    await tester.pumpWidget(
      _wrap([_booking('bk_1'), _booking('bk_2')], service),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('group_payment_pay')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('group_payment_pay')));
    await tester.pumpAndSettle();

    expect(service.createPaymentGroupCalls, 1);
    expect(service.capturedBookingIds, ['bk_1', 'bk_2']);
    expect(service.capturedPhone, '9876543210');
    expect(find.text('Payment successful'), findsOneWidget);
    expect(find.text('Your order is confirmed.'), findsOneWidget);
    expect(service.createPaymentCalls, 0);
  });

  testWidgets('checkout callback alone does not confirm the order', (
    tester,
  ) async {
    final service = _GroupFakeService()
      ..createPaymentGroupResult = {
        'success': true,
        'data': const FoodPayment(
          id: 'pay_group',
          bookingId: 'bk_1',
          bookingIds: ['bk_1', 'bk_2'],
          status: 'PENDING',
          paymentSessionId: 'session_1',
          amount: '240.00',
          currency: 'INR',
        ),
      }
      ..reconcilePaymentResult = {
        'success': true,
        'data': const FoodPayment(
          id: 'pay_group',
          bookingId: 'bk_1',
          bookingIds: ['bk_1', 'bk_2'],
          status: 'PENDING',
          amount: '240.00',
          currency: 'INR',
        ),
      };

    await tester.pumpWidget(
      _wrap(
        [_booking('bk_1'), _booking('bk_2')],
        service,
        checkoutLauncher: (context, payment, returnUrl) async => true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('group_payment_pay')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('group_payment_pay')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));

    expect(service.reconcileCalls, 1);
    expect(find.text('Payment pending'), findsOneWidget);
    expect(find.text('Payment successful'), findsNothing);
  });

  testWidgets('company-paid bookings show no payment required', (tester) async {
    final service = _GroupFakeService();
    final company = _booking('bk_1').copyWith(payerType: 'COMPANY');

    await tester.pumpWidget(_wrap([company, _booking('bk_2')], service));
    await tester.pumpAndSettle();

    expect(find.text('No payment required'), findsOneWidget);
    expect(service.createPaymentGroupCalls, 0);
  });

  testWidgets('expired grouped payment shows order-expired message', (
    tester,
  ) async {
    final service = _GroupFakeService()
      ..createPaymentGroupResult = {
        'success': true,
        'data': const FoodPayment(
          id: 'pay_group',
          bookingId: 'bk_1',
          bookingIds: ['bk_1', 'bk_2'],
          status: 'EXPIRED',
          amount: '240.00',
          currency: 'INR',
        ),
      };

    await tester.pumpWidget(
      _wrap([_booking('bk_1'), _booking('bk_2')], service),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('group_payment_pay')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('group_payment_pay')));
    await tester.pumpAndSettle();

    expect(find.text('Order expired'), findsOneWidget);
    expect(
      find.text('This payment session expired. Please book again.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('group_payment_check_status')), findsNothing);
  });
}
