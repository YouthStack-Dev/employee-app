import 'package:employee_flutter/models/user_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('User model parses an employee profile', () {
    final user = User.fromJson({
      'user': {
        'tenant_id': 'TENANT001',
        'roles': ['employee'],
        'employee': {
          'employee_id': 42,
          'name': 'Test Employee',
          'email': 'employee@example.com',
          'gender': 'female',
          'contact_number': '9876543210',
          'address': 'Test Address',
        },
        'tenant': {'name': 'Test Tenant'},
      },
    });

    expect(user.employeeId, 42);
    expect(user.tenantId, 'TENANT001');
    expect(user.name, 'Test Employee');
    expect(user.email, 'employee@example.com');
    expect(user.phone, '9876543210');
    expect(user.isFemale, isTrue);
  });
}
