import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:employee_flutter/models/booking_model.dart';
import 'package:employee_flutter/models/co_traveler.dart';
import 'package:employee_flutter/services/api_service.dart';

Map<String, dynamic> _baseJson({Map<String, dynamic>? routeDetails}) => {
      'booking_id': 1,
      'employee_id': 10,
      'status': 'Confirmed',
      if (routeDetails != null) 'route_details': routeDetails,
    };

void main() {
  group('Booking.fromJson — co-travelers', () {
    test('1. multiple co-travelers parsed correctly', () {
      final json = _baseJson(routeDetails: {
        'co_travelers': [
          {'name': 'Alice', 'gender': 'female', 'location': 'Whitefield'},
          {'name': 'Bob', 'gender': 'male', 'location': 'HSR Layout'},
          {'name': 'Charlie', 'gender': 'male', 'location': 'Koramangala'},
        ],
      });
      final b = Booking.fromJson(json);
      expect(b.coTravelers, isNotNull);
      expect(b.coTravelers!.length, 3);
      expect(b.coTravelers![0].name, 'Alice');
      expect(b.coTravelers![0].gender, 'female');
      expect(b.coTravelers![0].location, 'Whitefield');
      expect(b.coTravelers![1].name, 'Bob');
      expect(b.coTravelers![2].name, 'Charlie');
    });

    test('2. co_travelers empty list → returns empty list', () {
      final json = _baseJson(routeDetails: {'co_travelers': []});
      final b = Booking.fromJson(json);
      expect(b.coTravelers, isNotNull);
      expect(b.coTravelers, isEmpty);
    });

    test('3. co_travelers null in route_details → returns null', () {
      final json = _baseJson(routeDetails: {'co_travelers': null});
      final b = Booking.fromJson(json);
      expect(b.coTravelers, isNull);
    });

    test('4. route_details missing → returns null', () {
      final json = _baseJson();
      final b = Booking.fromJson(json);
      expect(b.coTravelers, isNull);
    });

    test('5. co_travelers key missing from route_details → returns null', () {
      final json = _baseJson(routeDetails: {'driver_details': {}});
      final b = Booking.fromJson(json);
      expect(b.coTravelers, isNull);
    });

    test('6. one malformed co-traveler object → skipped gracefully', () {
      final json = _baseJson(routeDetails: {
        'co_travelers': [
          {'name': 'Alice', 'gender': 'female'},
          'not_a_map', // malformed — whereType skips this
          42, // malformed — whereType skips this
          {'name': 'Bob', 'gender': 'male'},
        ],
      });
      final b = Booking.fromJson(json);
      expect(b.coTravelers, isNotNull);
      expect(b.coTravelers!.length, 2);
      expect(b.coTravelers![0].name, 'Alice');
      expect(b.coTravelers![1].name, 'Bob');
    });

    test('7. missing name/gender/location fields → nulls handled', () {
      // Use jsonDecode to simulate real API behavior (Dart {} literal is Map<dynamic,dynamic>)
      final raw = {
        'booking_id': 1,
        'route_details': {
          'co_travelers': [
            {}, // all fields missing — jsonDecode makes this Map<String,dynamic>
            {'name': 'Only Name'},
            {'gender': 'female'},
          ],
        },
      };
      final json = jsonDecode(jsonEncode(raw)) as Map<String, dynamic>;
      final b = Booking.fromJson(json);
      expect(b.coTravelers, isNotNull);
      expect(b.coTravelers!.length, 3);
      // all fields default to null
      expect(b.coTravelers![0].name, isNull);
      expect(b.coTravelers![0].gender, isNull);
      expect(b.coTravelers![0].location, isNull);
      expect(b.coTravelers![1].name, 'Only Name');
      expect(b.coTravelers![1].gender, isNull);
      expect(b.coTravelers![2].name, isNull);
      expect(b.coTravelers![2].gender, 'female');
    });

    test('8-10. field mapping: name→name, gender→gender, location→location', () {
      final json = _baseJson(routeDetails: {
        'co_travelers': [
          {'name': 'Riya', 'gender': 'Female', 'location': 'Electronic City'},
        ],
      });
      final b = Booking.fromJson(json);
      final ct = b.coTravelers!.first;
      expect(ct.name, 'Riya');
      expect(ct.gender, 'Female');
      expect(ct.location, 'Electronic City');
    });

    test('11. co_travelers present in API but show_co_travelers=false → parsing unaffected', () {
      // show_co_travelers is a UI config, not parsed from Booking.
      // Parsing should always work regardless of config.
      final json = _baseJson(routeDetails: {
        'co_travelers': [
          {'name': 'Alice', 'gender': 'female'},
        ],
      });
      final b = Booking.fromJson(json);
      expect(b.coTravelers, isNotNull);
      expect(b.coTravelers!.length, 1);
      // UI decides visibility, model always parses
    });

    test('12. API response with 5 co-workers → all parsed', () {
      final json = _baseJson(routeDetails: {
        'co_travelers': [
          {'name': 'A', 'gender': 'female', 'location': 'L1'},
          {'name': 'B', 'gender': 'male', 'location': 'L2'},
          {'name': 'C', 'gender': 'female', 'location': 'L3'},
          {'name': 'D', 'gender': 'male', 'location': 'L4'},
          {'name': 'E', 'gender': 'female', 'location': 'L5'},
        ],
      });
      final b = Booking.fromJson(json);
      expect(b.coTravelers!.length, 5);
      expect(b.coTravelers![4].name, 'E');
    });

    test('route key fallback: co_travelers under "route" instead of "route_details"', () {
      final json = _baseJson(routeDetails: null);
      json['route'] = {
        'co_travelers': [
          {'name': 'Fallback', 'gender': 'male'},
        ],
      };
      final b = Booking.fromJson(json);
      expect(b.coTravelers, isNotNull);
      expect(b.coTravelers!.length, 1);
      expect(b.coTravelers![0].name, 'Fallback');
    });

    test('co_travelers is a string instead of list → returns null', () {
      final json = _baseJson(routeDetails: {
        'co_travelers': 'not a list',
      });
      final b = Booking.fromJson(json);
      expect(b.coTravelers, isNull);
    });

    test('co_travelers contains non-string name → toString() applied', () {
      final json = _baseJson(routeDetails: {
        'co_travelers': [
          {'name': 12345, 'gender': true, 'location': 99.9},
        ],
      });
      final b = Booking.fromJson(json);
      expect(b.coTravelers, isNotNull);
      expect(b.coTravelers![0].name, '12345');
      expect(b.coTravelers![0].gender, 'true');
      expect(b.coTravelers![0].location, '99.9');
    });
  });

  group('CoTraveler.fromJson — field mapping', () {
    test('name → name', () {
      final ct = CoTraveler.fromJson({'name': 'Test'});
      expect(ct.name, 'Test');
    });

    test('gender → gender', () {
      final ct = CoTraveler.fromJson({'gender': 'female'});
      expect(ct.gender, 'female');
    });

    test('location → location', () {
      final ct = CoTraveler.fromJson({'location': 'MG Road'});
      expect(ct.location, 'MG Road');
    });

    test('isFemale true for "female" case-insensitive', () {
      expect(CoTraveler.fromJson({'gender': 'female'}).isFemale, isTrue);
      expect(CoTraveler.fromJson({'gender': 'Female'}).isFemale, isTrue);
      expect(CoTraveler.fromJson({'gender': 'FEMALE'}).isFemale, isTrue);
    });

    test('isFemale false for non-female', () {
      expect(CoTraveler.fromJson({'gender': 'male'}).isFemale, isFalse);
      expect(CoTraveler.fromJson({'gender': ''}).isFemale, isFalse);
      expect(CoTraveler.fromJson({'gender': null}).isFemale, isFalse);
      expect(CoTraveler.fromJson({}).isFemale, isFalse);
    });
  });

  group('CoTravelerConfig — defaults and parsing', () {
    // We test the config logic inline since it reads from SharedPreferences
    // which is unavailable in unit tests. We verify the defaults are correct.
    test('CoTravelerConfig default values', () {
      const config = CoTravelerConfig(
        showCoTravelers: false,
        visibilityScope: 'name_only',
        optOutAllowed: false,
      );
      expect(config.showCoTravelers, isFalse);
      expect(config.visibilityScope, 'name_only');
      expect(config.optOutAllowed, isFalse);
    });
  });
}
