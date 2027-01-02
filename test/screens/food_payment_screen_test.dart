import 'package:employee_flutter/models/food_booking_model.dart';
import 'package:employee_flutter/models/food_cancellation_request_model.dart';
import 'package:employee_flutter/models/food_collection_model.dart';
import 'package:employee_flutter/models/food_config_model.dart';
import 'package:employee_flutter/models/food_payment_model.dart';
import 'package:employee_flutter/models/food_session_model.dart';
import 'package:employee_flutter/screens/food_payment_screen.dart';
import 'package:employee_flutter/services/food_service.dart';
import 'package:employee_flutter/widgets/fx_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PaymentFakeService implements FoodService {
  Map<String, dynamic> createPaymentResult = {
    'success': false,
    'error': 'not used',
  };
  Map<String, dynamic> createPaymentGroupResult = {
    'success': false,
    'error': 'not used',
  };
  Map<String, dynamic> fetchPaymentResult = {
    'success': false,
    'error': 'not used',
  };
  Map<String, dynamic> reconcilePaymentResult = {
    'success': false,
    'error': 'not used',
  };
  FoodBooking? refreshedBooking;

  int createPaymentCalls = 0;
  int createPaymentGroupCalls = 0;
  List<String>? capturedGroupBookingIds;
  int fetchPaymentCalls = 0;
  int reconcilePaymentCalls = 0;
  int fetchBookingCalls = 0;
  String? capturedBookingId;
  String? capturedPhone;
  String? capturedIdempotencyKey;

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
  Future<Map<String, dynamic>> fetchBooking({required String bookingId}) async {
    fetchBookingCalls++;
    return {
      'success': true,
      'data': refreshedBooking ?? FoodBooking.fromJson({'id': bookingId}),
    };
  }

  @override
  Future<Map<String, dynamic>> createPayment({
    required String bookingId,
    required String customerPhone,
    String? idempotencyKey,
  }) async {
    createPaymentCalls++;
    capturedBookingId = bookingId;
    capturedPhone = customerPhone;
    capturedIdempotencyKey = idempotencyKey;
    return createPaymentResult;
  }

  @override
  Future<Map<String, dynamic>> createPaymentGroup({
    required List<String> bookingIds,
    required String customerPhone,
    String? idempotencyKey,
  }) async {
    createPaymentGroupCalls++;
    capturedGroupBookingIds = List<String>.from(bookingIds);
    capturedPhone = customerPhone;
    capturedIdempotencyKey = idempotencyKey;
    return createPaymentGroupResult;
  }

  @override
  Future<Map<String, dynamic>> fetchPayment({required String paymentId}) async {
    fetchPaymentCalls++;
    return fetchPaymentResult;
  }

  @override
  Future<Map<String, dynamic>> reconcilePayment({
    required String paymentId,
  }) async {
    reconcilePaymentCalls++;
    return reconcilePaymentResult;
  }

  @override
  Future<Map<String, dynamic>> reconcileRefund({
    required String refundId,
  }) async => {'success': false, 'error': 'not used'};
}

FoodBooking _booking({
  String status = 'PENDING_PAYMENT',
  String? payerType = 'EMPLOYEE',
  String totalAmount = '240.00',
}) => FoodBooking(
  id: 'bk_1',
  publicationId: 'pub_1',
  serviceDate: '2026-12-30',
  mealType: 'LUNCH',
  status: status,
  payerType: payerType,
  totalAmount: totalAmount,
  items: const [
    FoodBookingItem(
      id: 'bi_1',
      itemName: 'Masala Dosa',
      dietaryType: 'VEG',
      quantity: 2,
      lineTotal: '240.00',
    ),
  ],
);

Widget _wrap(
  FoodBooking booking,
  FoodService service, {
  FoodCheckoutLauncher? checkoutLauncher,
}) => MaterialApp(
  home: FoodPaymentScreen(
    booking: booking,
    foodService: service,
    checkoutLauncher: checkoutLauncher,
  ),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'phone': '9876543210'});
  });

  testWidgets('company-paid booking shows no-payment state and never starts '
      'checkout', (tester) async {
    final service = _PaymentFakeService();
    final booking = _booking(payerType: 'COMPANY');

    await tester.pumpWidget(_wrap(booking, service));
    await tester.pumpAndSettle();

    expect(find.text('No payment required'), findsOneWidget);
    expect(
      find.text('Your company pays for this meal. No payment is required.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('payment_pay')), findsNothing);
    expect(service.createPaymentCalls, 0);
  });

  testWidgets('zero-total booking shows no-payment state', (tester) async {
    final service = _PaymentFakeService();
    final booking = _booking(status: 'CONFIRMED', totalAmount: '0.00');

    await tester.pumpWidget(_wrap(booking, service));
    await tester.pumpAndSettle();

    expect(find.text('No payment required'), findsWidgets);
    expect(find.text('This booking has no amount to pay.'), findsOneWidget);
    expect(service.createPaymentCalls, 0);
  });

  testWidgets('already-paid employee booking shows completed state', (
    tester,
  ) async {
    final service = _PaymentFakeService();
    final booking = _booking(status: 'CONFIRMED', payerType: 'EMPLOYEE');

    await tester.pumpWidget(_wrap(booking, service));
    await tester.pumpAndSettle();

    expect(find.text('Payment already completed'), findsOneWidget);
    expect(
      find.text('This booking is already paid and confirmed.'),
      findsOneWidget,
    );
    expect(service.createPaymentCalls, 0);
  });

  testWidgets(
    'employee prepaid booking shows prefilled phone and enabled Pay',
    (tester) async {
      final service = _PaymentFakeService();

      await tester.pumpWidget(_wrap(_booking(), service));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('payment_phone')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(
              find.descendant(
                of: find.byKey(const Key('payment_phone')),
                matching: find.byType(TextField),
              ),
            )
            .controller!
            .text,
        '9876543210',
      );
      final payButton = tester.widget<FxPrimaryButton>(
        find.byKey(const Key('payment_pay')),
      );
      expect(payButton.onPressed, isNotNull);
    },
  );

  testWidgets('invalid phone disables Pay', (tester) async {
    SharedPreferences.setMockInitialValues({'phone': '12345'});
    final service = _PaymentFakeService();

    await tester.pumpWidget(_wrap(_booking(), service));
    await tester.pumpAndSettle();

    final payButton = tester.widget<FxPrimaryButton>(
      find.byKey(const Key('payment_pay')),
    );
    expect(payButton.onPressed, isNull);
    expect(service.createPaymentCalls, 0);
  });

  testWidgets('succeeded payment skips checkout and shows success', (
    tester,
  ) async {
    final service = _PaymentFakeService()
      ..createPaymentResult = {
        'success': true,
        'data': const FoodPayment(
          id: 'pay_1',
          bookingId: 'bk_1',
          status: 'SUCCEEDED',
          amount: '240.00',
          currency: 'INR',
        ),
      }
      ..refreshedBooking = _booking(status: 'CONFIRMED');

    await tester.pumpWidget(_wrap(_booking(), service));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('payment_pay')));
    await tester.pumpAndSettle();

    expect(service.createPaymentCalls, 1);
    expect(service.capturedBookingId, 'bk_1');
    expect(service.capturedPhone, '9876543210');
    expect(service.capturedIdempotencyKey, isNotNull);
    expect(find.text('Payment successful'), findsOneWidget);
    expect(find.text('Your booking is confirmed.'), findsOneWidget);
    expect(find.byKey(const Key('payment_done')), findsOneWidget);
  });

  testWidgets('company-paid server error switches to no-payment state', (
    tester,
  ) async {
    final service = _PaymentFakeService()
      ..createPaymentResult = {
        'success': false,
        'error': 'This booking is paid by your company.',
        'code': 'FOOD_COMPANY_PAID_BOOKING',
      };

    await tester.pumpWidget(_wrap(_booking(), service));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('payment_pay')));
    await tester.pumpAndSettle();

    expect(find.text('No payment required'), findsOneWidget);
    expect(
      find.text('Your company pays for this meal. No payment is required.'),
      findsOneWidget,
    );
  });

  testWidgets('failed payment offers retry back to the confirm form', (
    tester,
  ) async {
    final service = _PaymentFakeService()
      ..createPaymentResult = {
        'success': true,
        'data': const FoodPayment(
          id: 'pay_1',
          bookingId: 'bk_1',
          status: 'FAILED',
          amount: '240.00',
          currency: 'INR',
        ),
      };

    await tester.pumpWidget(_wrap(_booking(), service));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('payment_pay')));
    await tester.pumpAndSettle();

    expect(find.text('Payment failed'), findsOneWidget);
    expect(find.byKey(const Key('payment_retry')), findsOneWidget);

    await tester.tap(find.byKey(const Key('payment_retry')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('payment_pay')), findsOneWidget);
  });

  testWidgets('checkout completion alone does not confirm the booking', (
    tester,
  ) async {
    final service = _PaymentFakeService()
      ..createPaymentResult = {
        'success': true,
        'data': const FoodPayment(
          id: 'pay_1',
          bookingId: 'bk_1',
          status: 'PENDING',
          paymentSessionId: 'session_1',
          amount: '240.00',
          currency: 'INR',
        ),
      }
      ..reconcilePaymentResult = {
        'success': true,
        'data': const FoodPayment(
          id: 'pay_1',
          bookingId: 'bk_1',
          status: 'PENDING',
          amount: '240.00',
          currency: 'INR',
        ),
      };

    await tester.pumpWidget(
      _wrap(
        _booking(),
        service,
        checkoutLauncher: (context, payment, returnUrl) async => true,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('payment_pay')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));

    expect(service.reconcilePaymentCalls, 1);
    expect(find.text('Payment pending'), findsOneWidget);
    expect(find.text('Payment successful'), findsNothing);
    expect(find.byKey(const Key('payment_done')), findsOneWidget);
  });

  testWidgets('server SUCCEEDED after checkout confirms the booking', (
    tester,
  ) async {
    final service = _PaymentFakeService()
      ..createPaymentResult = {
        'success': true,
        'data': const FoodPayment(
          id: 'pay_1',
          bookingId: 'bk_1',
          status: 'PENDING',
          paymentSessionId: 'session_1',
          amount: '240.00',
          currency: 'INR',
        ),
      }
      ..reconcilePaymentResult = {
        'success': true,
        'data': const FoodPayment(
          id: 'pay_1',
          bookingId: 'bk_1',
          status: 'SUCCEEDED',
          amount: '240.00',
          currency: 'INR',
        ),
      }
      ..refreshedBooking = _booking(status: 'CONFIRMED');

    await tester.pumpWidget(
      _wrap(
        _booking(),
        service,
        checkoutLauncher: (context, payment, returnUrl) async => true,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('payment_pay')));
    await tester.pumpAndSettle();

    expect(service.reconcilePaymentCalls, 1);
    expect(find.text('Payment successful'), findsOneWidget);
    expect(find.text('Your booking is confirmed.'), findsOneWidget);
  });

  testWidgets('expired payment shows order-expired message and stops polling', (
    tester,
  ) async {
    final service = _PaymentFakeService()
      ..createPaymentResult = {
        'success': true,
        'data': const FoodPayment(
          id: 'pay_1',
          bookingId: 'bk_1',
          status: 'EXPIRED',
          amount: '240.00',
          currency: 'INR',
        ),
      };

    await tester.pumpWidget(_wrap(_booking(), service));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('payment_pay')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('payment_pay')));
    await tester.pumpAndSettle();

    expect(find.text('Order expired'), findsOneWidget);
    expect(
      find.text('This payment session expired. Please book again.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('payment_check_status')), findsNothing);
  });

  testWidgets('network retry reuses the same idempotency key', (tester) async {
    final service = _PaymentFakeService()
      ..createPaymentResult = {'success': false, 'error': 'Network error'};

    await tester.pumpWidget(_wrap(_booking(), service));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('payment_pay')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('payment_pay')));
    await tester.pumpAndSettle();
    final firstKey = service.capturedIdempotencyKey;
    expect(firstKey, isNotNull);

    service.createPaymentResult = {
      'success': true,
      'data': const FoodPayment(
        id: 'pay_1',
        bookingId: 'bk_1',
        status: 'SUCCEEDED',
        amount: '240.00',
        currency: 'INR',
      ),
    };
    service.refreshedBooking = _booking(status: 'CONFIRMED');
    await tester.ensureVisible(find.byKey(const Key('payment_pay')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('payment_pay')));
    await tester.pumpAndSettle();

    expect(service.createPaymentCalls, 2);
    expect(service.capturedIdempotencyKey, firstKey);
  });
}
