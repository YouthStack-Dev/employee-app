import 'package:employee_flutter/constants/food_constants.dart';
import 'package:employee_flutter/models/food_session_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('FoodSession permissions', () {
    test('parses permissions and exposes booking gates', () {
      final session = FoodSession.fromJson(<String, dynamic>{
        'employee_id': 'EMP001',
        'permissions': [
          FoodPermissions.read,
          FoodPermissions.create,
          FoodPermissions.cancel,
        ],
      });

      expect(session.hasPermission(FoodPermissions.create), isTrue);
      expect(session.hasPermission(FoodPermissions.bookForOthers), isFalse);
      expect(session.canRead, isTrue);
      expect(session.canCreate, isTrue);
      expect(session.canCancel, isTrue);
    });

    test('defaults to no permissions when absent or malformed', () {
      final missing = FoodSession.fromJson(<String, dynamic>{});
      final malformed = FoodSession.fromJson(<String, dynamic>{
        'permissions': 'food_booking.create',
      });

      expect(missing.permissions, isEmpty);
      expect(missing.canCreate, isFalse);
      expect(malformed.permissions, isEmpty);
      expect(malformed.canCreate, isFalse);
    });
  });

  group('FoodConstants', () {
    test('maps meal labels case-insensitively with raw fallback', () {
      expect(FoodConstants.mealLabel('breakfast'), 'Breakfast');
      expect(FoodConstants.mealLabel('DINNER'), 'Dinner');
      expect(FoodConstants.mealLabel('BRUNCH'), 'BRUNCH');
      expect(FoodConstants.mealLabel(null), '');
    });

    test('maps known error codes and falls back to server message', () {
      expect(
        foodErrorMessage('FOOD_BOOKING_ALREADY_EXISTS', 'raw'),
        'You already have a booking for this meal and date.',
      );
      expect(foodErrorMessage('UNKNOWN_CODE', 'server detail'),
          'server detail');
      expect(foodErrorMessage('UNKNOWN_CODE'), isNull);
    });
  });
}
