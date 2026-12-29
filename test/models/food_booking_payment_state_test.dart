import 'package:employee_flutter/models/food_booking_model.dart';
import 'package:flutter_test/flutter_test.dart';

FoodBooking _booking({
  String? status,
  String? payerType,
  String? totalAmount,
}) => FoodBooking.fromJson(<String, dynamic>{
  'id': 'bk_1',
  if (status != null) 'status': status,
  if (payerType != null) 'payer_type': payerType,
  if (totalAmount != null) 'total_amount': totalAmount,
});

void main() {
  group('FoodBooking payment state', () {
    test('company-paid bookings never require an employee payment', () {
      final booking = _booking(
        status: 'PENDING_PAYMENT',
        payerType: 'COMPANY',
        totalAmount: '120.00',
      );

      expect(booking.isCompanyPaid, isTrue);
      expect(booking.requiresPayment, isFalse);
      expect(booking.noPaymentRequired, isTrue);
      expect(booking.paymentCompleted, isFalse);
    });

    test('employee prepaid pending bookings require payment', () {
      final booking = _booking(
        status: 'PENDING_PAYMENT',
        payerType: 'EMPLOYEE',
        totalAmount: '240.00',
      );

      expect(booking.isEmployeePaid, isTrue);
      expect(booking.requiresPayment, isTrue);
      expect(booking.noPaymentRequired, isFalse);
      expect(booking.paymentCompleted, isFalse);
    });

    test('confirmed employee booking with amount is paid', () {
      final booking = _booking(
        status: 'CONFIRMED',
        payerType: 'EMPLOYEE',
        totalAmount: '240.00',
      );

      expect(booking.requiresPayment, isFalse);
      expect(booking.paymentCompleted, isTrue);
      expect(booking.noPaymentRequired, isFalse);
    });

    test('zero-total bookings never require payment', () {
      final booking = _booking(
        status: 'CONFIRMED',
        payerType: 'EMPLOYEE',
        totalAmount: '0.00',
      );

      expect(booking.hasZeroTotal, isTrue);
      expect(booking.requiresPayment, isFalse);
      expect(booking.paymentCompleted, isFalse);
      expect(booking.noPaymentRequired, isTrue);
    });

    test('missing amount is unknown, not free', () {
      final booking = _booking(
        status: 'PENDING_PAYMENT',
        payerType: 'EMPLOYEE',
      );

      expect(booking.hasZeroTotal, isFalse);
      expect(booking.requiresPayment, isTrue);
    });

    test('cancelled bookings are never payable', () {
      final booking = _booking(
        status: 'CANCELLED',
        payerType: 'EMPLOYEE',
        totalAmount: '240.00',
      );

      expect(booking.isCancelled, isTrue);
      expect(booking.requiresPayment, isFalse);
    });

    test('status and payer matching is case-insensitive and trimmed', () {
      final booking = _booking(
        status: ' pending_payment ',
        payerType: ' employee ',
        totalAmount: '240.00',
      );

      expect(booking.isPendingPayment, isTrue);
      expect(booking.isEmployeePaid, isTrue);
      expect(booking.requiresPayment, isTrue);
    });
  });
}
