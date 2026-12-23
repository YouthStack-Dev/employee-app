import 'package:employee_flutter/models/food_booking_model.dart';
import 'package:employee_flutter/models/food_booking_request.dart';
import 'package:employee_flutter/models/food_config_model.dart';
import 'package:employee_flutter/models/food_menu_model.dart';
import 'package:employee_flutter/models/food_session_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('FoodSession', () {
    test('fromJson({}) yields all-null fields and an empty raw map', () {
      final session = FoodSession.fromJson(<String, dynamic>{});
      expect(session.tenantId, isNull);
      expect(session.employeeId, isNull);
      expect(session.role, isNull);
      expect(session.officeId, isNull);
      expect(session.raw, isEmpty);
    });

    test('coerces ids to strings and retains unknown keys in raw', () {
      final session = FoodSession.fromJson(<String, dynamic>{
        'employee_id': 42,
        'tenant_id': 'TEN1',
        'extra_key': 'extra-value',
      });
      expect(session.employeeId, '42');
      expect(session.tenantId, 'TEN1');
      expect(session.raw['extra_key'], 'extra-value');
    });

    test('copyWith round-trips', () {
      const original = FoodSession(
        employeeId: 'E1',
        role: 'EMPLOYEE',
        raw: {'k': 'v'},
      );
      final copy = original.copyWith(role: 'VENDOR');
      expect(copy.employeeId, 'E1');
      expect(copy.role, 'VENDOR');
      expect(copy.raw['k'], 'v');
    });
  });

  group('MenuPublication / PublicationItem / MenuAvailability', () {
    test('fromJson({}) yields all-null fields and an empty item list', () {
      final publication = MenuPublication.fromJson(<String, dynamic>{});
      expect(publication.id, isNull);
      expect(publication.serviceDate, isNull);
      expect(publication.items, isEmpty);

      final item = PublicationItem.fromJson(<String, dynamic>{});
      expect(item.id, isNull);
      expect(item.price, isNull);
      expect(item.isAvailable, isNull);

      final availability = MenuAvailability.fromJson(<String, dynamic>{});
      expect(availability.publicationId, isNull);
      expect(availability.mealType, isNull);
    });

    test('keeps ids and prices as strings without int coercion', () {
      final publication = MenuPublication.fromJson(<String, dynamic>{
        'id': 'pub_9',
        'items': <dynamic>[
          <String, dynamic>{
            'id': 'pit_9',
            'menu_item_id': 'mi_9',
            'price': '12.50',
            'sort_order': '3',
          },
        ],
      });
      expect(publication.id, 'pub_9');
      final item = publication.items.single;
      expect(item.menuItemId, 'mi_9');
      expect(item.price, '12.50');
      expect(item.sortOrder, 3);
    });

    test('applies no defaults when optional fields are omitted', () {
      final publication = MenuPublication.fromJson(<String, dynamic>{
        'id': 'pub_1',
        'meal_type': 'LUNCH',
      });
      expect(publication.status, isNull);
      expect(publication.foodType, isNull);
      expect(publication.officeId, isNull);
    });

    test('ignores unknown keys without throwing', () {
      final publication = MenuPublication.fromJson(<String, dynamic>{
        'id': 'pub_1',
        'mystery': <String, dynamic>{'nested': true},
      });
      expect(publication.id, 'pub_1');
    });

    test('copyWith round-trips', () {
      final publication = MenuPublication.fromJson(<String, dynamic>{
        'id': 'pub_1',
        'status': 'PUBLISHED',
      });
      final copy = publication.copyWith(id: 'pub_2');
      expect(copy.id, 'pub_2');
      expect(copy.status, 'PUBLISHED');
    });
  });

  group('FoodBooking / FoodBookingItem', () {
    test('fromJson({}) yields all-null fields and an empty item list', () {
      final booking = FoodBooking.fromJson(<String, dynamic>{});
      expect(booking.id, isNull);
      expect(booking.status, isNull);
      expect(booking.totalAmount, isNull);
      expect(booking.items, isEmpty);

      final item = FoodBookingItem.fromJson(<String, dynamic>{});
      expect(item.id, isNull);
      expect(item.quantity, isNull);
      expect(item.lineTotal, isNull);
    });

    test('parses string money fields and integer quantities', () {
      final booking = FoodBooking.fromJson(<String, dynamic>{
        'id': 'bk_7',
        'status': 'PENDING_PAYMENT',
        'total_amount': '99.00',
        'box_code': 'XY99',
        'items': <dynamic>[
          <String, dynamic>{
            'id': 'bi_7',
            'unit_price': '49.50',
            'quantity': '2',
            'line_total': '99.00',
          },
        ],
      });
      expect(booking.id, 'bk_7');
      expect(booking.status, 'PENDING_PAYMENT');
      expect(booking.totalAmount, '99.00');
      expect(booking.boxCode, 'XY99');
      expect(booking.items.single.unitPrice, '49.50');
      expect(booking.items.single.quantity, 2);
    });

    test('applies no defaults when nullable server fields are omitted', () {
      final booking = FoodBooking.fromJson(<String, dynamic>{
        'id': 'bk_1',
        'status': 'CONFIRMED',
      });
      expect(booking.fulfillmentStatus, isNull);
      expect(booking.collectionStatus, isNull);
      expect(booking.payerType, isNull);
      expect(booking.deliveredAt, isNull);
    });

    test('copyWith round-trips', () {
      final booking = FoodBooking.fromJson(<String, dynamic>{
        'id': 'bk_1',
        'status': 'PENDING_PAYMENT',
      });
      final copy = booking.copyWith(status: 'CONFIRMED');
      expect(copy.id, 'bk_1');
      expect(copy.status, 'CONFIRMED');
    });
  });

  group('ActiveDeliveryWindow', () {
    test('fromJson({}) yields all-null fields', () {
      final window = ActiveDeliveryWindow.fromJson(<String, dynamic>{});
      expect(window.officeId, isNull);
      expect(window.mealType, isNull);
      expect(window.windowStart, isNull);
      expect(window.windowEnd, isNull);
    });

    test('never invents window times when the server omits them', () {
      final window = ActiveDeliveryWindow.fromJson(<String, dynamic>{
        'office_id': 'OFF1',
        'meal_type': 'DINNER',
        'window_start': '19:00',
      });
      expect(window.windowStart, '19:00');
      expect(window.windowEnd, isNull);
    });

    test('copyWith round-trips', () {
      const original = ActiveDeliveryWindow(
        officeId: 'OFF1',
        mealType: 'LUNCH',
      );
      final copy = original.copyWith(windowStart: '12:00');
      expect(copy.officeId, 'OFF1');
      expect(copy.mealType, 'LUNCH');
      expect(copy.windowStart, '12:00');
    });
  });

  group('FoodBookingRequest / FoodBookingItemRequest', () {
    test('toJson emits the exact BookingCreate field names', () {
      const request = FoodBookingRequest(
        publicationId: 'pub_1',
        items: [FoodBookingItemRequest(publicationItemId: 'pit_1', quantity: 2)],
      );

      expect(request.toJson(), <String, dynamic>{
        'publication_id': 'pub_1',
        'items': <Map<String, dynamic>>[
          {'publication_item_id': 'pit_1', 'quantity': 2},
        ],
      });
      expect(request.toJson().keys,
          isNot(contains(anyOf('price', 'total_amount', 'line_total'))));
    });

    test('serializes multiple items in order with integer quantities', () {
      const request = FoodBookingRequest(
        publicationId: 'pub_1',
        items: [
          FoodBookingItemRequest(publicationItemId: 'pit_1', quantity: 1),
          FoodBookingItemRequest(publicationItemId: 'pit_2', quantity: 100),
        ],
      );

      final json = request.toJson();
      final items = json['items'] as List<dynamic>;
      expect(items, hasLength(2));
      expect(items[0], {'publication_item_id': 'pit_1', 'quantity': 1});
      expect(items[1], {'publication_item_id': 'pit_2', 'quantity': 100});
      expect(items.map((i) => (i as Map)['quantity']), everyElement(isA<int>()));
    });

    test('includes beneficiary_employee_id only when provided', () {
      const withBeneficiary = FoodBookingRequest(
        publicationId: 'pub_1',
        items: [FoodBookingItemRequest(publicationItemId: 'pit_1', quantity: 1)],
        beneficiaryEmployeeId: 'EMP002',
      );
      const withoutBeneficiary = FoodBookingRequest(
        publicationId: 'pub_1',
        items: [FoodBookingItemRequest(publicationItemId: 'pit_1', quantity: 1)],
      );
      const blankBeneficiary = FoodBookingRequest(
        publicationId: 'pub_1',
        items: [FoodBookingItemRequest(publicationItemId: 'pit_1', quantity: 1)],
        beneficiaryEmployeeId: '   ',
      );

      expect(withBeneficiary.toJson()['beneficiary_employee_id'], 'EMP002');
      expect(withoutBeneficiary.toJson().keys,
          isNot(contains('beneficiary_employee_id')));
      expect(blankBeneficiary.toJson().keys,
          isNot(contains('beneficiary_employee_id')));
    });

    test('validate accepts a contract-shaped request', () {
      const request = FoodBookingRequest(
        publicationId: 'pub_1',
        items: [
          FoodBookingItemRequest(publicationItemId: 'pit_1', quantity: 1),
          FoodBookingItemRequest(publicationItemId: 'pit_2', quantity: 100),
        ],
        beneficiaryEmployeeId: 'EMP002',
      );

      expect(request.validate(), isNull);
    });

    test('validate rejects a missing publication id', () {
      const request = FoodBookingRequest(
        publicationId: '  ',
        items: [FoodBookingItemRequest(publicationItemId: 'pit_1', quantity: 1)],
      );

      expect(request.validate(), isNotNull);
    });

    test('validate rejects an empty item list and a blank item id', () {
      const noItems = FoodBookingRequest(publicationId: 'pub_1', items: []);
      const blankId = FoodBookingRequest(
        publicationId: 'pub_1',
        items: [FoodBookingItemRequest(publicationItemId: ' ', quantity: 1)],
      );

      expect(noItems.validate(), isNotNull);
      expect(blankId.validate(), isNotNull);
    });

    test('validate enforces the 1..100 quantity bound', () {
      const zeroQty = FoodBookingRequest(
        publicationId: 'pub_1',
        items: [FoodBookingItemRequest(publicationItemId: 'pit_1', quantity: 0)],
      );
      const overQty = FoodBookingRequest(
        publicationId: 'pub_1',
        items: [
          FoodBookingItemRequest(publicationItemId: 'pit_1', quantity: 101),
        ],
      );

      expect(zeroQty.validate(), contains('Quantity'));
      expect(overQty.validate(), contains('Quantity'));
    });

    test('validate enforces the 1..100 item-count bound', () {
      final tooMany = FoodBookingRequest(
        publicationId: 'pub_1',
        items: [
          for (var i = 0; i < 101; i++)
            FoodBookingItemRequest(publicationItemId: 'pit_$i', quantity: 1),
        ],
      );

      expect(tooMany.validate(), isNotNull);
    });
  });
}
