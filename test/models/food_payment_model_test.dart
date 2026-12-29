import 'package:employee_flutter/models/food_payment_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('FoodPayment', () {
    test('parses checkout and status fields without defaults', () {
      final payment = FoodPayment.fromJson(<String, dynamic>{
        'id': 'pay_1',
        'booking_id': 'bk_1',
        'booking_ids': <dynamic>['bk_1', 'bk_2'],
        'gateway_code': 'CASHFREE',
        'gateway_order_id': 'mf_order_1',
        'payment_session_id': 'session_1',
        'checkout_mode': 'HOSTED_CHECKOUT',
        'checkout_environment': 'SANDBOX',
        'amount': '240.00',
        'currency': 'INR',
        'status': 'PENDING',
        'gateway_payment_id': 'cf_1',
        'paid_at': '2026-12-29T10:00:00Z',
        'created_at': '2026-12-29T09:59:00Z',
      });

      expect(payment.id, 'pay_1');
      expect(payment.bookingId, 'bk_1');
      expect(payment.bookingIds, ['bk_1', 'bk_2']);
      expect(payment.coversMultipleBookings, isTrue);
      expect(payment.coveredBookingIds, ['bk_1', 'bk_2']);
      expect(payment.gatewayCode, 'CASHFREE');
      expect(payment.gatewayOrderId, 'mf_order_1');
      expect(payment.paymentSessionId, 'session_1');
      expect(payment.amount, '240.00');
      expect(payment.currency, 'INR');
      expect(payment.status, 'PENDING');
      expect(payment.gatewayPaymentId, 'cf_1');
      expect(payment.isPending, isTrue);
      expect(payment.hasUsableCheckout, isTrue);
    });

    test('missing fields stay null and status is pending', () {
      final payment = FoodPayment.fromJson(const <String, dynamic>{});

      expect(payment.id, isNull);
      expect(payment.amount, isNull);
      expect(payment.status, isNull);
      expect(payment.hasUsableCheckout, isFalse);
      expect(payment.isPending, isTrue);
      expect(payment.isSucceeded, isFalse);
      expect(payment.isFailed, isFalse);
    });

    test('status helpers normalize case and whitespace', () {
      expect(const FoodPayment(status: ' succeeded ').isSucceeded, isTrue);
      expect(const FoodPayment(status: 'failed').isFailed, isTrue);
      expect(const FoodPayment(status: 'FAILED').isPending, isFalse);
      expect(const FoodPayment(status: 'expired').isExpired, isTrue);
      expect(const FoodPayment(status: 'EXPIRED').isPending, isFalse);
    });

    test('copyWith replaces only supplied fields', () {
      const payment = FoodPayment(id: 'pay_1', status: 'PENDING');
      final copy = payment.copyWith(status: 'SUCCEEDED');

      expect(copy.id, 'pay_1');
      expect(copy.status, 'SUCCEEDED');
    });
  });
}
