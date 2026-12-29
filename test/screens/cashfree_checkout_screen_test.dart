import 'package:employee_flutter/screens/cashfree_checkout_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('uses the current Cashfree hosted-checkout SDK URL', () {
    expect(cashfreeSdkUrl, 'https://sdk.cashfree.com/js/v3/cashfree.js');
    expect(cashfreeSdkUrl, isNot(contains('/cf.js')));
  });
}
