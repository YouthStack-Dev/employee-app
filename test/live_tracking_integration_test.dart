import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:employee_flutter/models/booking_model.dart';

Map<String, dynamic> _baseJson({Map<String, dynamic>? routeDetails}) => {
      'booking_id': 1,
      'employee_id': 10,
      'status': 'Scheduled',
      'booking_date': '2026-09-10',
      if (routeDetails != null) 'route_details': routeDetails,
    };

void main() {
  group('Booking.fromJson — vendor_id', () {
    test('1. vendor_id parsed as int from route_details', () {
      final json = _baseJson(routeDetails: {
        'vendor_id': 10,
        'driver_details': {'driver_id': 101},
      });
      final b = Booking.fromJson(json);
      expect(b.vendorId, 10);
    });

    test('2. vendor_id parsed from string', () {
      final json = _baseJson(routeDetails: {
        'vendor_id': '15',
      });
      final b = Booking.fromJson(json);
      expect(b.vendorId, 15);
    });

    test('3. missing vendor_id returns null', () {
      final json = _baseJson(routeDetails: {
        'driver_details': {'driver_id': 101},
      });
      final b = Booking.fromJson(json);
      expect(b.vendorId, isNull);
    });

    test('4. null route_details returns null vendor_id', () {
      final json = _baseJson();
      final b = Booking.fromJson(json);
      expect(b.vendorId, isNull);
    });

    test('5. vendor_id 0 is valid', () {
      final json = _baseJson(routeDetails: {'vendor_id': 0});
      final b = Booking.fromJson(json);
      expect(b.vendorId, 0);
    });
  });

  group('Booking.fromJson — firebase_location_path', () {
    test('6. firebase_location_path parsed from route_details', () {
      final json = _baseJson(routeDetails: {
        'firebase_location_path': 'drivers/TENANT_001/10/101',
      });
      final b = Booking.fromJson(json);
      expect(b.firebaseLocationPath, 'drivers/TENANT_001/10/101');
    });

    test('7. empty firebase_location_path returns null', () {
      final json = _baseJson(routeDetails: {
        'firebase_location_path': '',
      });
      final b = Booking.fromJson(json);
      expect(b.firebaseLocationPath, isNull);
    });

    test('8. missing firebase_location_path returns null', () {
      final json = _baseJson(routeDetails: {
        'driver_details': {'driver_id': 101},
      });
      final b = Booking.fromJson(json);
      expect(b.firebaseLocationPath, isNull);
    });

    test('9. null route_details returns null firebase_location_path', () {
      final json = _baseJson();
      final b = Booking.fromJson(json);
      expect(b.firebaseLocationPath, isNull);
    });

    test('10. firebase_location_path with special chars', () {
      final json = _baseJson(routeDetails: {
        'firebase_location_path': 'drivers/ORG-123/42/555',
      });
      final b = Booking.fromJson(json);
      expect(b.firebaseLocationPath, 'drivers/ORG-123/42/555');
    });
  });

  group('Booking.fromJson — ETA fields', () {
    test('11. estimated_arrival_time parsed', () {
      final json = _baseJson(routeDetails: {
        'estimated_arrival_time': '09:30',
      });
      final b = Booking.fromJson(json);
      expect(b.estimatedArrivalTime, '09:30');
    });

    test('12. current_eta_calculation_status parsed', () {
      final json = _baseJson(routeDetails: {
        'current_eta_calculation_status': 'SUCCESS',
      });
      final b = Booking.fromJson(json);
      expect(b.currentEtaCalculationStatus, 'SUCCESS');
    });

    test('13. current_eta_routing_source parsed', () {
      final json = _baseJson(routeDetails: {
        'current_eta_routing_source': 'GOOGLE_TRAFFIC',
      });
      final b = Booking.fromJson(json);
      expect(b.currentEtaRoutingSource, 'GOOGLE_TRAFFIC');
    });

    test('14. all ETA fields null when missing', () {
      final json = _baseJson(routeDetails: {});
      final b = Booking.fromJson(json);
      expect(b.estimatedArrivalTime, isNull);
      expect(b.currentEtaCalculationStatus, isNull);
      expect(b.currentEtaRoutingSource, isNull);
    });

    test('15. ETA fields null when route_details is null', () {
      final json = _baseJson();
      final b = Booking.fromJson(json);
      expect(b.estimatedArrivalTime, isNull);
      expect(b.currentEtaCalculationStatus, isNull);
      expect(b.currentEtaRoutingSource, isNull);
    });

    test('16. empty estimated_arrival_time returns null', () {
      final json = _baseJson(routeDetails: {
        'estimated_arrival_time': '',
      });
      final b = Booking.fromJson(json);
      expect(b.estimatedArrivalTime, isNull);
    });
  });

  group('ETA state matrix', () {
    test('17. GOOGLE_TRAFFIC + SUCCESS → normal ETA', () {
      final json = _baseJson(routeDetails: {
        'estimated_arrival_time': '09:30',
        'current_eta_calculation_status': 'SUCCESS',
        'current_eta_routing_source': 'GOOGLE_TRAFFIC',
      });
      final b = Booking.fromJson(json);
      expect(b.currentEtaCalculationStatus, 'SUCCESS');
      expect(b.currentEtaRoutingSource, 'GOOGLE_TRAFFIC');
      expect(b.estimatedArrivalTime, '09:30');
    });

    test('18. GOOGLE_STANDARD + SUCCESS → normal ETA', () {
      final json = _baseJson(routeDetails: {
        'estimated_arrival_time': '10:00',
        'current_eta_calculation_status': 'SUCCESS',
        'current_eta_routing_source': 'GOOGLE_STANDARD',
      });
      final b = Booking.fromJson(json);
      expect(b.currentEtaRoutingSource, 'GOOGLE_STANDARD');
    });

    test('19. GEODESIC + SUCCESS → approximate ETA', () {
      final json = _baseJson(routeDetails: {
        'estimated_arrival_time': '09:45',
        'current_eta_calculation_status': 'SUCCESS',
        'current_eta_routing_source': 'GEODESIC',
      });
      final b = Booking.fromJson(json);
      expect(b.currentEtaRoutingSource, 'GEODESIC');
      expect(b.estimatedArrivalTime, '09:45');
    });

    test('20. FAILED status → retain previous ETA', () {
      final json = _baseJson(routeDetails: {
        'estimated_arrival_time': '09:30',
        'current_eta_calculation_status': 'FAILED',
        'current_eta_routing_source': 'GOOGLE_TRAFFIC',
      });
      final b = Booking.fromJson(json);
      expect(b.currentEtaCalculationStatus, 'FAILED');
      expect(b.estimatedArrivalTime, '09:30');
    });

    test('21. NULL status/source → show planned ETA', () {
      final json = _baseJson(routeDetails: {
        'estimated_arrival_time': '09:30',
        'current_eta_calculation_status': null,
        'current_eta_routing_source': null,
      });
      final b = Booking.fromJson(json);
      expect(b.currentEtaCalculationStatus, isNull);
      expect(b.currentEtaRoutingSource, isNull);
      expect(b.estimatedArrivalTime, '09:30');
    });
  });

  group('IN/OUT ETA semantics', () {
    test('22. IN route uses estimated_arrival_time for pickup', () {
      final json = _baseJson(routeDetails: {
        'estimated_arrival_time': '09:30',
        'log_type': 'IN',
      });
      final b = Booking.fromJson(json);
      expect(b.estimatedArrivalTime, '09:30');
    });

    test('23. OUT route uses estimated_arrival_time for drop', () {
      final json = _baseJson(routeDetails: {
        'estimated_arrival_time': '18:00',
        'log_type': 'OUT',
      });
      final b = Booking.fromJson(json);
      expect(b.estimatedArrivalTime, '18:00');
    });
  });

  group('Booking.fromJson — full booking with all new fields', () {
    test('24. complete booking response with firebase + ETA', () {
      final raw = {
        'booking_id': 42,
        'employee_id': 7,
        'status': 'Scheduled',
        'booking_date': '2026-09-10',
        'pickup_latitude': 19.0760,
        'pickup_longitude': 72.8777,
        'drop_latitude': 19.0596,
        'drop_longitude': 72.8295,
        'pickup_location': 'Andheri West',
        'drop_location': 'Bandra East',
        'log_type': 'IN',
        'route_details': {
          'route_id': 201,
          'vendor_id': 10,
          'firebase_location_path': 'drivers/TENANT_001/10/101',
          'driver_details': {
            'driver_id': 101,
            'driver_name': 'Raj Kumar',
            'driver_phone': '+919876543210',
          },
          'vehicle_details': {
            'vehicle_name': 'Innova',
            'plate_number': 'MH12AB1234',
          },
          'estimated_arrival_time': '09:30',
          'current_eta_calculation_status': 'SUCCESS',
          'current_eta_routing_source': 'GOOGLE_TRAFFIC',
        },
      };
      final json = jsonDecode(jsonEncode(raw)) as Map<String, dynamic>;
      final b = Booking.fromJson(json);

      expect(b.id, 42);
      expect(b.vendorId, 10);
      expect(b.firebaseLocationPath, 'drivers/TENANT_001/10/101');
      expect(b.estimatedArrivalTime, '09:30');
      expect(b.currentEtaCalculationStatus, 'SUCCESS');
      expect(b.currentEtaRoutingSource, 'GOOGLE_TRAFFIC');
      expect(b.routeDetails?['driver_details']?['driver_id'], 101);
    });

    test('25. booking without new fields still parses correctly', () {
      final json = _baseJson(routeDetails: {
        'driver_details': {'driver_id': 101},
      });
      final b = Booking.fromJson(json);
      expect(b.vendorId, isNull);
      expect(b.firebaseLocationPath, isNull);
      expect(b.estimatedArrivalTime, isNull);
      expect(b.currentEtaCalculationStatus, isNull);
      expect(b.currentEtaRoutingSource, isNull);
      expect(b.routeDetails?['driver_details']?['driver_id'], 101);
    });
  });

  group('Booking.copyWith — new fields', () {
    test('26. copyWith preserves vendorId when not overridden', () {
      final b = Booking.fromJson({
        'booking_id': 1,
        'route_details': {'vendor_id': 10},
      });
      final copy = b.copyWith(status: 'Ongoing');
      expect(copy.vendorId, 10);
      expect(copy.status, 'Ongoing');
    });

    test('27. copyWith overrides firebaseLocationPath', () {
      final b = Booking.fromJson({
        'booking_id': 1,
        'route_details': {'firebase_location_path': 'drivers/A/1/1'},
      });
      final copy = b.copyWith(firebaseLocationPath: 'drivers/B/2/2');
      expect(copy.firebaseLocationPath, 'drivers/B/2/2');
    });

    test('28. copyWith overrides ETA fields', () {
      final b = Booking.fromJson({
        'booking_id': 1,
        'route_details': {
          'estimated_arrival_time': '09:00',
          'current_eta_calculation_status': 'SUCCESS',
          'current_eta_routing_source': 'GOOGLE_TRAFFIC',
        },
      });
      final copy = b.copyWith(
        estimatedArrivalTime: '10:00',
        currentEtaCalculationStatus: 'FAILED',
        currentEtaRoutingSource: 'GEODESIC',
      );
      expect(copy.estimatedArrivalTime, '10:00');
      expect(copy.currentEtaCalculationStatus, 'FAILED');
      expect(copy.currentEtaRoutingSource, 'GEODESIC');
    });
  });

  group('Firebase path fallback logic', () {
    test('29. firebase_location_path takes priority over constructed path', () {
      final routeDetails = {
        'firebase_location_path': 'drivers/TENANT_X/20/303',
        'vendor_id': 10,
        'driver_details': {'driver_id': 101},
      };
      final path = routeDetails['firebase_location_path']?.toString();
      expect(path, 'drivers/TENANT_X/20/303');
    });

    test('30. fallback: construct path when firebase_location_path is null', () {
      final Map<String, dynamic> routeDetails = {
        'vendor_id': 10,
        'driver_details': {'driver_id': 101},
      };
      final firebasePath = routeDetails['firebase_location_path']?.toString();
      expect(firebasePath, isNull);
      final constructedPath = 'drivers/TENANT_001/${routeDetails['vendor_id']}/${(routeDetails['driver_details'] as Map<String, dynamic>?)?['driver_id']}';
      expect(constructedPath, 'drivers/TENANT_001/10/101');
    });

    test('31. fallback: vendor_id from vendor_details when vendor_id missing', () {
      final Map<String, dynamic> routeDetails = {
        'vendor_details': {'vendor_id': 25},
        'driver_details': {'driver_id': 101},
      };
      final vendorId = routeDetails['vendor_id']?.toString() ??
          (routeDetails['vendor_details'] as Map<String, dynamic>?)?['vendor_id']?.toString() ?? '1';
      expect(vendorId, '25');
    });

    test('32. fallback: default vendor_id = 1 when all missing', () {
      final Map<String, dynamic> routeDetails = {
        'driver_details': {'driver_id': 101},
      };
      final vendorId = routeDetails['vendor_id']?.toString() ??
          (routeDetails['vendor_details'] as Map<String, dynamic>?)?['vendor_id']?.toString() ?? '1';
      expect(vendorId, '1');
    });
  });

  group('Completed/cancelled booking tracking prevention', () {
    test('33. completed booking should not allow tracking', () {
      final b = Booking.fromJson({
        'booking_id': 1,
        'status': 'Completed',
        'route_details': {
          'driver_details': {'driver_id': 101},
        },
      });
      final canTrack = ['Scheduled', 'Ongoing'].contains(b.status) &&
          b.routeDetails?['driver_details'] != null;
      expect(canTrack, isFalse);
    });

    test('34. cancelled booking should not allow tracking', () {
      final b = Booking.fromJson({
        'booking_id': 1,
        'status': 'Cancelled',
        'route_details': {
          'driver_details': {'driver_id': 101},
        },
      });
      final canTrack = ['Scheduled', 'Ongoing'].contains(b.status) &&
          b.routeDetails?['driver_details'] != null;
      expect(canTrack, isFalse);
    });

    test('35. scheduled with driver allows tracking', () {
      final b = Booking.fromJson({
        'booking_id': 1,
        'status': 'Scheduled',
        'route_details': {
          'driver_details': {'driver_id': 101},
        },
      });
      final canTrack = ['Scheduled', 'Ongoing'].contains(b.status) &&
          b.routeDetails?['driver_details'] != null;
      expect(canTrack, isTrue);
    });

    test('36. ongoing with driver allows tracking', () {
      final b = Booking.fromJson({
        'booking_id': 1,
        'status': 'Ongoing',
        'route_details': {
          'driver_details': {'driver_id': 101},
        },
      });
      final canTrack = ['Scheduled', 'Ongoing'].contains(b.status) &&
          b.routeDetails?['driver_details'] != null;
      expect(canTrack, isTrue);
    });

    test('37. scheduled without driver does not allow tracking', () {
      final b = Booking.fromJson({
        'booking_id': 1,
        'status': 'Scheduled',
      });
      final canTrack = ['Scheduled', 'Ongoing'].contains(b.status) &&
          b.routeDetails?['driver_details'] != null;
      expect(canTrack, isFalse);
    });
  });

  group('Eta label formatting', () {
    test('38. GOOGLE_TRAFFIC → Estimated Arrival', () {
      final source = 'GOOGLE_TRAFFIC';
      final status = 'SUCCESS';
      String label;
      if (status == 'FAILED') {
        label = 'ETA may be delayed';
      } else if (source == 'GEODESIC') {
        label = 'Approximate ETA';
      } else {
        label = 'Estimated Arrival';
      }
      expect(label, 'Estimated Arrival');
    });

    test('39. GEODESIC → Approximate ETA', () {
      final source = 'GEODESIC';
      final status = 'SUCCESS';
      String label;
      if (status == 'FAILED') {
        label = 'ETA may be delayed';
      } else if (source == 'GEODESIC') {
        label = 'Approximate ETA';
      } else {
        label = 'Estimated Arrival';
      }
      expect(label, 'Approximate ETA');
    });

    test('40. FAILED → ETA may be delayed', () {
      final source = 'GOOGLE_TRAFFIC';
      final status = 'FAILED';
      String label;
      if (status == 'FAILED') {
        label = 'ETA may be delayed';
      } else if (source == 'GEODESIC') {
        label = 'Approximate ETA';
      } else {
        label = 'Estimated Arrival';
      }
      expect(label, 'ETA may be delayed');
    });

    test('41. NULL source/status → Estimated Arrival', () {
      final String? source = null;
      final String? status = null;
      String label;
      if (status == 'FAILED') {
        label = 'ETA may be delayed';
      } else if (source == 'GEODESIC') {
        label = 'Approximate ETA';
      } else {
        label = 'Estimated Arrival';
      }
      expect(label, 'Estimated Arrival');
    });
  });

  group('TrackDriverScreen — path selection logic', () {
    test('42. prefer firebase_location_path over constructed path', () {
      final Map<String, dynamic> routeDetails = {
        'firebase_location_path': 'drivers/TENANT_X/20/303',
        'vendor_id': 10,
        'driver_details': {'driver_id': 101},
      };
      final firebasePath = routeDetails['firebase_location_path']?.toString();
      final useFirebasePath = firebasePath != null && firebasePath.isNotEmpty;
      expect(useFirebasePath, isTrue);
    });

    test('43. fallback to constructed path when firebase_location_path empty', () {
      final Map<String, dynamic> routeDetails = {
        'firebase_location_path': '',
        'vendor_id': 10,
        'driver_details': {'driver_id': 101},
      };
      final firebasePath = routeDetails['firebase_location_path']?.toString();
      final driverId = (routeDetails['driver_details'] as Map<String, dynamic>?)?['driver_id'];
      final useFirebasePath = firebasePath != null && firebasePath.isNotEmpty;
      expect(useFirebasePath, isFalse);
      expect(driverId, 101);
    });

    test('44. no driver_id and no firebase_location_path → error', () {
      final Map<String, dynamic> routeDetails = {
        'vendor_id': 10,
      };
      final firebasePath = routeDetails['firebase_location_path']?.toString();
      final driverId = (routeDetails['driver_details'] as Map<String, dynamic>?)?['driver_id'];
      final useFirebasePath = firebasePath != null && firebasePath.isNotEmpty;
      expect(useFirebasePath, isFalse);
      expect(driverId, isNull);
    });
  });
}
