import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import 'package:employee_flutter/models/food_booking_model.dart';
import 'package:employee_flutter/models/food_cancellation_request_model.dart';
import 'package:employee_flutter/models/food_collection_model.dart';
import 'package:employee_flutter/models/food_config_model.dart';
import 'package:employee_flutter/models/food_menu_model.dart';
import 'package:employee_flutter/screens/food_bookings_screen.dart';
import 'package:employee_flutter/screens/food_menu_detail_screen.dart';
import 'package:employee_flutter/screens/food_menu_screen.dart';
import 'package:employee_flutter/services/food_service.dart';
import 'package:employee_flutter/widgets/food_ui.dart';
import 'package:employee_flutter/widgets/fx_widgets.dart';
import 'package:employee_flutter/widgets/skeletons.dart';

/// In-memory [FoodService] double — no network, no SharedPreferences.
class _FakeFoodService implements FoodService {
  _FakeFoodService({this.menus = const [], this.bookings = const []});

  List<MenuPublication> menus;
  List<FoodBooking> bookings;
  bool failMenus = false;
  int menuCalls = 0;

  /// Bookings-side support for the My Bookings tests.
  int bookingCalls = 0;
  bool failBookings = false;
  String bookingsError = 'Bookings load failed';

  /// When set, fetchBookings holds until the test completes it — used to
  /// observe the initial loading skeleton deterministically.
  Completer<void>? bookingsGate;

  @override
  Future<Map<String, dynamic>> getSession() async => {
    'success': true,
    'data': <String, dynamic>{},
  };

  @override
  Future<Map<String, dynamic>> fetchPublishedMenus({
    required String serviceDate,
    String? officeId,
  }) async {
    menuCalls++;
    if (failMenus) return {'success': false, 'error': 'Menu load failed'};
    return {'success': true, 'data': menus};
  }

  @override
  Future<Map<String, dynamic>> fetchMenuAvailability({
    required String dateFrom,
    required String dateTo,
    String? officeId,
  }) async => {'success': true, 'data': <MenuAvailability>[]};

  @override
  Future<Map<String, dynamic>> fetchBookings({
    String? serviceDate,
    String? status,
  }) async {
    bookingCalls++;
    final gate = bookingsGate;
    if (gate != null) await gate.future;
    if (failBookings) return {'success': false, 'error': bookingsError};
    return {'success': true, 'data': bookings};
  }

  @override
  Future<Map<String, dynamic>> fetchActiveDeliveryWindows({
    String? officeId,
  }) async => {'success': true, 'data': <ActiveDeliveryWindow>[]};

  @override
  Future<Map<String, dynamic>> fetchAccessStatus() async => {
    'success': false,
    'error': 'not used',
  };

  @override
  Future<String> resolveAccessAwareError(
    String fallback, {
    String? errorCode,
    int? statusCode,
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
  }) async => {'success': false, 'error': 'Not supported in widget tests'};

  @override
  Future<Map<String, dynamic>> cancelBooking({
    required String bookingId,
  }) async => {'success': true, 'data': FoodBooking.fromJson(const {})};

  @override
  Future<Map<String, dynamic>> requestCancellation({
    required String bookingId,
    required String reason,
    String? idempotencyKey,
  }) async => {'success': true, 'data': const FoodCancellationRequest()};

  @override
  Future<Map<String, dynamic>> fetchCancellationRequests({
    required String bookingId,
  }) async => {'success': true, 'data': <FoodCancellationRequest>[]};

  @override
  Future<Map<String, dynamic>> fetchCollection({
    required String bookingId,
  }) async => {'success': true, 'data': const FoodCollection()};

  @override
  Future<Map<String, dynamic>> fetchBooking({
    required String bookingId,
  }) async => {
    'success': true,
    'data': FoodBooking.fromJson({'id': bookingId}),
  };

  @override
  Future<Map<String, dynamic>> createPayment({
    required String bookingId,
    required String customerPhone,
    String? idempotencyKey,
  }) async => {'success': false, 'error': 'not used'};

  @override
  Future<Map<String, dynamic>> createPaymentGroup({
    required List<String> bookingIds,
    required String customerPhone,
    String? idempotencyKey,
  }) async => {'success': false, 'error': 'not used'};

  @override
  Future<Map<String, dynamic>> fetchPayment({
    required String paymentId,
  }) async => {'success': false, 'error': 'not used'};

  @override
  Future<Map<String, dynamic>> reconcilePayment({
    required String paymentId,
  }) async => {'success': false, 'error': 'not used'};

  @override
  Future<Map<String, dynamic>> reconcileRefund({
    required String refundId,
  }) async => {'success': false, 'error': 'not used'};
}

/// Calendar date [offset] days from today, as a `yyyy-MM-dd` service date.
String _serviceDate(int offset) {
  final now = DateTime.now();
  final day = DateTime(
    now.year,
    now.month,
    now.day,
  ).add(Duration(days: offset));
  return DateFormat('yyyy-MM-dd').format(day);
}

MenuPublication _publication({
  String mealType = 'BREAKFAST',
  List<PublicationItem> items = const [],
}) => MenuPublication(
  id: 'pub_1',
  mealType: mealType,
  foodType: 'VEG',
  status: 'PUBLISHED',
  serviceDate: '2026-12-20',
  items: items,
);

const PublicationItem _dosa = PublicationItem(
  id: 'pit_1',
  itemName: 'Masala Dosa',
  price: '25.50',
  isAvailable: true,
);

const PublicationItem _jalebi = PublicationItem(
  id: 'pit_2',
  itemName: 'Jalebi',
  price: '40.00',
  isAvailable: false,
);

Widget _wrap(Widget child) => MaterialApp(home: child);

void main() {
  group('FoodMenuScreen', () {
    testWidgets('loads and renders published menus', (tester) async {
      final fake = _FakeFoodService(
        menus: [
          _publication(items: const [_dosa]),
        ],
      );

      await tester.pumpWidget(_wrap(FoodMenuScreen(foodService: fake)));
      await tester.pumpAndSettle();

      expect(fake.menuCalls, 1);
      expect(find.text('1 item'), findsOneWidget);
      expect(find.text('No menus published'), findsNothing);
      expect(find.text('Menu load failed'), findsNothing);
    });

    testWidgets('shows empty state when no menus are published', (
      tester,
    ) async {
      final fake = _FakeFoodService();

      await tester.pumpWidget(_wrap(FoodMenuScreen(foodService: fake)));
      await tester.pumpAndSettle();

      expect(find.text('No menus published'), findsOneWidget);
    });

    testWidgets('shows error with retry that refetches successfully', (
      tester,
    ) async {
      final fake = _FakeFoodService(
        menus: [
          _publication(items: const [_dosa]),
        ],
      )..failMenus = true;

      await tester.pumpWidget(_wrap(FoodMenuScreen(foodService: fake)));
      await tester.pumpAndSettle();

      expect(find.text('Menu load failed'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);

      fake.failMenus = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();

      expect(fake.menuCalls, 2);
      expect(find.text('1 item'), findsOneWidget);
      expect(find.text('Menu load failed'), findsNothing);
    });

    testWidgets('meal filter shows only the selected meal type', (
      tester,
    ) async {
      final fake = _FakeFoodService(
        menus: [
          _publication(mealType: 'BREAKFAST', items: const [_dosa]),
          _publication(mealType: 'LUNCH', items: const [_dosa, _jalebi]),
        ],
      );

      await tester.pumpWidget(_wrap(FoodMenuScreen(foodService: fake)));
      await tester.pumpAndSettle();

      // Breakfast is the default filter: only its card is shown.
      expect(find.text('1 item'), findsOneWidget);
      expect(find.text('2 items'), findsNothing);

      await tester.tap(find.text('Lunch'));
      await tester.pumpAndSettle();

      expect(find.text('2 items'), findsOneWidget);
      expect(find.text('1 item'), findsNothing);
    });
  });

  group('FoodMenuDetailScreen', () {
    testWidgets('quantity controls update the total', (tester) async {
      final publication = _publication(items: const [_dosa]);

      await tester.pumpWidget(
        _wrap(FoodMenuDetailScreen(publication: publication)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Masala Dosa'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('food_detail_total'))).data,
        '0.00',
      );

      await tester.tap(find.byIcon(Icons.add_rounded).first);
      await tester.pump();

      expect(
        tester.widget<Text>(find.byKey(const Key('food_detail_total'))).data,
        '25.50',
      );
      expect(find.text('1'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.remove_rounded).first);
      await tester.pump();

      expect(
        tester.widget<Text>(find.byKey(const Key('food_detail_total'))).data,
        '0.00',
      );
    });

    testWidgets('unavailable items cannot be selected', (tester) async {
      final publication = _publication(items: const [_dosa, _jalebi]);

      await tester.pumpWidget(
        _wrap(FoodMenuDetailScreen(publication: publication)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Jalebi'), findsOneWidget);
      expect(find.text('Unavailable'), findsOneWidget);

      // First add button belongs to the available item, second to Jalebi.
      await tester.ensureVisible(find.byIcon(Icons.add_rounded).last);
      await tester.tap(find.byIcon(Icons.add_rounded).last);
      await tester.pump();

      // Total unchanged; both steppers stay at 0 (the tap was ignored).
      expect(
        tester.widget<Text>(find.byKey(const Key('food_detail_total'))).data,
        '0.00',
      );
      expect(find.text('0'), findsNWidgets(2));
    });

    testWidgets('review selection shows a summary without ordering', (
      tester,
    ) async {
      final publication = _publication(items: const [_dosa]);

      await tester.pumpWidget(
        _wrap(FoodMenuDetailScreen(publication: publication)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.add_rounded).first);
      await tester.pump();

      await tester.tap(find.text('Review Selection'));
      await tester.pumpAndSettle();

      expect(find.text('Review selection'), findsOneWidget);
      expect(
        find.text(
          'Online ordering is not enabled yet — no order has been placed.',
        ),
        findsOneWidget,
      );
      expect(find.text('1 × Masala Dosa'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Online ordering is not enabled yet — no order has been placed.',
        ),
        findsNothing,
      );
    });

    // Stage 7.9 — veg (green) / non-veg (red) square indicators, matching
    // the booking builder. Unknown/missing dietary types render no mark.
    testWidgets('veg shows green and non-veg shows red indicator', (
      tester,
    ) async {
      // Tall surface so all three item cards are built (lazy list).
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      const vegItem = PublicationItem(
        id: 'pit_veg',
        itemName: 'Garden Salad',
        price: '10.00',
        isAvailable: true,
        dietaryType: 'VEG',
      );
      const nonVegItem = PublicationItem(
        id: 'pit_nonveg',
        itemName: 'Egg Curry',
        price: '10.00',
        isAvailable: true,
        dietaryType: 'NON_VEG',
      );
      const unknownItem = PublicationItem(
        id: 'pit_unknown',
        itemName: 'Mystery Dish',
        price: '10.00',
        isAvailable: true,
        dietaryType: 'UNKNOWN',
      );
      final publication = _publication(
        items: const [vegItem, nonVegItem, unknownItem],
      );

      await tester.pumpWidget(
        _wrap(FoodMenuDetailScreen(publication: publication)),
      );
      await tester.pumpAndSettle();

      Color borderColorOf(int index) {
        final container = tester.widget<Container>(
          find.byKey(Key('dietary_mark_$index')),
        );
        final decoration = container.decoration! as BoxDecoration;
        return (decoration.border! as Border).top.color;
      }

      Color dotColorOf(int index) => tester
          .widget<Icon>(
            find.descendant(
              of: find.byKey(Key('dietary_mark_$index')),
              matching: find.byIcon(Icons.circle),
            ),
          )
          .color!;

      expect(borderColorOf(0), const Color(0xFF16A34A));
      expect(dotColorOf(0), const Color(0xFF16A34A));
      expect(borderColorOf(1), const Color(0xFFDC2626));
      expect(dotColorOf(1), const Color(0xFFDC2626));
      // Unknown dietary type: no indicator (never shown as veg).
      expect(find.byKey(const Key('dietary_mark_2')), findsNothing);
      expect(find.text('Mystery Dish'), findsOneWidget);

      // Consistent size and alignment for both classifications.
      final vegMark = find.byKey(const Key('dietary_mark_0'));
      final nonVegMark = find.byKey(const Key('dietary_mark_1'));
      // Identical footprint for both: 14x14 mark (17 high incl. top margin).
      expect(tester.getSize(vegMark), tester.getSize(nonVegMark));
      expect(tester.getSize(vegMark), const Size(14, 17));
      expect(
        tester.getTopLeft(vegMark).dx,
        closeTo(tester.getTopLeft(nonVegMark).dx, 0.01),
      );
    });
  });

  group('FoodBookingsScreen', () {
    /// A booking that is always visible under the default Upcoming filter.
    FoodBooking futureBooking({
      String? id = '1b91b6f8deadbeef',
      String? serviceDate,
      bool missingDate = false,
      String? mealType = 'LUNCH',
      String? status = 'CONFIRMED',
      String? totalAmount = '51.00',
      String? boxCode,
      String? fulfillmentStatus,
      List<FoodBookingItem> items = const <FoodBookingItem>[],
    }) => FoodBooking(
      id: id,
      serviceDate: missingDate ? null : serviceDate ?? _serviceDate(3),
      mealType: mealType,
      status: status,
      totalAmount: totalAmount,
      boxCode: boxCode,
      fulfillmentStatus: fulfillmentStatus,
      items: items,
    );

    testWidgets('renders bookings with date, meal, total and status', (
      tester,
    ) async {
      final fake = _FakeFoodService(
        bookings: [futureBooking(id: '1b91b6f8deadbeef')],
      );

      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('my_bookings_title')), findsOneWidget);
      expect(find.text('My meal bookings'), findsOneWidget);
      expect(find.text(_serviceDate(3)), findsOneWidget);
      expect(find.text('Lunch'), findsOneWidget);
      expect(find.text('Total ₹51.00 · Booking 1b91b6f8'), findsOneWidget);
      expect(find.text('Confirmed'), findsOneWidget);
      expect(find.text('No food orders yet'), findsNothing);
    });

    testWidgets('shows empty state when the employee has no bookings', (
      tester,
    ) async {
      final fake = _FakeFoodService();

      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();

      expect(find.text('No food orders yet'), findsOneWidget);
    });

    testWidgets('Upcoming is the default selected filter', (tester) async {
      final fake = _FakeFoodService(bookings: [futureBooking()]);
      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('filter_upcoming')), findsOneWidget);
      expect(find.byKey(const Key('filter_past')), findsOneWidget);
      expect(find.byKey(const Key('filter_all')), findsOneWidget);
      expect(find.byKey(const Key('filter_refresh')), findsOneWidget);

      // Exactly one pill carries the solid #4C40DF active colour, and it
      // is the Upcoming pill.
      Finder solidActive() => find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).color == FoodColors.blue600,
      );
      expect(solidActive().evaluate(), hasLength(1));
      expect(
        find.descendant(
          of: find.byKey(const Key('filter_upcoming')),
          matching: solidActive(),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Upcoming filters bookings by calendar date', (tester) async {
      final fake = _FakeFoodService(
        bookings: [
          futureBooking(serviceDate: _serviceDate(-1)),
          futureBooking(serviceDate: _serviceDate(0)),
          futureBooking(serviceDate: _serviceDate(1)),
          futureBooking(serviceDate: _serviceDate(4)),
        ],
      );
      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();

      expect(find.text(_serviceDate(0)), findsOneWidget);
      expect(find.text(_serviceDate(1)), findsOneWidget);
      expect(find.text(_serviceDate(4)), findsOneWidget);
      expect(find.text(_serviceDate(-1)), findsNothing);
    });

    testWidgets('Past filters bookings by calendar date', (tester) async {
      final fake = _FakeFoodService(
        bookings: [
          futureBooking(serviceDate: _serviceDate(-1)),
          futureBooking(serviceDate: _serviceDate(-5)),
          futureBooking(serviceDate: _serviceDate(0)),
          futureBooking(serviceDate: _serviceDate(2)),
        ],
      );
      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('filter_past')));
      await tester.pumpAndSettle();

      expect(find.text(_serviceDate(-1)), findsOneWidget);
      expect(find.text(_serviceDate(-5)), findsOneWidget);
      expect(find.text(_serviceDate(0)), findsNothing);
      expect(find.text(_serviceDate(2)), findsNothing);
    });

    testWidgets('All displays every booking', (tester) async {
      final fake = _FakeFoodService(
        bookings: [
          futureBooking(serviceDate: _serviceDate(-1)),
          futureBooking(serviceDate: _serviceDate(0)),
          futureBooking(serviceDate: _serviceDate(3)),
        ],
      );
      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('filter_all')));
      await tester.pumpAndSettle();

      expect(find.text(_serviceDate(-1)), findsOneWidget);
      expect(find.text(_serviceDate(0)), findsOneWidget);
      expect(find.text(_serviceDate(3)), findsOneWidget);
      expect(find.byType(FxCard), findsNWidgets(3));
    });

    testWidgets('switching filters does not create extra API fetches', (
      tester,
    ) async {
      final fake = _FakeFoodService(
        bookings: [
          futureBooking(serviceDate: _serviceDate(-1)),
          futureBooking(serviceDate: _serviceDate(2)),
        ],
      );
      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();
      expect(fake.bookingCalls, 1);

      await tester.tap(find.byKey(const Key('filter_past')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('filter_all')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('filter_upcoming')));
      await tester.pumpAndSettle();

      expect(fake.bookingCalls, 1);
    });

    testWidgets('Refresh pill calls the existing fetch operation', (
      tester,
    ) async {
      final fake = _FakeFoodService(bookings: [futureBooking()]);
      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();
      expect(fake.bookingCalls, 1);

      await tester.tap(find.byKey(const Key('filter_refresh')));
      await tester.pumpAndSettle();

      expect(fake.bookingCalls, 2);
    });

    testWidgets('box code is shown when present and hidden when absent', (
      tester,
    ) async {
      final fake = _FakeFoodService(
        bookings: [
          futureBooking(id: 'box00001', boxCode: 'FNZB'),
          futureBooking(id: 'box00002'),
        ],
      );
      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();

      expect(find.text('Box FNZB'), findsOneWidget);
      expect(find.textContaining('Box '), findsOneWidget);
    });

    testWidgets('item names and quantities display correctly', (tester) async {
      final fake = _FakeFoodService(
        bookings: [
          futureBooking(
            id: 'item0001',
            items: const [
              FoodBookingItem(itemName: 'veg thalii', quantity: 3),
              FoodBookingItem(itemName: 'biriyani', quantity: 1),
            ],
          ),
        ],
      );
      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();

      expect(find.text('veg thalii × 3 · biriyani × 1'), findsOneWidget);
    });

    testWidgets('hides the item row when the booking has no items', (
      tester,
    ) async {
      final fake = _FakeFoodService(bookings: [futureBooking(id: 'noitem1')]);
      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();

      expect(find.textContaining('×'), findsNothing);
    });

    testWidgets('total is two decimal places and the id is shortened to 8', (
      tester,
    ) async {
      final fake = _FakeFoodService(
        bookings: [
          futureBooking(
            id: '1b91b6f8deadbeef',
            totalAmount: '360',
            serviceDate: _serviceDate(2),
          ),
        ],
      );
      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();

      expect(find.text('Total ₹360.00 · Booking 1b91b6f8'), findsOneWidget);
    });

    testWidgets('omits the total and booking id when the fields are missing', (
      tester,
    ) async {
      final fake = _FakeFoodService(
        bookings: [
          futureBooking(id: null, totalAmount: null, missingDate: true),
        ],
      );
      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();

      expect(find.textContaining('Total ₹'), findsNothing);
      expect(find.textContaining('Booking '), findsNothing);
      // The rest of the card still renders.
      expect(find.text('Lunch'), findsOneWidget);
    });

    testWidgets('confirmed and cancelled chip styling hides unpaid orders', (
      tester,
    ) async {
      final fake = _FakeFoodService(
        bookings: [
          futureBooking(id: 'st000001', status: 'CONFIRMED'),
          futureBooking(id: 'st000002', status: 'PENDING_PAYMENT'),
          futureBooking(id: 'st000003', status: 'CANCELLED'),
          futureBooking(id: 'st000004', status: 'SOME_OTHER'),
        ],
      );
      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();

      final confirmed = tester.widget<FxPill>(
        find.widgetWithText(FxPill, 'Confirmed'),
      );
      expect(confirmed.color, FoodColors.blue700);
      expect(confirmed.background, FoodColors.blue100);

      expect(find.text('Pending payment'), findsNothing);

      final cancelled = tester.widget<FxPill>(
        find.widgetWithText(FxPill, 'Cancelled'),
      );
      expect(cancelled.color, FoodColors.slate500);
      expect(cancelled.background, FoodColors.slate100);

      // Unknown status: neutral styling with a title-cased label.
      await tester.scrollUntilVisible(find.text('Some Other'), 200);
      final unknown = tester.widget<FxPill>(
        find.widgetWithText(FxPill, 'Some Other'),
      );
      expect(unknown.color, FoodColors.slate500);
      expect(unknown.background, FoodColors.slate100);
    });

    testWidgets('CANCELLED bookings show a badge and no Cancel action', (
      tester,
    ) async {
      final fake = _FakeFoodService(
        bookings: [
          futureBooking(id: 'cxl00001', status: 'CANCELLED'),
          futureBooking(id: 'cnf00001', status: 'CONFIRMED'),
        ],
      );
      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();

      // One status pill — the old duplicate "CANCELLED" badge is gone.
      expect(find.text('Cancelled'), findsOneWidget);
      expect(find.text('CANCELLED'), findsNothing);
      expect(find.byKey(const Key('cancel_booking_cxl00001')), findsNothing);
      expect(find.byKey(const Key('cancel_booking_cnf00001')), findsOneWidget);
      expect(find.widgetWithText(FxPrimaryButton, 'Cancel'), findsNothing);
      expect(find.text('Confirmed'), findsOneWidget);
    });

    testWidgets('displays the actual fulfillmentStatus when non-empty', (
      tester,
    ) async {
      final fake = _FakeFoodService(
        bookings: [
          futureBooking(id: 'ff000001', fulfillmentStatus: 'NEW'),
          futureBooking(id: 'ff000002'),
        ],
      );
      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();

      // Rendered from the model value, title-cased — not a hardcoded tag.
      expect(find.text('New'), findsOneWidget);
      expect(find.text('NEW'), findsNothing);
      // The booking without a fulfillment status shows no second chip.
      expect(find.widgetWithText(FxPill, 'New'), findsOneWidget);
    });

    testWidgets('empty filtered results show a filter-specific empty state', (
      tester,
    ) async {
      final fake = _FakeFoodService(
        bookings: [futureBooking(serviceDate: _serviceDate(2))],
      );
      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();
      expect(find.text(_serviceDate(2)), findsOneWidget);

      await tester.tap(find.byKey(const Key('filter_past')));
      await tester.pumpAndSettle();

      expect(find.text('No past bookings'), findsOneWidget);
      expect(find.text('No food orders yet'), findsNothing);
    });

    testWidgets('bookings with a missing or invalid date are never lost', (
      tester,
    ) async {
      final fake = _FakeFoodService(
        bookings: [
          futureBooking(id: 'dt000001', missingDate: true),
          futureBooking(id: 'dt000002', serviceDate: 'not-a-date'),
          futureBooking(id: 'dt000003', serviceDate: _serviceDate(2)),
        ],
      );
      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();

      // Unknown dates stay in every filter rather than disappearing.
      await tester.tap(find.byKey(const Key('filter_upcoming')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('booking_card_0')), findsOneWidget);
      expect(find.byKey(const Key('booking_card_1')), findsOneWidget);
      expect(find.byKey(const Key('booking_card_2')), findsOneWidget);

      await tester.tap(find.byKey(const Key('filter_past')));
      await tester.pumpAndSettle();
      // The two undated bookings remain; the dated one moves to Past.
      expect(find.byKey(const Key('booking_card_0')), findsOneWidget);
      expect(find.byKey(const Key('booking_card_1')), findsOneWidget);
      expect(find.byKey(const Key('booking_card_2')), findsNothing);
    });

    testWidgets('shows the loading skeleton until bookings arrive', (
      tester,
    ) async {
      final fake = _FakeFoodService(bookings: [futureBooking()]);
      fake.bookingsGate = Completer<void>();

      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      // The shimmer keeps animating, so a single pump is used while the
      // skeleton is on screen instead of pumpAndSettle.
      await tester.pump();

      expect(find.byType(SkeletonRideCard), findsWidgets);
      expect(find.byType(FxCard), findsNothing);

      fake.bookingsGate!.complete();
      await tester.pumpAndSettle();

      expect(find.byType(SkeletonRideCard), findsNothing);
      expect(find.byType(FxCard), findsOneWidget);
    });

    testWidgets('shows the error state and retries on demand', (tester) async {
      final fake = _FakeFoodService(bookings: [futureBooking()])
        ..failBookings = true;

      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();

      expect(find.text('Bookings load failed'), findsOneWidget);
      expect(find.widgetWithText(FxPrimaryButton, 'Try again'), findsOneWidget);
      expect(fake.bookingCalls, 1);

      fake.failBookings = false;
      await tester.tap(find.widgetWithText(FxPrimaryButton, 'Try again'));
      await tester.pumpAndSettle();

      expect(fake.bookingCalls, 2);
      expect(find.text('Bookings load failed'), findsNothing);
      expect(find.text(_serviceDate(3)), findsOneWidget);
    });

    testWidgets('pull-to-refresh still refetches bookings', (tester) async {
      final fake = _FakeFoodService(bookings: [futureBooking()]);
      await tester.pumpWidget(_wrap(FoodBookingsScreen(foodService: fake)));
      await tester.pumpAndSettle();
      expect(fake.bookingCalls, 1);

      await tester.fling(
        find.byType(CustomScrollView),
        const Offset(0, 300),
        1000,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(fake.bookingCalls, 2);
    });
  });
}
