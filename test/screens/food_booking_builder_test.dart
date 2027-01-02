import 'dart:async';

import 'package:employee_flutter/constants/error_messages.dart';
import 'package:employee_flutter/models/food_booking_model.dart';
import 'package:employee_flutter/models/food_cancellation_request_model.dart';
import 'package:employee_flutter/models/food_collection_model.dart';
import 'package:employee_flutter/models/food_config_model.dart';
import 'package:employee_flutter/models/food_menu_model.dart';
import 'package:employee_flutter/models/food_session_model.dart';
import 'package:employee_flutter/screens/food_booking_builder_screen.dart';
import 'package:employee_flutter/screens/food_group_payment_screen.dart';
import 'package:employee_flutter/screens/food_menu_screen.dart';
import 'package:employee_flutter/screens/food_payment_screen.dart';
import 'package:employee_flutter/services/food_service.dart';
import 'package:employee_flutter/widgets/food_ui.dart';
import 'package:employee_flutter/widgets/fx_widgets.dart';
import 'package:employee_flutter/widgets/skeletons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

/// In-memory [FoodService] double — no network, no SharedPreferences.
class _FakeFoodService implements FoodService {
  _FakeFoodService({
    this.menus = const [],
    this.bookingData = const <FoodBooking>[],
  });

  /// Fallback menus returned when [menusByDate] has no entry for a date
  /// (keeps the single-date Stage 3 tests working unchanged).
  List<MenuPublication> menus;

  /// Bookings returned by fetchBookings (for already-booked tests).
  List<FoodBooking> bookingData = const <FoodBooking>[];

  /// When set, fetchBookings fails with this error.
  String? bookingError;

  /// Number of fetchBookings calls.
  int fetchBookingsCalls = 0;

  /// Per-date menus, so each service date can publish different meals.
  Map<String, List<MenuPublication>> menusByDate = {};

  /// Per-date failures, so one date can error while others succeed.
  Map<String, String> errorsByDate = {};

  String? error;
  Completer<void>? gate;
  int fetchCalls = 0;

  /// Every createBooking call, in order — proves the exact submissions.
  final List<Map<String, dynamic>> createdBookings = [];

  /// Per-publication override of the returned envelope; anything not
  /// listed here succeeds (mirroring a healthy server).
  Map<String, Map<String, dynamic>> bookingResults = {};

  /// When set, createBooking awaits it before returning — used to hold a
  /// submission in flight (double-tap protection tests).
  Completer<void>? bookingGate;

  /// Every requested service date, in order — proves per-date fetching and
  /// that switching between dates never issues a duplicate request.
  final List<String> requestedDates = [];

  /// Delivery windows returned by fetchActiveDeliveryWindows.
  List<ActiveDeliveryWindow> windows = const <ActiveDeliveryWindow>[];

  @override
  Future<Map<String, dynamic>> fetchPublishedMenus({
    required String serviceDate,
    String? officeId,
  }) async {
    fetchCalls++;
    requestedDates.add(serviceDate);
    final pending = gate;
    if (pending != null) await pending.future;
    final failure = errorsByDate[serviceDate] ?? error;
    if (failure != null) return {'success': false, 'error': failure};
    final byDate = menusByDate[serviceDate];
    return {'success': true, 'data': byDate ?? menus};
  }

  @override
  Future<Map<String, dynamic>> getSession() async => {
    'success': true,
    'data': FoodSession(),
  };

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
    fetchBookingsCalls++;
    if (bookingError != null) {
      return {'success': false, 'error': bookingError};
    }
    return {'success': true, 'data': bookingData};
  }

  @override
  Future<Map<String, dynamic>> fetchActiveDeliveryWindows({
    String? officeId,
  }) async => {'success': true, 'data': windows};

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
  }) async {
    createdBookings.add(<String, dynamic>{
      'publication_id': publicationId,
      'item_quantities': Map<String, int>.from(itemQuantities),
      if (beneficiaryEmployeeId != null)
        'beneficiary_employee_id': beneficiaryEmployeeId,
    });
    final pending = bookingGate;
    if (pending != null) await pending.future;
    return bookingResults[publicationId] ??
        {'success': true, 'data': FoodBooking.fromJson(const {})};
  }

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

MenuPublication _pub(String id, String mealType, List<PublicationItem> items) =>
    MenuPublication(
      id: id,
      mealType: mealType,
      foodType: 'VEG',
      status: 'PUBLISHED',
      serviceDate: '2026-12-20',
      items: items,
    );

const PublicationItem _dosa = PublicationItem(
  id: 'pit_1',
  itemName: 'Masala Dosa',
  price: '₹25.50',
  isAvailable: true,
  dietaryType: 'VEG',
);

const PublicationItem _idli = PublicationItem(
  id: 'pit_2',
  itemName: 'Idli',
  price: '₹30.00',
  isAvailable: true,
);

const PublicationItem _jalebi = PublicationItem(
  id: 'pit_3',
  itemName: 'Jalebi',
  price: '40.00',
  isAvailable: false,
);

const PublicationItem _soup = PublicationItem(
  id: 'pit_4',
  itemName: 'Tomato Soup',
  price: '₹20.00',
  isAvailable: true,
);

Widget _wrap(Widget child) => MaterialApp(home: child);

String _expectedDateLabel() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  return 'Today · ${DateFormat('EEE, d MMM').format(today)}';
}

String _dateKey(DateTime date) => DateFormat('yyyy-MM-dd').format(date);

DateTime _today() {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day);
}

/// The weekly date row sits above the scrolling meal list, so it goes
/// offstage as soon as a meal card has been scrolled into view. These
/// finders bypass the offstage filter so the cards stay addressable.
Finder _dateChip(String dateKey) =>
    find.byKey(Key('date_chip_$dateKey'), skipOffstage: false);

Finder _dateRemove(String dateKey) =>
    find.byKey(Key('date_remove_$dateKey'), skipOffstage: false);

/// Brings [finder] into view and taps it. The builder keeps a fixed header
/// above a scrolling list, so a bare `tap()` frequently lands off-screen
/// (under the sticky cart bar or past the bottom edge of the test surface).
Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Taps the weekly date card for [dateKey], scrolling back to the date row.
Future<void> _tapDateChip(WidgetTester tester, String dateKey) async {
  await _tap(tester, _dateChip(dateKey));
}

/// Navigates the weekly date selector until [target]'s card is shown.
Future<void> _ensureWeekVisible(WidgetTester tester, DateTime target) async {
  final card = _dateChip(_dateKey(target));
  var guard = 0;
  while (card.evaluate().isEmpty && guard < 6) {
    await _tap(tester, find.byKey(const Key('choose_date_next')));
    guard++;
  }
}

/// Selects [target] via its weekly date card (adding it if needed).
/// Pass `settle: false` when the resulting fetch is intentionally blocked,
/// so the final pump does not wait on the loading shimmer.
Future<void> _selectDateInPicker(
  WidgetTester tester,
  DateTime target, {
  bool settle = true,
}) async {
  await _ensureWeekVisible(tester, target);
  final card = _dateChip(_dateKey(target));
  await tester.ensureVisible(card);
  await tester.pumpAndSettle();
  await tester.tap(card);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
}

// ---------------------------------------------------------------------------
// Stage 5 fixtures: the same dish (menu item `mi_dosa`) published on two
// dates with DIFFERENT publication item ids and prices — cross-date matching
// must go through `menuItemId`, and each date must keep its own ids.
// ---------------------------------------------------------------------------
const PublicationItem _srcDosa = PublicationItem(
  id: 'pit_src_dosa',
  menuItemId: 'mi_dosa',
  itemName: 'Masala Dosa',
  price: '₹25.50',
  isAvailable: true,
);

const PublicationItem _dstDosa = PublicationItem(
  id: 'pit_dst_dosa',
  menuItemId: 'mi_dosa',
  itemName: 'Masala Dosa',
  price: '₹30.00',
  isAvailable: true,
);

const PublicationItem _dstSoup = PublicationItem(
  id: 'pit_dst_soup',
  menuItemId: 'mi_soup',
  itemName: 'Tomato Soup',
  price: '22.00',
  isAvailable: true,
);

const PublicationItem _srcSoup = PublicationItem(
  id: 'pit_src_soup',
  menuItemId: 'mi_soup',
  itemName: 'Tomato Soup',
  price: '₹20.00',
  isAvailable: true,
);

// ---------------------------------------------------------------------------
// Stage 7.7 fixtures: one service date publishing the SAME meal slot twice
// (two publication rows). Quantities are stored per meal type, so only the
// first publication is ever offered by the menu screen — the second one must
// never surface as an extra, empty review card.
// ---------------------------------------------------------------------------
const PublicationItem _gobi = PublicationItem(
  id: 'pit_gobi',
  itemName: 'Gobi 65',
  price: '₹120.00',
  isAvailable: true,
  dietaryType: 'VEG',
);

const PublicationItem _paneer = PublicationItem(
  id: 'pit_paneer',
  itemName: 'Paneer Kadai',
  price: '₹150.00',
  isAvailable: true,
  dietaryType: 'VEG',
);

const PublicationItem _biryani = PublicationItem(
  id: 'pit_biryani',
  itemName: 'Veg Biryani',
  price: '₹130.00',
  isAvailable: true,
);

/// Stage 7.8B fixture: a fourth Dinner item, so two publications can carry
/// two items each (pub_dinner_a: gobi + paneer, pub_dinner_b: biryani + dal).
/// Publication ids sort a-before-b, matching the deterministic order.
const PublicationItem _dal = PublicationItem(
  id: 'pit_dal',
  itemName: 'Dal Tadka',
  price: '₹100.00',
  isAvailable: true,
  dietaryType: 'VEG',
);

const PublicationItem _chicken = PublicationItem(
  id: 'pit_chicken',
  itemName: 'Chicken Curry',
  price: '₹180.00',
  isAvailable: true,
  dietaryType: 'NON_VEG',
);

const PublicationItem _mystery = PublicationItem(
  id: 'pit_mystery',
  itemName: 'Chef Special',
  price: '₹90.00',
  isAvailable: true,
  dietaryType: 'UNKNOWN',
);

/// Selects [target] from the weekly date cards (adding it if needed).
Future<void> _addDate(WidgetTester tester, DateTime target) async {
  await _selectDateInPicker(tester, target);
}

/// Opens the builder with today and tomorrow selected, ending on today
/// (the source date for common applies).
Future<void> _openWithTwoDates(
  WidgetTester tester,
  _FakeFoodService fake,
) async {
  await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
  await tester.pumpAndSettle();
  await _addDate(tester, _today().add(const Duration(days: 1)));
  await _tapDateChip(tester, _dateKey(_today()));
  await tester.pumpAndSettle();
}

Future<void> _closeSheet(WidgetTester tester) async {
  final back = find.byKey(const Key('review_back_to_menu'));
  if (back.evaluate().isNotEmpty) {
    await tester.tap(back);
    await tester.pumpAndSettle();
    return;
  }
  final close = find.widgetWithText(FxSecondaryButton, 'Close');
  await tester.ensureVisible(close);
  await tester.pumpAndSettle();
  await tester.tap(close);
  await tester.pumpAndSettle();
}

/// Gives the tests a taller surface so second meal cards are built.
void _setLargeViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1400, 1200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

/// Selects the active date's Breakfast meal and adds [qty] of its first item.
Future<void> _selectBreakfastQty(WidgetTester tester, int qty) async {
  await _selectMealQty(tester, 'Breakfast', qty);
}

/// Selects the meal labelled [mealLabel] and sets its first item to [qty].
/// The Add / stepper controls are scoped to that meal's section, so it stays
/// correct even when several meals carry selections. A [qty] of 0 adds
/// nothing (the web UI has no separate meal-selection step).
Future<void> _selectMealQty(
  WidgetTester tester,
  String mealLabel,
  int qty,
) async {
  final section = find.byKey(Key('meal_section_${mealLabel.toUpperCase()}'));
  await tester.ensureVisible(section);
  await tester.pumpAndSettle();
  if (qty <= 0) return;
  final addInMeal = find.descendant(
    of: section,
    matching: find.byIcon(Icons.add_rounded),
  );
  await tester.ensureVisible(addInMeal.first);
  await tester.pumpAndSettle();
  for (var i = 0; i < qty; i++) {
    await tester.tap(addInMeal.first);
    await tester.pump();
  }
}

/// The Add / stepper controls of one meal's section.
Finder _mealControls(WidgetTester tester, String mealLabel, IconData icon) =>
    find.descendant(
      of: find.byKey(Key('meal_section_${mealLabel.toUpperCase()}')),
      matching: find.byIcon(icon),
    );

/// Opens the review sheet from the builder's bottom bar.
Future<void> _openReview(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(FxPrimaryButton, 'Review Order'));
  await tester.pumpAndSettle();
}

/// Taps "Confirm booking" and waits for the submission to finish.
/// (Only safe when no bookingGate is held — a held gate needs plain pumps
/// because the loading spinner never settles.)
Future<void> _confirmBooking(WidgetTester tester) async {
  final confirm = find.byKey(const Key('review_confirm'));
  await tester.ensureVisible(confirm);
  await tester.pumpAndSettle();
  await tester.tap(confirm);
  await tester.pumpAndSettle();
}

/// The sticky cart's "N items added" line.
String _cartSummary(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('summary_combinations'))).data!;

/// Whether the Review Order button is currently tappable.
bool _reviewOrderEnabled(WidgetTester tester) =>
    tester
        .widget<FxPrimaryButton>(find.byKey(const Key('review_order')))
        .onPressed !=
    null;

/// Number of (date, meal) cards on the Review Order page. Every card owns
/// a `review_remove_<date>_<meal>` delete control, whatever the key scope.
int _reviewCardCount(WidgetTester tester) => find
    .byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey &&
          (widget.key! as ValueKey).value.toString().startsWith(
            'review_remove_',
          ),
    )
    .evaluate()
    .length;

Color _dietaryBorderColor(WidgetTester tester, String itemId) {
  final container = tester.widget<Container>(
    find.byKey(Key('dietary_mark_$itemId')),
  );
  final decoration = container.decoration! as BoxDecoration;
  return (decoration.border! as Border).top.color;
}

Color _dietaryDotColor(WidgetTester tester, String itemId) => tester
    .widget<Icon>(
      find.descendant(
        of: find.byKey(Key('dietary_mark_$itemId')),
        matching: find.byIcon(Icons.circle),
      ),
    )
    .color!;

FoodBooking _booking(
  String serviceDate,
  String mealType,
  String status, {
  String? publicationId,
  List<FoodBookingItem> items = const <FoodBookingItem>[],
}) => FoodBooking(
  serviceDate: serviceDate,
  mealType: mealType,
  status: status,
  publicationId: publicationId,
  items: items,
);

void main() {
  testWidgets('builder opens from the Food tab', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
    );

    await tester.pumpWidget(_wrap(FoodMenuScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Book a meal'));
    await tester.pumpAndSettle();

    expect(find.byType(FoodBookingBuilderScreen), findsOneWidget);
    // No gradient banner — the ordering interface starts at the top.
    expect(find.text('Food / Meal Booking'), findsNothing);
    expect(
      find.text('Order your daily meal from the office menu'),
      findsNothing,
    );
    expect(find.text('Order Food'), findsOneWidget);
    // The builder received the injected service and loaded the meals.
    expect(find.text('Breakfast'), findsOneWidget);
    expect(fake.fetchCalls, 2);
  });

  testWidgets('shows only the meals published for the date', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
        _pub('pub_d', 'DINNER', [_soup]),
      ],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    expect(find.text('Breakfast'), findsOneWidget);
    expect(find.text('Dinner'), findsOneWidget);
    // The Lunch section is always present, with its empty message.
    expect(find.text('Lunch'), findsOneWidget);
    expect(find.text('No lunch published for this date.'), findsOneWidget);
    expect(fake.fetchCalls, 1);
  });

  testWidgets('multiple meals can be ordered together', (tester) async {
    _setLargeViewport(tester);
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa, _idli]),
        _pub('pub_d', 'DINNER', [_soup]),
      ],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // Every published meal is visible at once (the web menu stacks them).
    expect(find.text('Masala Dosa'), findsOneWidget);
    expect(find.text('Idli'), findsOneWidget);
    expect(find.text('Tomato Soup'), findsOneWidget);

    // Ordering from two meals at once keeps both in the cart.
    await _selectMealQty(tester, 'Breakfast', 1);
    await _selectMealQty(tester, 'Dinner', 2);
    expect(_cartSummary(tester), '3 items added');
    expect(find.byKey(const Key('food_booking_qty_pit_1')), findsOneWidget);
    expect(find.byKey(const Key('food_booking_qty_pit_4')), findsOneWidget);
  });

  testWidgets('multiple items can be selected within a meal', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa, _idli]),
      ],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _tap(tester, find.text('Breakfast'));
    await tester.pump();

    final adds = find.byIcon(Icons.add_rounded);
    expect(adds, findsNWidgets(2));
    await tester.ensureVisible(adds.at(0));
    await tester.pumpAndSettle();
    await _tap(tester, adds.at(0));
    await tester.pump();
    await tester.ensureVisible(adds.at(1));
    await tester.pumpAndSettle();
    await _tap(tester, adds.at(1));
    await tester.pump();

    expect(find.byKey(const Key('food_booking_qty_pit_1')), findsOneWidget);
    expect(find.byKey(const Key('food_booking_qty_pit_2')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹55.50',
    );
  });

  testWidgets('quantities increase and decrease correctly', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _tap(tester, find.text('Breakfast'));
    await tester.pump();

    final qty = find.byKey(const Key('food_booking_qty_pit_1'));
    final add = _mealControls(tester, 'Breakfast', Icons.add_rounded);
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pump();
    await tester.tap(add);
    await tester.pump();
    expect(tester.widget<Text>(qty).data, '2');
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹51.00',
    );

    final remove = _mealControls(tester, 'Breakfast', Icons.remove_rounded);
    await tester.ensureVisible(remove);
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pump();
    expect(tester.widget<Text>(qty).data, '1');
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹25.50',
    );
  });

  testWidgets('unavailable items cannot be selected', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa, _idli, _jalebi]),
      ],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _tap(tester, find.text('Breakfast'));
    await tester.pump();

    expect(find.text('Unavailable'), findsOneWidget);
    // Steppers exist only for the two available items.
    expect(find.byIcon(Icons.add_rounded), findsNWidgets(2));
    expect(find.byKey(const Key('food_booking_qty_pit_3')), findsNothing);
  });

  testWidgets('review shows the date, meals, items, quantities and totals', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa, _idli, _jalebi]),
      ],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _tap(tester, find.text('Breakfast'));
    await tester.pump();
    final adds = find.byIcon(Icons.add_rounded);
    await _tap(tester, adds.at(0)); // Masala Dosa ×1
    await tester.pump();
    await _tap(tester, adds.at(1)); // Idli ×1
    await tester.pump();

    await tester.tap(find.widgetWithText(FxPrimaryButton, 'Review Order'));
    await tester.pumpAndSettle();

    expect(find.text('Review your order'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('review_date'))).data,
      _expectedDateLabel(),
    );
    expect(find.text('Masala Dosa × 1'), findsOneWidget);
    expect(find.text('Idli × 1'), findsOneWidget);
    expect(find.text('Breakfast'), findsWidgets);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('review_meal_total_BREAKFAST')))
          .data,
      '₹55.50',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('review_total'))).data,
      '₹55.50',
    );
    expect(
      find.text(
        'No booking has been placed yet — prices are for display only.',
      ),
      findsNothing,
    );
    expect(
      find.text(
        'Each meal is booked separately. Your company is billed '
        '(no payment needed).',
      ),
      findsNothing,
    );
  });

  testWidgets('review order is disabled with an empty selection', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    final button = tester.widget<FxPrimaryButton>(
      find.widgetWithText(FxPrimaryButton, 'Review Order'),
    );
    expect(button.onPressed, isNull);
    // Still on the builder — no review page was opened.
    expect(find.text('Review your order'), findsNothing);
  });

  testWidgets('shows a loading skeleton until menus arrive', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
    )..gate = Completer<void>();

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pump();

    expect(find.byType(SkeletonAnnouncementRow), findsWidgets);
    expect(find.text('Breakfast'), findsNothing);

    fake.gate!.complete();
    await tester.pumpAndSettle();

    expect(find.byType(SkeletonAnnouncementRow), findsNothing);
    expect(find.text('Breakfast'), findsOneWidget);
  });

  testWidgets('shows the empty state when nothing is published', (
    tester,
  ) async {
    final fake = _FakeFoodService();

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    expect(find.text('No meals published'), findsOneWidget);
  });

  testWidgets('shows the error state and retries on demand', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
    )..error = 'Boom';

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    expect(find.text('Boom'), findsOneWidget);
    expect(fake.fetchCalls, 1);

    fake.error = null;
    await _tap(tester, find.widgetWithText(FxPrimaryButton, 'Try again'));
    await tester.pumpAndSettle();

    expect(find.text('Breakfast'), findsOneWidget);
    expect(fake.fetchCalls, 2);
  });

  testWidgets('existing Food navigation remains functional', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
    );

    await tester.pumpWidget(_wrap(FoodMenuScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // Menu card → detail → back. (The meal filter segment also reads
    // "Breakfast", so tap the card occurrence — the later one in the tree.)
    await tester.tap(find.text('Breakfast').last);
    await tester.pumpAndSettle();
    expect(find.text('Menu Details'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Food'), findsOneWidget);

    // Bookings entry still works.
    await tester.tap(find.byTooltip('My Food Bookings'));
    await tester.pumpAndSettle();
    expect(find.text('My meal bookings'), findsOneWidget);
  });

  // ---------------------------------------------------------------------
  // Stage 4 — multi-date selection
  // ---------------------------------------------------------------------

  testWidgets('defaults to today and fetches only today', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    final todayKey = _dateKey(_today());
    expect(_dateChip(todayKey), findsOneWidget);
    expect(
      find.text(DateFormat('EEE').format(_today()).toUpperCase()),
      findsOneWidget,
    );
    expect(fake.requestedDates, <String>[todayKey]);
    expect(fake.fetchCalls, 1);
  });

  testWidgets('date cards display the weekday and day number', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    final today = _today();
    expect(
      find.text(DateFormat('EEE').format(today).toUpperCase()),
      findsOneWidget,
    );
    expect(find.text('${today.day}'), findsOneWidget);
  });

  testWidgets('breakfast, lunch and dinner appear as separate meal sections', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
        _pub('pub_c', 'LUNCH', [_idli]),
        _pub('pub_d', 'DINNER', [_soup]),
      ],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    expect(find.text('Breakfast'), findsOneWidget);
    expect(find.text('Lunch'), findsOneWidget);
    expect(find.text('Dinner'), findsOneWidget);
  });

  testWidgets('multiple dates can be added and are all shown', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    final today = _today();
    final tomorrow = today.add(const Duration(days: 1));

    // No Add Date control; dates are selected by tapping their cards.
    expect(find.byKey(const Key('add_date')), findsNothing);
    await _addDate(tester, tomorrow);

    expect(_dateChip(_dateKey(today)), findsOneWidget);
    expect(_dateChip(_dateKey(tomorrow)), findsOneWidget);
    expect(find.text('${today.day}'), findsOneWidget);
    expect(find.text('${tomorrow.day}'), findsOneWidget);
    // One fetch per date — no duplicates.
    expect(fake.requestedDates, [_dateKey(today), _dateKey(tomorrow)]);
  });

  testWidgets('duplicate dates are not added and are not refetched', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    final today = _today();
    final todayKey = _dateKey(today);

    // Tapping today's already-selected card again only re-activates it:
    // no duplicate date and no refetch.
    await _addDate(tester, today);

    expect(fake.requestedDates, <String>[todayKey]); // no second fetch
    expect(fake.fetchCalls, 1);
    expect(_dateChip(todayKey), findsOneWidget); // still 1
    expect(_dateRemove(todayKey), findsNothing);
  });

  testWidgets('past and out-of-range dates cannot be selected', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    final today = _today();
    final todayKey = _dateKey(today);

    // The displayed week only contains in-range dates (today..today+30);
    // yesterday has no card and cannot be navigated to.
    final yesterday = today.subtract(const Duration(days: 1));
    expect(_dateChip(_dateKey(yesterday)), findsNothing);
    expect(_dateChip(todayKey), findsOneWidget);
    expect(fake.requestedDates, <String>[todayKey]);

    // Previous-week navigation is disabled at today's week.
    final prev = tester.widget<IconButton>(
      find.byKey(const Key('choose_date_prev')),
    );
    expect(prev.onPressed, isNull);

    // Navigating far forward never reaches beyond today+30: the
    // next-week button disables at the last in-range week and
    // today+40 has no card while today+30 does.
    for (var i = 0; i < 6; i++) {
      final next = tester.widget<IconButton>(
        find.byKey(const Key('choose_date_next')),
      );
      if (next.onPressed == null) break;
      await tester.tap(find.byKey(const Key('choose_date_next')));
      await tester.pumpAndSettle();
    }
    expect(
      _dateChip(_dateKey(today.add(const Duration(days: 30)))),
      findsOneWidget,
    );
    expect(
      _dateChip(_dateKey(today.add(const Duration(days: 40)))),
      findsNothing,
    );
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('choose_date_next')))
          .onPressed,
      isNull,
    );
    expect(fake.requestedDates, <String>[todayKey]);
  });

  testWidgets('published meals differ correctly between dates', (tester) async {
    final today = _today();
    final tomorrow = today.add(const Duration(days: 1));
    final fake = _FakeFoodService()
      ..menusByDate = {
        _dateKey(today): [
          _pub('pub_b', 'BREAKFAST', [_dosa]),
        ],
        _dateKey(tomorrow): [
          _pub('pub_l', 'LUNCH', [_soup]),
        ],
      };

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    expect(find.text('Breakfast'), findsOneWidget);
    expect(find.text('Lunch'), findsOneWidget);
    expect(find.text('No lunch published for this date.'), findsOneWidget);

    await _selectDateInPicker(tester, tomorrow);

    expect(find.text('Lunch'), findsOneWidget);
    expect(find.text('Breakfast'), findsOneWidget);
    expect(find.text('No breakfast published for this date.'), findsOneWidget);
    expect(fake.requestedDates, [_dateKey(today), _dateKey(tomorrow)]);
  });

  testWidgets('selections are independent per date and survive switching', (
    tester,
  ) async {
    final today = _today();
    final tomorrow = today.add(const Duration(days: 1));
    // The SAME publication item id appears on both dates with different
    // names — quantities must never leak between the dates.
    const todayItem = PublicationItem(
      id: 'pit_same',
      itemName: 'Masala Dosa',
      price: '₹25.50',
      isAvailable: true,
    );
    const tomorrowItem = PublicationItem(
      id: 'pit_same',
      itemName: 'Paneer Tikka',
      price: '40.00',
      isAvailable: true,
    );
    final fake = _FakeFoodService()
      ..menusByDate = {
        _dateKey(today): [
          _pub('pub_today', 'BREAKFAST', [todayItem]),
        ],
        _dateKey(tomorrow): [
          _pub('pub_tomorrow', 'BREAKFAST', [tomorrowItem]),
        ],
      };

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // Today: select Breakfast, quantity 2 (51.00).
    await _tap(tester, find.text('Breakfast'));
    await tester.pump();
    await _tap(tester, find.byIcon(Icons.add_rounded));
    await tester.pump();
    await _tap(tester, find.byIcon(Icons.add_rounded));
    await tester.pump();
    expect(
      tester
          .widget<Text>(find.byKey(const Key('food_booking_qty_pit_same')))
          .data,
      '2',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹51.00',
    );

    // Add tomorrow — it becomes active with a fresh quantity for the same
    // item id, while today's selection stays in the grand total.
    await _selectDateInPicker(tester, tomorrow);
    await tester.pump();
    // Nothing ordered here yet — the item shows its "Add" control.
    expect(find.byKey(const Key('food_booking_qty_pit_same')), findsNothing);
    expect(find.text('Add'), findsOneWidget);
    expect(find.text('Masala Dosa'), findsNothing);
    expect(find.text('Paneer Tikka'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹51.00',
    );

    // Tomorrow: quantity 1 → 51.00 + 40.00.
    await _tap(tester, find.byIcon(Icons.add_rounded));
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹91.00',
    );

    // Switch back to today — its meal selection and quantity survive.
    await _tapDateChip(tester, _dateKey(today));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(find.byKey(const Key('food_booking_qty_pit_same')))
          .data,
      '2',
    );
    expect(find.text('Masala Dosa'), findsOneWidget);
    expect(find.text('Paneer Tikka'), findsNothing);
    // Still selected: the stepper (not the Add button) is showing.
    expect(find.text('Add'), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹91.00',
    );

    // Each date fetched exactly once — switching caused no duplicates.
    expect(fake.requestedDates, [_dateKey(today), _dateKey(tomorrow)]);
  });

  testWidgets('touching a date switches to it instead of multi-selecting', (
    tester,
  ) async {
    final today = _today();
    final tomorrow = today.add(const Duration(days: 1));
    final fake = _FakeFoodService()
      ..menusByDate = {
        _dateKey(today): [
          _pub('pub_today', 'BREAKFAST', [_dosa]),
        ],
        _dateKey(tomorrow): [
          _pub('pub_l', 'DINNER', [_soup]),
        ],
      };

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // Today: Breakfast ×1 (25.50).
    await _selectMealQty(tester, 'Breakfast', 1);
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹25.50',
    );

    // Touching tomorrow just switches to it (web `handleDateClick`): only
    // the viewed date is highlighted and there is no remove affordance.
    await _selectDateInPicker(tester, tomorrow);
    final todayChip = tester.widget<Container>(_dateChip(_dateKey(today)));
    final tomorrowChip = tester.widget<Container>(
      _dateChip(_dateKey(tomorrow)),
    );
    expect(
      (tomorrowChip.decoration! as BoxDecoration).color,
      FoodColors.blue600,
    );
    expect((todayChip.decoration! as BoxDecoration).color, Colors.white);
    expect(_dateRemove(_dateKey(today)), findsNothing);
    expect(_dateRemove(_dateKey(tomorrow)), findsNothing);

    // The cart keeps today's order while tomorrow's is added — the web
    // cart accumulates across dates.
    await _selectMealQty(tester, 'Dinner', 1);
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹45.50',
    );

    // Switching back to today shows its own selection again.
    await _tapDateChip(tester, _dateKey(today));
    await tester.pumpAndSettle();
    expect(find.text('Masala Dosa'), findsOneWidget);
    expect(find.text('Tomato Soup'), findsNothing);
    expect(_cartSummary(tester), '2 items added');
    expect(fake.requestedDates, [_dateKey(today), _dateKey(tomorrow)]);
  });

  testWidgets('per-date loading shows a skeleton until that date arrives', (
    tester,
  ) async {
    final today = _today();
    final tomorrow = today.add(const Duration(days: 1));
    final fake = _FakeFoodService()
      ..menusByDate = {
        _dateKey(today): [
          _pub('pub_today', 'BREAKFAST', [_dosa]),
        ],
        _dateKey(tomorrow): [
          _pub('pub_l', 'LUNCH', [_soup]),
        ],
      };

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle(); // today loaded

    // Only future fetches block (today is already cached).
    fake.gate = Completer<void>();

    await _selectDateInPicker(tester, tomorrow, settle: false);

    expect(find.byType(SkeletonAnnouncementRow), findsWidgets);
    expect(find.text('Lunch'), findsNothing);

    fake.gate!.complete();
    await tester.pumpAndSettle();

    expect(find.byType(SkeletonAnnouncementRow), findsNothing);
    expect(find.text('Lunch'), findsOneWidget);
  });

  testWidgets('per-date empty state does not affect other dates', (
    tester,
  ) async {
    final today = _today();
    final tomorrow = today.add(const Duration(days: 1));
    final fake = _FakeFoodService()
      ..menusByDate = {
        _dateKey(today): [
          _pub('pub_today', 'BREAKFAST', [_dosa]),
        ],
        _dateKey(tomorrow): <MenuPublication>[],
      };

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _selectDateInPicker(tester, tomorrow);

    expect(find.text('No meals published'), findsOneWidget);

    await _tapDateChip(tester, _dateKey(today));
    await tester.pumpAndSettle();
    expect(find.text('Breakfast'), findsOneWidget);
    expect(find.text('No meals published'), findsNothing);

    // Back to tomorrow — cached empty result, no duplicate request.
    await _tapDateChip(tester, _dateKey(tomorrow));
    await tester.pumpAndSettle();
    expect(find.text('No meals published'), findsOneWidget);
    expect(fake.requestedDates, [_dateKey(today), _dateKey(tomorrow)]);
  });

  testWidgets('per-date errors are isolated and retried on demand', (
    tester,
  ) async {
    final today = _today();
    final tomorrow = today.add(const Duration(days: 1));
    final fake = _FakeFoodService()
      ..menusByDate = {
        _dateKey(today): [
          _pub('pub_today', 'BREAKFAST', [_dosa]),
        ],
        _dateKey(tomorrow): [
          _pub('pub_l', 'LUNCH', [_soup]),
        ],
      }
      ..errorsByDate = {_dateKey(tomorrow): 'Boom'};

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _selectDateInPicker(tester, tomorrow);

    expect(find.text('Boom'), findsOneWidget);
    expect(_dateChip(_dateKey(tomorrow)), findsOneWidget);

    // Today is unaffected by tomorrow's error.
    await _tapDateChip(tester, _dateKey(today));
    await tester.pumpAndSettle();
    expect(find.text('Breakfast'), findsOneWidget);
    expect(find.text('Boom'), findsNothing);

    // Back to tomorrow — cached error, no automatic refetch.
    await _tapDateChip(tester, _dateKey(tomorrow));
    await tester.pumpAndSettle();
    expect(find.text('Boom'), findsOneWidget);
    expect(fake.requestedDates, [_dateKey(today), _dateKey(tomorrow)]);

    // Fix and retry → one explicit extra fetch for tomorrow only.
    fake.errorsByDate.remove(_dateKey(tomorrow));
    await _tap(tester, find.widgetWithText(FxPrimaryButton, 'Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Lunch'), findsOneWidget);
    expect(fake.requestedDates, [
      _dateKey(today),
      _dateKey(tomorrow),
      _dateKey(tomorrow),
    ]);
  });

  testWidgets('review groups selections by service date and meal', (
    tester,
  ) async {
    final today = _today();
    final tomorrow = today.add(const Duration(days: 1));
    final fake = _FakeFoodService()
      ..menusByDate = {
        _dateKey(today): [
          _pub('pub_today', 'BREAKFAST', [_dosa]),
        ],
        _dateKey(tomorrow): [
          _pub('pub_l', 'DINNER', [_soup]),
        ],
      };

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // Today: Breakfast ×1.
    await _tap(tester, find.text('Breakfast'));
    await tester.pump();
    await _tap(tester, find.byIcon(Icons.add_rounded));
    await tester.pump();

    // Tomorrow: Dinner ×1.
    await _selectDateInPicker(tester, tomorrow);
    await _tap(tester, find.text('Dinner'));
    await tester.pump();
    await _tap(tester, find.byIcon(Icons.add_rounded));
    await tester.pump();

    await tester.tap(find.widgetWithText(FxPrimaryButton, 'Review Order'));
    await tester.pumpAndSettle();

    expect(find.text('Review your order'), findsOneWidget);
    // Multiple selected dates → date-scoped keys on both sections.
    expect(find.byKey(Key('review_date_${_dateKey(today)}')), findsOneWidget);
    expect(
      find.byKey(Key('review_date_${_dateKey(tomorrow)}')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('review_date')), findsNothing);
    expect(find.text('Masala Dosa × 1'), findsOneWidget);
    expect(find.text('Tomato Soup × 1'), findsOneWidget);
    expect(
      tester
          .widget<Text>(
            find.byKey(Key('review_meal_total_${_dateKey(today)}_BREAKFAST')),
          )
          .data,
      '₹25.50',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(Key('review_meal_total_${_dateKey(tomorrow)}_DINNER')),
          )
          .data,
      '₹20.00',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('review_total'))).data,
      '₹45.50',
    );
    expect(
      find.text(
        'No booking has been placed yet — prices are for display only.',
      ),
      findsNothing,
    );
  });

  // ---------------------------------------------------------------------
  // Stage 6 — booking submission
  // ---------------------------------------------------------------------

  testWidgets(
    'submits one booking per date and meal with each date\'s own ids, '
    'then clears on Done',
    (tester) async {
      final today = _today();
      final tomorrow = today.add(const Duration(days: 1));
      final fake = _FakeFoodService()
        ..menusByDate = {
          _dateKey(today): [
            _pub('pub_t', 'BREAKFAST', [_srcDosa]),
            _pub('pub_tl', 'LUNCH', [_srcSoup]),
          ],
          _dateKey(tomorrow): [
            _pub('pub_m', 'BREAKFAST', [_dstDosa]),
            _pub('pub_ml', 'LUNCH', [_dstSoup]),
          ],
        };
      await _openWithTwoDates(tester, fake);

      // Today: Breakfast Masala Dosa ×2, Lunch Tomato Soup ×1.
      await _selectMealQty(tester, 'Breakfast', 2);
      await _selectMealQty(tester, 'Lunch', 1);
      // Tomorrow: Breakfast ×1, Lunch ×1.
      await _tapDateChip(tester, _dateKey(tomorrow));
      await tester.pumpAndSettle();
      await _selectMealQty(tester, 'Breakfast', 1);
      await _selectMealQty(tester, 'Lunch', 1);

      await _openReview(tester);
      expect(find.byKey(const Key('review_confirm')), findsOneWidget);
      expect(
        find.text(
          'No booking has been placed yet — prices are for display only.',
        ),
        findsNothing,
      );

      await _confirmBooking(tester);

      // One POST per (date, meal) — ascending date, Breakfast before Lunch —
      // each carrying that date's own publication and item ids, no prices
      // and no beneficiary.
      expect(fake.createdBookings, hasLength(4));
      expect(fake.createdBookings[0], <String, dynamic>{
        'publication_id': 'pub_t',
        'item_quantities': {'pit_src_dosa': 2},
      });
      expect(fake.createdBookings[1], <String, dynamic>{
        'publication_id': 'pub_tl',
        'item_quantities': {'pit_src_soup': 1},
      });
      expect(fake.createdBookings[2], <String, dynamic>{
        'publication_id': 'pub_m',
        'item_quantities': {'pit_dst_dosa': 1},
      });
      expect(fake.createdBookings[3], <String, dynamic>{
        'publication_id': 'pub_ml',
        'item_quantities': {'pit_dst_soup': 1},
      });
      for (final call in fake.createdBookings) {
        expect(call.containsKey('beneficiary_employee_id'), isFalse);
      }

      // Success view.
      expect(find.byKey(const Key('booking_results')), findsOneWidget);
      expect(find.text('4 meals booked successfully!'), findsOneWidget);
      expect(find.byKey(const Key('booking_done')), findsOneWidget);

      // Done closes the sheet and every selection is booked (cleared).
      await tester.tap(find.byKey(const Key('booking_done')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
        'Estimated total ₹0.00',
      );
    },
  );

  testWidgets(
    'a failed booking keeps its selections and a retry re-submits only '
    'what failed',
    (tester) async {
      final today = _today();
      final tomorrow = today.add(const Duration(days: 1));
      final fake = _FakeFoodService()
        ..menusByDate = {
          _dateKey(today): [
            _pub('pub_t', 'BREAKFAST', [_srcDosa]),
          ],
          _dateKey(tomorrow): [
            _pub('pub_m', 'BREAKFAST', [_dstDosa]),
          ],
        };
      await _openWithTwoDates(tester, fake);

      await _selectBreakfastQty(tester, 1); // today
      await _tapDateChip(tester, _dateKey(tomorrow));
      await tester.pumpAndSettle();
      await _selectBreakfastQty(tester, 1); // tomorrow
      await _tapDateChip(tester, _dateKey(today));
      await tester.pumpAndSettle();

      // Tomorrow's booking fails; today's succeeds.
      fake.bookingResults = {
        'pub_m': {
          'success': false,
          'error': 'Meal already booked for this date',
        },
      };

      await _openReview(tester);
      await _confirmBooking(tester);

      expect(fake.createdBookings, hasLength(2));
      expect(fake.createdBookings[0]['publication_id'], 'pub_t');
      expect(fake.createdBookings[1]['publication_id'], 'pub_m');
      expect(find.byKey(const Key('booking_results')), findsOneWidget);
      expect(
        find.byKey(Key('booking_ok_${_dateKey(today)}_BREAKFAST')),
        findsOneWidget,
      );
      expect(
        find.byKey(Key('booking_err_${_dateKey(tomorrow)}_BREAKFAST')),
        findsOneWidget,
      );
      expect(
        find.textContaining('Meal already booked for this date'),
        findsOneWidget,
      );
      expect(find.textContaining('1 of 2 booked'), findsOneWidget);

      // Close: only tomorrow's selection remains (today was booked).
      await _closeSheet(tester);
      expect(
        tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
        'Estimated total ₹30.00',
      );

      // Retry: exactly the failed publication is re-submitted, nothing else.
      await _openReview(tester);
      await _confirmBooking(tester);
      expect(fake.createdBookings, hasLength(3));
      expect(fake.createdBookings[2]['publication_id'], 'pub_m');
      expect(
        find.byKey(Key('booking_ok_${_dateKey(today)}_BREAKFAST')),
        findsNothing,
      );
      expect(
        find.byKey(Key('booking_err_${_dateKey(tomorrow)}_BREAKFAST')),
        findsOneWidget,
      );
      expect(find.textContaining('0 of 1 booked'), findsOneWidget);

      // Server recovers: the remaining selection books on the next try.
      fake.bookingResults = {};
      await _closeSheet(tester);
      await _openReview(tester);
      await _confirmBooking(tester);
      expect(fake.createdBookings, hasLength(4));
      expect(find.text('1 meal booked successfully!'), findsOneWidget);
      await tester.tap(find.byKey(const Key('booking_done')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
        'Estimated total ₹0.00',
      );
    },
  );

  testWidgets('a total failure surfaces the service error and preserves the '
      'selection', (tester) async {
    final today = _today();
    final fake =
        _FakeFoodService(
            menus: [
              _pub('pub_t', 'BREAKFAST', [_srcDosa]),
            ],
          )
          ..bookingResults = {
            'pub_t': {
              'success': false,
              'error': 'Quantity must be between 1 and 100.',
            },
          };
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _selectBreakfastQty(tester, 1);
    await _openReview(tester);
    await _confirmBooking(tester);

    expect(fake.createdBookings, hasLength(1));
    expect(
      find.byKey(Key('booking_err_${_dateKey(today)}_BREAKFAST')),
      findsOneWidget,
    );
    expect(
      find.byKey(Key('booking_ok_${_dateKey(today)}_BREAKFAST')),
      findsNothing,
    );
    expect(
      find.textContaining('Quantity must be between 1 and 100.'),
      findsOneWidget,
    );
    expect(find.textContaining('0 of 1 booked'), findsOneWidget);
    expect(find.text('1 meal booked successfully!'), findsNothing);

    // The selection is untouched and reviewable again.
    await _closeSheet(tester);
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹25.50',
    );
    await _openReview(tester);
    expect(find.byKey(const Key('review_confirm')), findsOneWidget);
    await _closeSheet(tester);
  });

  testWidgets('confirm is disabled while a submission is in flight', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_t', 'BREAKFAST', [_srcDosa]),
      ],
    );
    fake.bookingGate = Completer<void>();
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _selectBreakfastQty(tester, 1);
    await _openReview(tester);

    await tester.tap(find.byKey(const Key('review_confirm')));
    await tester.pump();
    // The button shows a spinner instead of its label while in flight.
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    // Further taps while in flight do nothing — still exactly one call.
    await tester.tap(find.byKey(const Key('review_confirm')));
    await tester.pump();
    expect(fake.createdBookings, hasLength(1));

    fake.bookingGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('1 meal booked successfully!'), findsOneWidget);
    expect(find.byKey(const Key('booking_done')), findsOneWidget);
  });

  testWidgets('a selected meal with no quantities is never submitted', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_t', 'BREAKFAST', [_srcDosa]),
        _pub('pub_tl', 'LUNCH', [_srcSoup]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // Breakfast is toggled on but nothing is ordered from it; Lunch ×1.
    await _tap(tester, find.text('Breakfast'));
    await tester.pump();
    await _selectMealQty(tester, 'Lunch', 1);

    await _openReview(tester);
    await _confirmBooking(tester);

    // Only the Lunch publication is submitted — an empty-items POST would
    // violate the 1..100 contract and must never happen.
    expect(fake.createdBookings, hasLength(1));
    expect(fake.createdBookings[0]['publication_id'], 'pub_tl');
    expect(find.text('1 meal booked successfully!'), findsOneWidget);
  });

  // ---------------------------------------------------------------------
  // Stage 7.2 — selection screen UI (web shell, tabs, sticky summary)
  // ---------------------------------------------------------------------

  testWidgets(
    'selection screen starts with the pill tabs — no gradient banner',
    (tester) async {
      final fake = _FakeFoodService(
        menus: [
          _pub('pub_t', 'BREAKFAST', [_srcDosa]),
        ],
      );
      await tester.pumpWidget(
        _wrap(FoodBookingBuilderScreen(foodService: fake)),
      );
      await tester.pumpAndSettle();

      // The blue "Food / Meal Booking" banner is gone; the ordering interface
      // starts with the Order Food / My Bookings pill tabs.
      expect(find.text('Food / Meal Booking'), findsNothing);
      expect(
        find.text('Order your daily meal from the office menu'),
        findsNothing,
      );
      final tabsTop = tester.getTopLeft(find.text('Order Food')).dy;
      expect(tabsTop, lessThan(80));
      expect(tabsTop, lessThan(tester.getTopLeft(find.text('Breakfast')).dy));

      // The mode selector is gone.
      expect(find.byKey(const Key('selection_mode')), findsNothing);
      expect(find.text('Customize per date'), findsNothing);
      expect(find.text('Same across dates'), findsNothing);
      expect(find.byKey(const Key('apply_common')), findsNothing);
    },
  );

  testWidgets(
    'Order Food and My Bookings tabs are shown; My Bookings opens history',
    (tester) async {
      final fake = _FakeFoodService();
      await tester.pumpWidget(
        _wrap(FoodBookingBuilderScreen(foodService: fake)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Order Food'), findsOneWidget);
      expect(find.text('My Bookings'), findsOneWidget);

      // My Bookings navigates to the Food bookings screen.
      await tester.tap(find.text('My Bookings'));
      await tester.pumpAndSettle();
      expect(find.text('My meal bookings'), findsOneWidget);
    },
  );

  testWidgets('cart summary shows the items added and the estimated total', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_t', 'BREAKFAST', [_srcDosa]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    expect(
      tester.widget<Text>(find.byKey(const Key('summary_combinations'))).data,
      '0 items added',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹0.00',
    );

    await _selectBreakfastQty(tester, 1);
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_combinations'))).data,
      '1 item added',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹25.50',
    );
  });

  testWidgets('cart summary updates when a quantity changes', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_t', 'BREAKFAST', [_srcDosa]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _selectBreakfastQty(tester, 1);
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_combinations'))).data,
      '1 item added',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹25.50',
    );

    // One more unit of the same item.
    final add = find.byIcon(Icons.add_rounded).first;
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_combinations'))).data,
      '2 items added',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹51.00',
    );
  });

  testWidgets('Review Order button opens the review sheet', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_t', 'BREAKFAST', [_srcDosa]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _selectBreakfastQty(tester, 1);
    await tester.tap(find.byKey(const Key('review_order')));
    await tester.pumpAndSettle();

    expect(find.text('Review your order'), findsOneWidget);
  });

  testWidgets('date section shows the Choose a date heading and date cards', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    expect(find.text('Choose a date'), findsOneWidget);
    expect(find.byKey(const Key('choose_date_calendar')), findsOneWidget);
    expect(find.byKey(const Key('choose_date_prev')), findsOneWidget);
    expect(find.byKey(const Key('choose_date_next')), findsOneWidget);
    expect(find.byKey(const Key('choose_date_range')), findsOneWidget);
    final todayKey = _dateKey(_today());
    expect(_dateChip(todayKey), findsOneWidget);
    expect(find.text('${_today().day}'), findsOneWidget);
  });

  testWidgets('previously booked Breakfast still shows Add and can be ordered again', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
        _pub('pub_c', 'LUNCH', [_idli]),
      ],
      bookingData: [_booking(_dateKey(_today()), 'BREAKFAST', 'CONFIRMED')],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // Previous bookings never mark a meal or item as booked/unavailable:
    // Breakfast keeps its normal Add control and can be ordered again.
    expect(find.text('Already booked for this date'), findsNothing);
    expect(find.text('Booked'), findsNothing);
    expect(
      _mealControls(tester, 'Breakfast', Icons.add_rounded),
      findsOneWidget,
    );
    await _selectMealQty(tester, 'Breakfast', 1);
    expect(_cartSummary(tester), '1 item added');
    expect(find.text('Booked'), findsNothing);
  });

  testWidgets(
    'ordering one Lunch item does not make its sibling unavailable',
    (tester) async {
      final fake = _FakeFoodService(
        menus: [
          _pub('pub_l', 'LUNCH', [_dosa, _idli]),
          _pub('pub_d', 'DINNER', [_soup]),
        ],
        bookingData: [
          _booking(
            _dateKey(_today()),
            'LUNCH',
            'CONFIRMED',
            publicationId: 'pub_l',
            items: const [
              FoodBookingItem(
                publicationItemId: 'pit_1',
                itemName: 'Masala Dosa',
                quantity: 1,
              ),
            ],
          ),
        ],
      );

      await tester.pumpWidget(
        _wrap(FoodBookingBuilderScreen(foodService: fake)),
      );
      await tester.pumpAndSettle();

      // Neither the ordered item nor its sibling is marked booked or
      // unavailable: both keep their normal Add control.
      expect(find.text('Already booked for this date'), findsNothing);
      expect(find.text('Booked'), findsNothing);
      expect(find.text('Unavailable'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('item_card_pit_1')),
          matching: find.byIcon(Icons.add_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('item_card_pit_2')),
          matching: find.byIcon(Icons.add_rounded),
        ),
        findsOneWidget,
      );
      expect(_mealControls(tester, 'Lunch', Icons.add_rounded), findsNWidgets(2));

      // The previously ordered item can be added to the cart again.
      await _selectMealQty(tester, 'Lunch', 1);
      expect(_cartSummary(tester), '1 item added');
    },
  );

  testWidgets(
    'previously ordered Paneer still shows Add, Chicken stays orderable, '
    'and truly unavailable items still show Unavailable',
    (tester) async {
      // Reproduces the reported Dec 31 Lunch: Idli, Paneer and Chicken in one
      // publication, where only Paneer was ordered (quantity 2) before. The
      // extra Jalebi (is_available: false) pins genuine unavailability.
      final fake = _FakeFoodService(
        menus: [
          _pub('pub_l', 'LUNCH', [_paneer, _idli, _chicken, _jalebi]),
        ],
        bookingData: [
          _booking(
            _dateKey(_today()),
            'LUNCH',
            'CONFIRMED',
            publicationId: 'pub_l',
            items: const [
              FoodBookingItem(
                publicationItemId: 'pit_paneer',
                itemName: 'Paneer Kadai',
                quantity: 2,
              ),
            ],
          ),
        ],
      );

      await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
      await tester.pumpAndSettle();

      // Ordered Paneer: no Booked badge, normal Add control.
      expect(
        find.descendant(
          of: find.byKey(const Key('item_card_pit_paneer')),
          matching: find.text('Booked'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('item_card_pit_paneer')),
          matching: find.byIcon(Icons.add_rounded),
        ),
        findsOneWidget,
      );
      // Sibling Chicken was never ordered: still orderable, never Unavailable.
      expect(
        find.descendant(
          of: find.byKey(const Key('item_card_pit_chicken')),
          matching: find.text('Unavailable'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('item_card_pit_chicken')),
          matching: find.byIcon(Icons.add_rounded),
        ),
        findsOneWidget,
      );
      // Genuinely unavailable menu data still shows Unavailable, with no Add.
      expect(
        find.descendant(
          of: find.byKey(const Key('item_card_pit_3')),
          matching: find.text('Unavailable'),
        ),
        findsOneWidget,
      );
      expect(find.text('Unavailable'), findsOneWidget);
      expect(find.text('Booked'), findsNothing);

      // The user can add the previously ordered Paneer to the cart again and
      // submit it; the fake backend records the repeat booking.
      await _selectMealQty(tester, 'Lunch', 1);
      expect(_cartSummary(tester), '1 item added');
      await _openReview(tester);
      expect(find.text('Paneer Kadai × 1'), findsOneWidget);
      await _confirmBooking(tester);
      expect(fake.createdBookings, hasLength(1));
      expect(fake.createdBookings.single['publication_id'], 'pub_l');
      expect(fake.createdBookings.single['item_quantities'], {
        'pit_paneer': 1,
      });
    },
  );

  testWidgets('sibling Chicken can be added after Paneer was ordered', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_l', 'LUNCH', [_paneer, _chicken]),
      ],
      bookingData: [
        _booking(
          _dateKey(_today()),
          'LUNCH',
          'CONFIRMED',
          publicationId: 'pub_l',
          items: const [
            FoodBookingItem(
              publicationItemId: 'pit_paneer',
              itemName: 'Paneer Kadai',
              quantity: 1,
            ),
          ],
        ),
      ],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // Add the never-ordered sibling directly from its own card.
    final chickenAdd = find.descendant(
      of: find.byKey(const Key('item_card_pit_chicken')),
      matching: find.byIcon(Icons.add_rounded),
    );
    expect(chickenAdd, findsOneWidget);
    await _tap(tester, chickenAdd);
    expect(_cartSummary(tester), '1 item added');
    await _openReview(tester);
    await _confirmBooking(tester);
    expect(fake.createdBookings.single['item_quantities'], {
      'pit_chicken': 1,
    });
  });

  testWidgets('sibling publication of a booked meal stays orderable', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_l1', 'LUNCH', [_dosa, _idli]),
        _pub('pub_l2', 'LUNCH', [_soup]),
      ],
      bookingData: [
        _booking(
          _dateKey(_today()),
          'LUNCH',
          'CONFIRMED',
          publicationId: 'pub_l1',
          items: const [
            FoodBookingItem(
              publicationItemId: 'pit_1',
              itemName: 'Masala Dosa',
              quantity: 1,
            ),
          ],
        ),
      ],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // A previous booking in one publication marks nothing: every item of
    // both Lunch publications stays orderable.
    expect(find.text('Already booked for this date'), findsNothing);
    expect(find.text('Booked'), findsNothing);
    expect(find.text('Unavailable'), findsNothing);
    expect(_mealControls(tester, 'Lunch', Icons.add_rounded), findsNWidgets(3));
    await _selectMealQty(tester, 'Lunch', 1);
    expect(_cartSummary(tester), '1 item added');
  });

  testWidgets('previously booked Lunch does not block Dinner', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
        _pub('pub_c', 'LUNCH', [_idli]),
        _pub('pub_d', 'DINNER', [_soup]),
      ],
      bookingData: [_booking(_dateKey(_today()), 'LUNCH', 'CONFIRMED')],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    expect(find.text('Already booked for this date'), findsNothing);
    expect(find.text('Booked'), findsNothing);

    await _selectMealQty(tester, 'Dinner', 1);
    expect(_cartSummary(tester), '1 item added');
  });

  testWidgets('previously booked Dinner does not block Breakfast', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
        _pub('pub_c', 'LUNCH', [_idli]),
        _pub('pub_d', 'DINNER', [_soup]),
      ],
      bookingData: [_booking(_dateKey(_today()), 'DINNER', 'CONFIRMED')],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    expect(find.text('Already booked for this date'), findsNothing);
    expect(find.text('Booked'), findsNothing);

    await _selectMealQty(tester, 'Breakfast', 1);
    expect(_cartSummary(tester), '1 item added');
  });

  testWidgets('cancelled bookings do not block new bookings', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
      bookingData: [_booking(_dateKey(_today()), 'BREAKFAST', 'CANCELLED')],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    expect(find.text('Already booked for this date'), findsNothing);
    expect(find.text('Booked'), findsNothing);
    await _selectMealQty(tester, 'Breakfast', 1);
    expect(_cartSummary(tester), '1 item added');
  });

  testWidgets('unpaid bookings do not block adding the meal to the cart', (
    tester,
  ) async {
    final pending = _booking(
      _dateKey(_today()),
      'BREAKFAST',
      'PENDING_PAYMENT',
    ).copyWith(publicationId: 'pub_b');
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
      bookingData: [pending],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    expect(find.text('Already booked for this date'), findsNothing);
    expect(find.text('Booked'), findsNothing);
    await _selectMealQty(tester, 'Breakfast', 1);
    expect(_cartSummary(tester), '1 item added');
  });

  testWidgets('bookings on other dates do not interfere', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
      bookingData: [
        _booking(
          _dateKey(_today().add(const Duration(days: 1))),
          'BREAKFAST',
          'CONFIRMED',
        ),
      ],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    expect(find.text('Already booked for this date'), findsNothing);
    expect(find.text('Booked'), findsNothing);
    await _selectMealQty(tester, 'Breakfast', 1);
    expect(_cartSummary(tester), '1 item added');
  });

  testWidgets('previously booked meals are submitted again', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
        _pub('pub_c', 'LUNCH', [_idli]),
      ],
      bookingData: [_booking(_dateKey(_today()), 'BREAKFAST', 'CONFIRMED')],
    );

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    expect(find.text('Already booked for this date'), findsNothing);

    // The previously booked Breakfast is no longer excluded: both meals are
    // added to the cart and submitted again.
    await _selectMealQty(tester, 'Breakfast', 1);
    await _selectMealQty(tester, 'Lunch', 1);
    await _openReview(tester);
    await _confirmBooking(tester);

    expect(fake.createdBookings, hasLength(2));
    expect(fake.createdBookings[0]['publication_id'], 'pub_b');
    expect(fake.createdBookings[1]['publication_id'], 'pub_c');
  });

  testWidgets('booking status failure does not affect menu availability', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
    );
    fake.bookingError = 'Booking status unavailable';

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // Availability comes from menu data only; previous-booking records (and
    // their failures) never block or mark menu items.
    expect(find.text('Booking status unavailable'), findsNothing);
    expect(find.text('Unavailable'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const Key('item_card_pit_1')),
        matching: find.byIcon(Icons.add_rounded),
      ),
      findsOneWidget,
    );
  });

  // ---------------------------------------------------------------------
  // Stage 7.3 — Order Food builder + dedicated Review Order page
  // ---------------------------------------------------------------------

  testWidgets('meal sections stay in Breakfast, Lunch, Dinner order and '
      'unpublished ones show an empty message', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_d', 'DINNER', [_soup]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // All three sections are always present, in a fixed reading order.
    final breakfast = tester.getTopLeft(find.text('Breakfast')).dy;
    final lunch = tester.getTopLeft(find.text('Lunch')).dy;
    final dinner = tester.getTopLeft(find.text('Dinner')).dy;
    expect(breakfast, lessThan(lunch));
    expect(lunch, lessThan(dinner));

    expect(find.text('No breakfast published for this date.'), findsOneWidget);
    expect(find.text('No lunch published for this date.'), findsOneWidget);
    expect(find.text('Tomato Soup'), findsOneWidget);
  });

  testWidgets('clearing the cart asks for confirmation first', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_t', 'BREAKFAST', [_srcDosa]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _selectBreakfastQty(tester, 1);
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹25.50',
    );

    await tester.tap(find.byKey(const Key('clear_cart')));
    await tester.pumpAndSettle();

    // Cancelling leaves the selection untouched.
    expect(find.byKey(const Key('clear_cart_confirm')), findsOneWidget);
    await tester.tap(find.byKey(const Key('clear_cart_cancel')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹25.50',
    );

    // Confirming wipes every quantity but keeps the selected date.
    await tester.tap(find.byKey(const Key('clear_cart')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('clear_cart_confirm')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹0.00',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_combinations'))).data,
      '0 items added',
    );
    expect(_dateChip(_dateKey(_today())), findsOneWidget);
  });

  testWidgets('Review Order keeps its label and points forward', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_t', 'BREAKFAST', [_srcDosa]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();
    await _selectBreakfastQty(tester, 1);

    final button = tester.widget<FxPrimaryButton>(
      find.widgetWithText(FxPrimaryButton, 'Review Order'),
    );
    expect(button.label, 'Review Order');
    expect(button.trailingIcon, Icons.arrow_forward_rounded);
  });

  // ---------------------------------------------------------------------
  // Stage 7.3B — sticky cart counts only valid (qty > 0) combinations
  // ---------------------------------------------------------------------

  testWidgets('a meal selected with no items is not counted in the cart', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
        _pub('pub_l', 'LUNCH', [_soup]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // Breakfast toggled on, nothing ordered from it.
    await _selectMealQty(tester, 'Breakfast', 0);

    expect(_cartSummary(tester), '0 items added');
    expect(_reviewOrderEnabled(tester), isFalse);
  });

  testWidgets('one valid meal plus zero-quantity meals counts as one', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
        _pub('pub_l', 'LUNCH', [_soup]),
        _pub('pub_d', 'DINNER', [_idli]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // Breakfast and Dinner are selected with no items; Lunch has one.
    await _selectMealQty(tester, 'Breakfast', 0);
    await _selectMealQty(tester, 'Lunch', 1);
    await _selectMealQty(tester, 'Dinner', 0);

    expect(_cartSummary(tester), '1 item added');

    await _openReview(tester);
    expect(_reviewCardCount(tester), 1);
    expect(find.byKey(const Key('review_meal_total_LUNCH')), findsOneWidget);
    expect(find.byKey(const Key('review_meal_total_BREAKFAST')), findsNothing);
    expect(find.byKey(const Key('review_meal_total_DINNER')), findsNothing);
    expect(
      find.widgetWithText(FxPrimaryButton, 'Confirm 1 Booking'),
      findsOneWidget,
    );

    await _confirmBooking(tester);
    expect(fake.createdBookings, hasLength(1));
    expect(fake.createdBookings[0]['publication_id'], 'pub_l');
  });

  testWidgets('two valid meals count as two', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
        _pub('pub_l', 'LUNCH', [_soup]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _selectMealQty(tester, 'Breakfast', 1);
    await _selectMealQty(tester, 'Lunch', 2);

    expect(_cartSummary(tester), '3 items added');

    await _openReview(tester);
    expect(_reviewCardCount(tester), 2);
    expect(
      find.widgetWithText(FxPrimaryButton, 'Confirm 2 Bookings'),
      findsOneWidget,
    );

    await _confirmBooking(tester);
    expect(fake.createdBookings, hasLength(2));
  });

  testWidgets('the same meal on two dates counts as two combinations', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_t', 'BREAKFAST', [_srcDosa]),
      ],
    );
    await _openWithTwoDates(tester, fake);
    final tomorrow = _today().add(const Duration(days: 1));

    await _selectMealQty(tester, 'Breakfast', 1); // today
    await _tapDateChip(tester, _dateKey(tomorrow));
    await tester.pumpAndSettle();
    await _selectMealQty(tester, 'Breakfast', 1); // tomorrow

    expect(_cartSummary(tester), '2 items added');

    await _openReview(tester);
    expect(_reviewCardCount(tester), 2);
    expect(
      find.widgetWithText(FxPrimaryButton, 'Confirm 2 Bookings'),
      findsOneWidget,
    );

    await _confirmBooking(tester);
    expect(fake.createdBookings, hasLength(2));
  });

  testWidgets('reducing the last item to zero updates the cart count', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _selectBreakfastQty(tester, 1);
    expect(_cartSummary(tester), '1 item added');
    expect(_reviewOrderEnabled(tester), isTrue);

    final decrement = _mealControls(tester, 'Breakfast', Icons.remove_rounded);
    await tester.ensureVisible(decrement);
    await tester.pumpAndSettle();
    await tester.tap(decrement);
    await tester.pumpAndSettle();

    expect(_cartSummary(tester), '0 items added');
    expect(_reviewOrderEnabled(tester), isFalse);
  });

  testWidgets('cart count matches the review cards and the Confirm label', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_t', 'BREAKFAST', [_srcDosa]),
        _pub('pub_tl', 'LUNCH', [_srcSoup]),
      ],
    );
    await _openWithTwoDates(tester, fake);
    final tomorrow = _today().add(const Duration(days: 1));

    // Today: Breakfast ordered, Lunch toggled with nothing in it.
    await _selectMealQty(tester, 'Breakfast', 1);
    await _selectMealQty(tester, 'Lunch', 0);
    // Tomorrow: only an empty Lunch selection.
    await _tapDateChip(tester, _dateKey(tomorrow));
    await tester.pumpAndSettle();
    await _selectMealQty(tester, 'Lunch', 0);

    expect(_cartSummary(tester), '1 item added');

    await _openReview(tester);
    expect(_reviewCardCount(tester), 1);
    expect(
      find.widgetWithText(FxPrimaryButton, 'Confirm 1 Booking'),
      findsOneWidget,
    );

    await _confirmBooking(tester);
    expect(fake.createdBookings, hasLength(1));
    expect(fake.createdBookings[0]['publication_id'], 'pub_t');
    expect(fake.createdBookings[0]['item_quantities'], <String, int>{
      'pit_src_dosa': 1,
    });
  });

  // ---------------------------------------------------------------------
  // Stage 7.7 — empty review cards and delete-affects-the-wrong-card
  // ---------------------------------------------------------------------

  testWidgets('a meal published twice yields one review card and no ₹0.00', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_dinner_main', 'DINNER', [_gobi, _paneer]),
        _pub('pub_dinner_extra', 'DINNER', [_biryani]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // Stage 7.8B: both Dinner publications render in the one Dinner
    // section (2 + 1 items), so the stepper rows are picked explicitly
    // rather than through the single-item helper.
    await _tap(tester, find.text('Dinner'));
    final adds = find.descendant(
      of: find.byKey(const Key('meal_section_DINNER')),
      matching: find.byIcon(Icons.add_rounded),
    );
    expect(adds, findsNWidgets(3));
    await _tap(tester, adds.at(0));
    expect(_cartSummary(tester), '1 item added');

    await _openReview(tester);

    // Exactly one card for (today, DINNER) — never a second, empty one.
    expect(_reviewCardCount(tester), 1);
    expect(
      find.byKey(Key('review_card_${_dateKey(_today())}_DINNER')),
      findsOneWidget,
    );
    // The duplicate publication's item was never ordered, so it must not be
    // rendered as an empty row.
    expect(find.textContaining(' × '), findsOneWidget);
    expect(find.text('₹0.00'), findsNothing);
    expect(
      find.widgetWithText(FxPrimaryButton, 'Confirm 1 Booking'),
      findsOneWidget,
    );
  });

  testWidgets('deleting one date\'s Dinner card keeps the other date\'s', (
    tester,
  ) async {
    final today = _today();
    final tomorrow = today.add(const Duration(days: 1));
    final fake = _FakeFoodService()
      ..menusByDate = {
        _dateKey(today): [
          _pub('pub_d_today', 'DINNER', [_gobi]),
        ],
        _dateKey(tomorrow): [
          _pub('pub_d_tmr', 'DINNER', [_paneer]),
        ],
      };

    await _openWithTwoDates(tester, fake);
    await _selectMealQty(tester, 'Dinner', 1); // today
    await _tapDateChip(tester, _dateKey(tomorrow));
    await tester.pumpAndSettle();
    await _selectMealQty(tester, 'Dinner', 1); // tomorrow

    expect(_cartSummary(tester), '2 items added');
    await _openReview(tester);
    expect(_reviewCardCount(tester), 2);
    expect(
      find.byKey(Key('review_card_${_dateKey(today)}_DINNER')),
      findsOneWidget,
    );
    expect(
      find.byKey(Key('review_card_${_dateKey(tomorrow)}_DINNER')),
      findsOneWidget,
    );

    // Delete only today's Dinner card.
    await _tap(
      tester,
      find.byKey(Key('review_remove_${_dateKey(today)}_DINNER')),
    );

    expect(_reviewCardCount(tester), 1);
    expect(
      find.byKey(Key('review_card_${_dateKey(today)}_DINNER')),
      findsNothing,
    );
    expect(
      find.byKey(Key('review_card_${_dateKey(tomorrow)}_DINNER')),
      findsOneWidget,
    );
    expect(find.text('Paneer Kadai × 1'), findsOneWidget);
    expect(find.text('Gobi 65 × 1'), findsNothing);
    expect(
      find.widgetWithText(FxPrimaryButton, 'Confirm 1 Booking'),
      findsOneWidget,
    );
  });

  testWidgets('deleting Dinner leaves Breakfast and Lunch untouched', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
        _pub('pub_l', 'LUNCH', [_soup]),
        _pub('pub_d', 'DINNER', [_idli]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _selectMealQty(tester, 'Breakfast', 1);
    await _selectMealQty(tester, 'Lunch', 1);
    await _selectMealQty(tester, 'Dinner', 1);
    expect(_cartSummary(tester), '3 items added');

    await _openReview(tester);
    expect(_reviewCardCount(tester), 3);

    final todayKey = _dateKey(_today());
    await _tap(tester, find.byKey(Key('review_remove_${todayKey}_DINNER')));

    expect(_reviewCardCount(tester), 2);
    expect(
      find.byKey(Key('review_remove_${todayKey}_BREAKFAST')),
      findsOneWidget,
    );
    expect(find.byKey(Key('review_remove_${todayKey}_LUNCH')), findsOneWidget);
    expect(find.byKey(Key('review_remove_${todayKey}_DINNER')), findsNothing);
    expect(find.text('Masala Dosa × 1'), findsOneWidget);
    expect(find.text('Tomato Soup × 1'), findsOneWidget);
    expect(find.text('Idli × 1'), findsNothing);
    // ₹25.50 breakfast + ₹20.00 lunch.
    expect(
      tester.widget<Text>(find.byKey(const Key('review_total'))).data,
      '₹45.50',
    );
    expect(
      find.widgetWithText(FxPrimaryButton, 'Confirm 2 Bookings'),
      findsOneWidget,
    );
  });

  testWidgets('removing the last item of a meal removes its review card', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
        _pub('pub_l', 'LUNCH', [_soup]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _selectMealQty(tester, 'Breakfast', 1);
    await _selectMealQty(tester, 'Lunch', 1);
    expect(_cartSummary(tester), '2 items added');

    // Drop the last Breakfast item back to zero on the menu screen.
    final decrement = _mealControls(tester, 'Breakfast', Icons.remove_rounded);
    await tester.ensureVisible(decrement);
    await tester.pumpAndSettle();
    await tester.tap(decrement);
    await tester.pumpAndSettle();

    expect(_cartSummary(tester), '1 item added');
    await _openReview(tester);
    expect(_reviewCardCount(tester), 1);
    expect(
      find.byKey(Key('review_card_${_dateKey(_today())}_BREAKFAST')),
      findsNothing,
    );
    expect(
      find.byKey(Key('review_card_${_dateKey(_today())}_LUNCH')),
      findsOneWidget,
    );
    expect(find.text('Masala Dosa × 1'), findsNothing);
    expect(find.text('Tomato Soup × 1'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('review_total'))).data,
      '₹20.00',
    );
  });

  testWidgets('cart counts and totals recalculate after a card is deleted', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
        _pub('pub_l', 'LUNCH', [_soup]),
        _pub('pub_d', 'DINNER', [_idli]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _selectMealQty(tester, 'Breakfast', 1);
    await _selectMealQty(tester, 'Dinner', 1);
    expect(_cartSummary(tester), '2 items added');

    await _openReview(tester);
    expect(_reviewCardCount(tester), 2);
    expect(
      tester.widget<Text>(find.byKey(const Key('review_total'))).data,
      '₹55.50',
    );

    await _tap(
      tester,
      find.byKey(Key('review_remove_${_dateKey(_today())}_DINNER')),
    );
    expect(_reviewCardCount(tester), 1);
    expect(
      tester.widget<Text>(find.byKey(const Key('review_total'))).data,
      '₹25.50',
    );
    expect(find.text('Estimated total ₹25.50'), findsOneWidget);
    expect(find.text('1 meal · 1 item'), findsOneWidget);
    expect(
      find.widgetWithText(FxPrimaryButton, 'Confirm 1 Booking'),
      findsOneWidget,
    );

    await _closeSheet(tester);
    expect(_cartSummary(tester), '1 item added');
    expect(_reviewOrderEnabled(tester), isTrue);
  });

  testWidgets('the same meal on two dates keeps its own items and keys', (
    tester,
  ) async {
    final today = _today();
    final tomorrow = today.add(const Duration(days: 1));
    final fake = _FakeFoodService()
      ..menusByDate = {
        _dateKey(today): [
          _pub('pub_b_t', 'BREAKFAST', [_srcDosa]),
        ],
        _dateKey(tomorrow): [
          _pub('pub_b_m', 'BREAKFAST', [_dstDosa]),
        ],
      };

    await _openWithTwoDates(tester, fake);
    await _selectMealQty(tester, 'Breakfast', 1); // today
    await _tapDateChip(tester, _dateKey(tomorrow));
    await tester.pumpAndSettle();
    await _selectMealQty(tester, 'Breakfast', 1); // tomorrow

    await _openReview(tester);
    expect(_reviewCardCount(tester), 2);
    expect(
      find.byKey(Key('review_card_${_dateKey(today)}_BREAKFAST')),
      findsOneWidget,
    );
    expect(
      find.byKey(Key('review_card_${_dateKey(tomorrow)}_BREAKFAST')),
      findsOneWidget,
    );
    expect(find.text('Masala Dosa × 1'), findsNWidgets(2));
    expect(
      tester.widget<Text>(find.byKey(const Key('review_total'))).data,
      '₹55.50',
    );

    // Delete today's Breakfast: tomorrow's keeps its own item and subtotal.
    await _tap(
      tester,
      find.byKey(Key('review_remove_${_dateKey(today)}_BREAKFAST')),
    );
    expect(_reviewCardCount(tester), 1);
    expect(
      tester.widget<Text>(find.byKey(const Key('review_total'))).data,
      '₹30.00',
    );
    expect(
      find.byKey(Key('review_card_${_dateKey(tomorrow)}_BREAKFAST')),
      findsOneWidget,
    );
    // Tomorrow still holds its own Masala Dosa selection.
    expect(find.text('Masala Dosa × 1'), findsOneWidget);

    await _closeSheet(tester);
    expect(_cartSummary(tester), '1 item added');
  });

  // ---------------------------------------------------------------------
  // Stage 7.8B — multiple publications per meal slot
  // ---------------------------------------------------------------------

  Finder dinnerAdds() => find.descendant(
    of: find.byKey(const Key('meal_section_DINNER')),
    matching: find.byIcon(Icons.add_rounded),
  );

  String qtyOf(WidgetTester tester, String itemId) =>
      tester.widget<Text>(find.byKey(Key('food_booking_qty_$itemId'))).data!;

  _FakeFoodService twoDinnerPubs() => _FakeFoodService(
    menus: [
      _pub('pub_dinner_a', 'DINNER', [_gobi, _paneer]),
      _pub('pub_dinner_b', 'DINNER', [_biryani, _dal]),
    ],
  );

  testWidgets('two Dinner publications display all four items in one section', (
    tester,
  ) async {
    _setLargeViewport(tester);
    final fake = twoDinnerPubs();
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    expect(find.text('Gobi 65'), findsOneWidget);
    expect(find.text('Paneer Kadai'), findsOneWidget);
    expect(find.text('Veg Biryani'), findsOneWidget);
    expect(find.text('Dal Tadka'), findsOneWidget);
    // One Dinner section whose count spans both publications.
    expect(find.text('4 items'), findsOneWidget);
    expect(dinnerAdds(), findsNWidgets(4));
    // Still exactly the three meal sections.
    expect(find.text('Breakfast'), findsOneWidget);
    expect(find.text('Lunch'), findsOneWidget);
    expect(find.text('Dinner'), findsOneWidget);
  });

  testWidgets('quantities are independent across the two publications', (
    tester,
  ) async {
    _setLargeViewport(tester);
    final fake = twoDinnerPubs();
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _tap(tester, dinnerAdds().at(0)); // Gobi (pub A) x1
    await _tap(tester, dinnerAdds().at(0)); // Gobi x2
    await _tap(tester, dinnerAdds().at(2)); // Biryani (pub B) x1
    await _tap(tester, dinnerAdds().at(2)); // Biryani x2
    await _tap(tester, dinnerAdds().at(2)); // Biryani x3

    expect(qtyOf(tester, 'pit_gobi'), '2');
    expect(qtyOf(tester, 'pit_biryani'), '3');
    // Items never touched show their Add control instead of a quantity.
    expect(find.byKey(const Key('food_booking_qty_pit_paneer')), findsNothing);
    expect(find.byKey(const Key('food_booking_qty_pit_dal')), findsNothing);
    expect(_cartSummary(tester), '5 items added');
  });

  testWidgets(
    'one review card holds items from both publications with the combined '
    'total and a publication-count Confirm label',
    (tester) async {
      _setLargeViewport(tester);
      final fake = twoDinnerPubs();
      await tester.pumpWidget(
        _wrap(FoodBookingBuilderScreen(foodService: fake)),
      );
      await tester.pumpAndSettle();

      await _tap(tester, dinnerAdds().at(0)); // Gobi x1 (pub A)
      await _tap(tester, dinnerAdds().at(0)); // Gobi x2
      await _tap(tester, dinnerAdds().at(2)); // Biryani x1 (pub B)

      await _openReview(tester);
      expect(_reviewCardCount(tester), 1);
      expect(
        find.byKey(Key('review_card_${_dateKey(_today())}_DINNER')),
        findsOneWidget,
      );
      expect(find.text('Gobi 65 × 2'), findsOneWidget);
      expect(find.text('Veg Biryani × 1'), findsOneWidget);
      expect(find.text('Paneer Kadai × 1'), findsNothing);
      expect(find.text('Dal Tadka × 1'), findsNothing);
      expect(find.text('₹0.00'), findsNothing);
      // 2 x 120 + 1 x 130.
      expect(
        tester.widget<Text>(find.byKey(const Key('review_total'))).data,
        '₹370.00',
      );
      // Two publication requests will be sent, not one booking.
      expect(
        find.widgetWithText(FxPrimaryButton, 'Confirm 2 Bookings'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'submission sends one POST per publication with only its own item ids',
    (tester) async {
      _setLargeViewport(tester);
      final fake = twoDinnerPubs();
      await tester.pumpWidget(
        _wrap(FoodBookingBuilderScreen(foodService: fake)),
      );
      await tester.pumpAndSettle();

      await _tap(tester, dinnerAdds().at(0)); // Gobi x1 (pub A)
      await _tap(tester, dinnerAdds().at(2)); // Biryani x1 (pub B)
      await _tap(tester, dinnerAdds().at(2)); // Biryani x2
      await _tap(tester, dinnerAdds().at(3)); // Dal x1 (pub B)

      await _openReview(tester);
      await _confirmBooking(tester);

      expect(fake.createdBookings, hasLength(2));
      expect(fake.createdBookings[0], <String, dynamic>{
        'publication_id': 'pub_dinner_a',
        'item_quantities': {'pit_gobi': 1},
      });
      expect(fake.createdBookings[1], <String, dynamic>{
        'publication_id': 'pub_dinner_b',
        'item_quantities': {'pit_biryani': 2, 'pit_dal': 1},
      });
      expect(find.text('2 meals booked successfully!'), findsOneWidget);

      await tester.tap(find.byKey(const Key('booking_done')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
        'Estimated total ₹0.00',
      );
    },
  );

  testWidgets(
    'partial failure retains only the failed publication\'s selections',
    (tester) async {
      _setLargeViewport(tester);
      final fake = twoDinnerPubs()
        ..bookingResults = {
          'pub_dinner_b': {'success': false, 'error': 'Kitchen closed'},
        };
      await tester.pumpWidget(
        _wrap(FoodBookingBuilderScreen(foodService: fake)),
      );
      await tester.pumpAndSettle();

      await _tap(tester, dinnerAdds().at(0)); // Gobi (pub A) succeeds
      await _tap(tester, dinnerAdds().at(2)); // Biryani (pub B) fails

      await _openReview(tester);
      await _confirmBooking(tester);

      expect(fake.createdBookings, hasLength(2));
      // Results identify each publication separately.
      expect(
        find.byKey(Key('booking_ok_${_dateKey(_today())}_DINNER_pub_dinner_a')),
        findsOneWidget,
      );
      expect(
        find.byKey(
          Key('booking_err_${_dateKey(_today())}_DINNER_pub_dinner_b'),
        ),
        findsOneWidget,
      );
      // The result cards name each publication by its own items and outcome.
      expect(find.textContaining('Dinner · Gobi 65'), findsOneWidget);
      expect(find.text('Booked'), findsOneWidget);
      expect(find.textContaining('Dinner · Veg Biryani'), findsOneWidget);
      expect(find.text('Kitchen closed'), findsOneWidget);
      expect(find.textContaining('1 of 2 booked'), findsOneWidget);

      await _closeSheet(tester);
      // Only the failed publication's Biryani remains selected.
      expect(
        tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
        'Estimated total ₹130.00',
      );
      await _openReview(tester);
      expect(_reviewCardCount(tester), 1);
      expect(find.text('Veg Biryani × 1'), findsOneWidget);
      expect(find.text('Gobi 65 × 1'), findsNothing);
    },
  );

  testWidgets('retry never resubmits an already-successful publication', (
    tester,
  ) async {
    _setLargeViewport(tester);
    final fake = twoDinnerPubs()
      ..bookingResults = {
        'pub_dinner_b': {'success': false, 'error': 'Kitchen closed'},
      };
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _tap(tester, dinnerAdds().at(0)); // Gobi (pub A)
    await _tap(tester, dinnerAdds().at(2)); // Biryani (pub B)

    await _openReview(tester);
    await _confirmBooking(tester);
    expect(fake.createdBookings, hasLength(2));

    await _closeSheet(tester);
    // Retry while pub B still fails: only pub B is sent again.
    await _openReview(tester);
    expect(
      find.widgetWithText(FxPrimaryButton, 'Confirm 1 Booking'),
      findsOneWidget,
    );
    await _confirmBooking(tester);
    expect(fake.createdBookings, hasLength(3));
    expect(fake.createdBookings[2], <String, dynamic>{
      'publication_id': 'pub_dinner_b',
      'item_quantities': {'pit_biryani': 1},
    });
    expect(find.textContaining('0 of 1 booked'), findsOneWidget);

    // Server recovers: the retained pub B selection books, still alone.
    fake.bookingResults = {};
    await _closeSheet(tester);
    await _openReview(tester);
    await _confirmBooking(tester);
    expect(fake.createdBookings, hasLength(4));
    expect(fake.createdBookings[3]['publication_id'], 'pub_dinner_b');
    expect(find.text('1 meal booked successfully!'), findsOneWidget);
  });

  testWidgets(
    'booking one Dinner publication does not block the other publication',
    (tester) async {
      _setLargeViewport(tester);
      final fake = twoDinnerPubs()
        ..bookingData = [
          _booking(
            _dateKey(_today()),
            'DINNER',
            'CONFIRMED',
            publicationId: 'pub_dinner_a',
          ),
        ];
      await tester.pumpWidget(
        _wrap(FoodBookingBuilderScreen(foodService: fake)),
      );
      await tester.pumpAndSettle();

      // A previous booking in pub A marks nothing: every Dinner item of both
      // publications keeps its normal Add control.
      expect(find.text('Already booked for this date'), findsNothing);
      expect(find.text('Booked'), findsNothing);
      expect(dinnerAdds(), findsNWidgets(4));

      // Biryani (pub B) can be ordered from its own card.
      final biryaniAdd = find.descendant(
        of: find.byKey(const Key('item_card_pit_biryani')),
        matching: find.byIcon(Icons.add_rounded),
      );
      await tester.ensureVisible(biryaniAdd);
      await tester.pumpAndSettle();
      await _tap(tester, biryaniAdd); // Biryani (pub B) x1
      expect(qtyOf(tester, 'pit_biryani'), '1');
      expect(_cartSummary(tester), '1 item added');

      await _openReview(tester);
      expect(_reviewCardCount(tester), 1);
      expect(find.text('Veg Biryani × 1'), findsOneWidget);
      expect(find.text('Gobi 65 × 1'), findsNothing);

      await _confirmBooking(tester);
      expect(fake.createdBookings, hasLength(1));
      expect(fake.createdBookings[0], <String, dynamic>{
        'publication_id': 'pub_dinner_b',
        'item_quantities': {'pit_biryani': 1},
      });
    },
  );

  testWidgets('multi-date and multi-meal selections stay independent', (
    tester,
  ) async {
    _setLargeViewport(tester);
    final today = _today();
    final tomorrow = today.add(const Duration(days: 1));
    final fake = _FakeFoodService()
      ..menusByDate = {
        _dateKey(today): [
          _pub('pub_dinner_a', 'DINNER', [_gobi]),
          _pub('pub_dinner_b', 'DINNER', [_biryani]),
          _pub('pub_l_today', 'LUNCH', [_soup]),
        ],
        _dateKey(tomorrow): [
          _pub('pub_dinner_tmr', 'DINNER', [_paneer]),
        ],
      };

    await _openWithTwoDates(tester, fake);

    // Today Dinner (both publications) x1 each, Lunch x1.
    await _tap(tester, dinnerAdds().at(0)); // Gobi
    await _tap(tester, dinnerAdds().at(1)); // Biryani
    await _selectMealQty(tester, 'Lunch', 1);
    // Tomorrow Dinner Paneer x2.
    await _tapDateChip(tester, _dateKey(tomorrow));
    await tester.pumpAndSettle();
    await _selectMealQty(tester, 'Dinner', 2);

    expect(_cartSummary(tester), '5 items added');

    await _openReview(tester);
    expect(_reviewCardCount(tester), 3);
    expect(find.text('Gobi 65 × 1'), findsOneWidget);
    expect(find.text('Veg Biryani × 1'), findsOneWidget);
    expect(find.text('Tomato Soup × 1'), findsOneWidget);
    expect(find.text('Paneer Kadai × 2'), findsOneWidget);
    // 120 + 130 + 20 + 2x150.
    expect(
      tester.widget<Text>(find.byKey(const Key('review_total'))).data,
      '₹570.00',
    );
    // 2 publications today-Dinner + 1 Lunch + 1 tomorrow-Dinner.
    expect(
      find.widgetWithText(FxPrimaryButton, 'Confirm 4 Bookings'),
      findsOneWidget,
    );

    // Deleting today's Lunch leaves both Dinners untouched.
    await _tap(
      tester,
      find.byKey(Key('review_remove_${_dateKey(today)}_LUNCH')),
    );
    expect(_reviewCardCount(tester), 2);
    expect(find.text('Tomato Soup × 1'), findsNothing);
    expect(find.text('Gobi 65 × 1'), findsOneWidget);
    expect(find.text('Veg Biryani × 1'), findsOneWidget);
    expect(find.text('Paneer Kadai × 2'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('review_total'))).data,
      '₹550.00',
    );
  });

  testWidgets('a duplicated item id across publications is counted once', (
    tester,
  ) async {
    _setLargeViewport(tester);
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_dinner_a', 'DINNER', [_gobi, _paneer]),
        _pub('pub_dinner_b', 'DINNER', [_gobi, _biryani]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // Same publication item id in both publications: rendered once.
    expect(find.text('Gobi 65'), findsOneWidget);
    await _tap(tester, dinnerAdds().at(0)); // the single Gobi row
    expect(_cartSummary(tester), '1 item added');

    await _openReview(tester);
    expect(_reviewCardCount(tester), 1);
    expect(find.text('Gobi 65 × 1'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('review_total'))).data,
      '₹120.00',
    );
  });

  // ---------------------------------------------------------------------
  // Web-parity item cards, results and box code
  // ---------------------------------------------------------------------

  testWidgets('item cards match the web layout', (tester) async {
    const withDescription = PublicationItem(
      id: 'pit_desc',
      menuItemId: 'mi_dosa',
      itemName: 'Masala Dosa',
      description: 'Crisp dosa with spiced potato filling',
      price: '₹25.50',
      isAvailable: true,
      dietaryType: 'VEG',
    );
    const nonVegItem = PublicationItem(
      id: 'pit_nv',
      menuItemId: 'mi_chicken',
      itemName: 'Chicken Curry',
      description: 'Home-style chicken curry',
      price: '₹90.00',
      isAvailable: true,
      dietaryType: 'NON_VEG',
    );
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [withDescription, nonVegItem]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // Veg is green and non-veg is red — web parity.
    expect(find.byKey(const Key('dietary_mark_pit_desc')), findsOneWidget);
    expect(find.byKey(const Key('dietary_mark_pit_nv')), findsOneWidget);
    expect(_dietaryBorderColor(tester, 'pit_desc'), const Color(0xFF16A34A));
    expect(_dietaryBorderColor(tester, 'pit_nv'), const Color(0xFFDC2626));
    // Name, description and price are on the card itself.
    expect(find.text('Crisp dosa with spiced potato filling'), findsOneWidget);
    expect(find.text('₹25.50'), findsOneWidget);
    expect(find.text('₹90.00'), findsOneWidget);
    // Web pattern: "Add" until the first unit is selected, then a stepper.
    expect(find.text('Add'), findsNWidgets(2));
    await _tap(tester, find.text('Add').first);
    expect(find.text('Add'), findsOneWidget);
    expect(find.byKey(const Key('food_booking_qty_pit_desc')), findsOneWidget);
    expect(find.byIcon(Icons.remove_rounded), findsOneWidget);
  });

  testWidgets('long item descriptions clamp to two lines and expand on tap', (
    tester,
  ) async {
    const longDescription =
        'Slow-cooked black lentils simmered overnight with tomato, ginger, '
        'garlic and a gentle blend of warming spices, finished with butter '
        'and cream and served hot with jeera rice or naan from the office '
        'kitchen.';
    const longItem = PublicationItem(
      id: 'pit_long',
      menuItemId: 'mi_dal',
      itemName: 'Dal Makhani',
      description: longDescription,
      price: '₹90.00',
      isAvailable: true,
      dietaryType: 'VEG',
    );
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_l', 'LUNCH', [longItem]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    final desc = find.text(longDescription);
    expect(desc, findsOneWidget);
    // Clamped to two lines with an ellipsis while collapsed.
    final collapsed = tester.widget<Text>(desc);
    expect(collapsed.maxLines, 2);
    expect(collapsed.overflow, TextOverflow.ellipsis);

    // Tapping the description reveals the full text.
    await _tap(tester, desc);
    final expanded = tester.widget<Text>(desc);
    expect(expanded.maxLines, isNull);
    expect(expanded.overflow, isNull);

    // Tapping again collapses it back.
    await _tap(tester, desc);
    expect(tester.widget<Text>(desc).maxLines, 2);
  });

  testWidgets('successful results show the booking meta and box code card', (
    tester,
  ) async {
    final fake =
        _FakeFoodService(
            menus: [
              _pub('pub_t', 'BREAKFAST', [_srcDosa]),
            ],
          )
          ..bookingResults = {
            'pub_t': {
              'success': true,
              'data': const FoodBooking(
                id: 'bk_12345678',
                status: 'CONFIRMED',
                totalAmount: '25.50',
                boxCode: 'AB12',
                items: [FoodBookingItem(itemName: 'Masala Dosa', quantity: 1)],
              ),
            },
          };
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _selectBreakfastQty(tester, 1);
    await _openReview(tester);
    await _confirmBooking(tester);

    expect(find.text('1 meal booked successfully!'), findsOneWidget);
    // Per-meal result card: booking id / status / total + items.
    expect(find.textContaining('Booking bk_12345'), findsOneWidget);
    expect(find.text('Masala Dosa × 1'), findsOneWidget);
    // Prominent box-code card (web `FoodBookingConfirm`).
    expect(find.text('Your box code:'), findsOneWidget);
    expect(find.byKey(const Key('booking_box_code')), findsOneWidget);
    // Web actions: no "Retry failed" on a full success, "Book more meals"
    // closes the page.
    expect(find.text('Retry failed'), findsNothing);
    expect(find.text('Book more meals'), findsOneWidget);
    await tester.tap(find.byKey(const Key('booking_done')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹0.00',
    );
  });

  testWidgets(
    'employee prepaid confirm redirects to payment, not confirmation',
    (tester) async {
      final fake =
          _FakeFoodService(
              menus: [
                _pub('pub_t', 'BREAKFAST', [_srcDosa]),
              ],
            )
            ..bookingResults = {
              'pub_t': {
                'success': true,
                'data': const FoodBooking(
                  id: 'bk_pay_1',
                  status: 'PENDING_PAYMENT',
                  payerType: 'EMPLOYEE',
                  totalAmount: '25.50',
                  boxCode: 'AB12',
                  items: [
                    FoodBookingItem(itemName: 'Masala Dosa', quantity: 1),
                  ],
                ),
              },
            };
      await tester.pumpWidget(
        _wrap(FoodBookingBuilderScreen(foodService: fake)),
      );
      await tester.pumpAndSettle();

      await _selectBreakfastQty(tester, 1);
      await _openReview(tester);
      await _confirmBooking(tester);

      // The employee goes straight to the payment page. The booking is not
      // presented as confirmed while payment is still pending.
      expect(find.byType(FoodPaymentScreen), findsOneWidget);
      expect(find.text('Pay ₹25.50'), findsOneWidget);
      expect(find.text('booked successfully!'), findsNothing);

      // Leaving payment shows the pending state rather than a success banner.
      await tester.tap(find.byKey(const Key('food_payment_back')));
      await tester.pumpAndSettle();

      expect(find.text('Payment required'), findsWidgets);
      expect(
        find.text('Complete payment to confirm your meal.'),
        findsOneWidget,
      );
      expect(find.text('booked successfully!'), findsNothing);
      expect(find.textContaining('bk_pay_1'), findsNothing);
      expect(find.byKey(const Key('booking_box_code')), findsNothing);
      expect(find.byKey(const Key('pay_booking_bk_pay_1')), findsOneWidget);

      // Returning to the builder keeps the unpaid cart intact so the employee
      // can change it or try the payment again.
      await tester.tap(find.byKey(const Key('booking_done')));
      await tester.pumpAndSettle();

      expect(_cartSummary(tester), '1 item added');
      expect(
        tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
        'Estimated total ₹25.50',
      );
    },
  );

  testWidgets('multiple prepaid meals open one combined payment', (
    tester,
  ) async {
    final breakfast = _pub('pub_b', 'BREAKFAST', [
      _dosa,
    ]).copyWith(vendorId: 'vendor_1');
    final lunch = _pub('pub_l', 'LUNCH', [
      _soup,
    ]).copyWith(vendorId: 'vendor_1');
    final fake = _FakeFoodService(menus: [breakfast, lunch])
      ..bookingResults = {
        'pub_b': {
          'success': true,
          'data': const FoodBooking(
            id: 'bk_group_1',
            vendorId: 'vendor_1',
            status: 'PENDING_PAYMENT',
            payerType: 'EMPLOYEE',
            totalAmount: '25.50',
            items: [FoodBookingItem(itemName: 'Masala Dosa', quantity: 1)],
          ),
        },
        'pub_l': {
          'success': true,
          'data': const FoodBooking(
            id: 'bk_group_2',
            vendorId: 'vendor_1',
            status: 'PENDING_PAYMENT',
            payerType: 'EMPLOYEE',
            totalAmount: '25.50',
            items: [FoodBookingItem(itemName: 'Tomato Soup', quantity: 1)],
          ),
        },
      };
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _selectMealQty(tester, 'Breakfast', 1);
    await _selectMealQty(tester, 'Lunch', 1);
    await _openReview(tester);
    await _confirmBooking(tester);

    expect(find.byType(FoodGroupPaymentScreen), findsOneWidget);
    expect(find.byType(FoodPaymentScreen), findsNothing);
    expect(find.text('2 meals · one payment'), findsOneWidget);
    expect(find.text('Pay ₹51.00'), findsOneWidget);
  });

  testWidgets('company-paid result explains that no payment is needed', (
    tester,
  ) async {
    final fake =
        _FakeFoodService(
            menus: [
              _pub('pub_t', 'BREAKFAST', [_srcDosa]),
            ],
          )
          ..bookingResults = {
            'pub_t': {
              'success': true,
              'data': const FoodBooking(
                id: 'bk_company_1',
                status: 'CONFIRMED',
                payerType: 'COMPANY',
                totalAmount: '25.50',
                items: [FoodBookingItem(itemName: 'Masala Dosa', quantity: 1)],
              ),
            },
          };
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _selectBreakfastQty(tester, 1);
    await _openReview(tester);
    await _confirmBooking(tester);

    expect(find.text('Your company pays for these meals.'), findsOneWidget);
    expect(find.text('Paid by company'), findsOneWidget);
    expect(find.byKey(const Key('pay_booking_bk_company_1')), findsNothing);
    expect(
      find.byKey(const Key('pay_section_booking_bk_company_1')),
      findsNothing,
    );
  });

  testWidgets('Retry failed re-submits only the failed meal', (tester) async {
    final fake =
        _FakeFoodService(
            menus: [
              _pub('pub_t', 'BREAKFAST', [_srcDosa]),
            ],
          )
          ..bookingResults = {
            'pub_t': {'success': false, 'error': 'Kitchen closed'},
          };
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    await _selectBreakfastQty(tester, 1);
    await _openReview(tester);
    await _confirmBooking(tester);

    expect(fake.createdBookings, hasLength(1));
    expect(find.text('Kitchen closed'), findsOneWidget);
    expect(find.text('0 of 1 booked'), findsOneWidget);
    // Web actions: both Retry failed and Book more meals.
    expect(find.text('Retry failed'), findsOneWidget);
    expect(find.text('Book more meals'), findsOneWidget);

    // The server recovers — Retry failed re-submits the same publication.
    fake.bookingResults = {};
    await _tap(tester, find.text('Retry failed'));
    expect(fake.createdBookings, hasLength(2));
    expect(fake.createdBookings[1]['publication_id'], 'pub_t');
    expect(find.text('1 meal booked successfully!'), findsOneWidget);
    expect(find.text('Retry failed'), findsNothing);
  });

  testWidgets('a week-long order keeps the cart bar compact and its label '
      'inside the button', (tester) async {
    // A narrow phone-like surface, where the bar is most at risk.
    tester.view.physicalSize = const Size(390, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
        _pub('pub_l', 'LUNCH', [_idli]),
        _pub('pub_d', 'DINNER', [_soup]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // Build a full-week order: every date × every meal (21 combinations).
    for (var i = 0; i < 7; i++) {
      await _selectDateInPicker(tester, _today().add(Duration(days: i)));
      await _selectMealQty(tester, 'Breakfast', 1);
      await _selectMealQty(tester, 'Lunch', 1);
      await _selectMealQty(tester, 'Dinner', 1);
    }
    expect(_cartSummary(tester), '21 items added');

    // The bar stays a single compact row — no date · meal breakdown here
    // (that lives on the Review Order page).
    expect(find.byKey(const Key('cart_chips')), findsNothing);
    expect(
      tester.getSize(find.byKey(const Key('cart_bar'))).height,
      lessThanOrEqualTo(100),
    );

    // The estimated total is always readable — scaled, never clipped.
    expect(
      tester.widget<Text>(find.byKey(const Key('summary_total'))).data,
      'Estimated total ₹528.50',
    );

    // The Review Order label and its arrow stay inside the button pill.
    final buttonRect = tester.getRect(find.byKey(const Key('review_order')));
    final labelRect = tester.getRect(find.text('Review Order'));
    final arrowRect = tester.getRect(find.byIcon(Icons.arrow_forward_rounded));
    for (final part in [labelRect, arrowRect]) {
      expect(buttonRect.left, lessThanOrEqualTo(part.left));
      expect(buttonRect.right, greaterThanOrEqualTo(part.right));
      expect(buttonRect.top, lessThanOrEqualTo(part.top));
      expect(buttonRect.bottom, greaterThanOrEqualTo(part.bottom));
    }
  });

  testWidgets('a review card can drop a single item and keep the rest', (
    tester,
  ) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa, _idli]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // Two items in one meal: Masala Dosa ×1 and Idli ×1.
    await _selectMealQty(tester, 'Breakfast', 1);
    await _tap(
      tester,
      find
          .descendant(
            of: find.byKey(const Key('meal_section_BREAKFAST')),
            matching: find.byIcon(Icons.add_rounded),
          )
          .at(1),
    );
    await _openReview(tester);
    expect(find.text('Masala Dosa × 1'), findsOneWidget);
    expect(find.text('Idli × 1'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('review_total'))).data,
      '₹55.50',
    );

    // Drop just the Idli line — the Dosa and the card stay.
    await _tap(
      tester,
      find.byKey(
        Key('review_item_remove_${_dateKey(_today())}_BREAKFAST_pit_2'),
      ),
    );
    expect(find.text('Idli × 1'), findsNothing);
    expect(find.text('Masala Dosa × 1'), findsOneWidget);
    expect(_reviewCardCount(tester), 1);
    expect(
      tester.widget<Text>(find.byKey(const Key('review_total'))).data,
      '₹25.50',
    );

    // Dropping the last item takes the empty card with it.
    await _tap(
      tester,
      find.byKey(
        Key('review_item_remove_${_dateKey(_today())}_BREAKFAST_pit_1'),
      ),
    );
    expect(_reviewCardCount(tester), 0);
    expect(
      tester.widget<Text>(find.byKey(const Key('review_total'))).data,
      '₹0.00',
    );
  });

  testWidgets('a review item quantity can be typed and nudged', (tester) async {
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // Dosa ×3 on the order page (3 × ₹25.50 = ₹76.50).
    await _selectMealQty(tester, 'Breakfast', 3);
    await _openReview(tester);
    expect(find.text('Masala Dosa × 3'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('review_total'))).data,
      '₹76.50',
    );

    // Type the exact quantity: 3 → 2, no stepping required.
    await _tap(
      tester,
      find.byKey(Key('review_item_edit_${_dateKey(_today())}_BREAKFAST_pit_1')),
    );
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('edit_qty_field')),
        matching: find.byType(TextField),
      ),
      '2',
    );
    await tester.tap(find.byKey(const Key('edit_qty_confirm')));
    await tester.pumpAndSettle();
    expect(find.text('Masala Dosa × 2'), findsOneWidget);
    expect(find.text('Masala Dosa × 3'), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const Key('review_total'))).data,
      '₹51.00',
    );

    // Nudge with the stepper: + then −.
    await _tap(
      tester,
      find.byKey(Key('review_item_plus_${_dateKey(_today())}_BREAKFAST_pit_1')),
    );
    expect(find.text('Masala Dosa × 3'), findsOneWidget);
    await _tap(
      tester,
      find.byKey(
        Key('review_item_minus_${_dateKey(_today())}_BREAKFAST_pit_1'),
      ),
    );
    expect(find.text('Masala Dosa × 2'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('review_total'))).data,
      '₹51.00',
    );

    // The stepper matches the order page: [−] qty [+] …
    await _tap(
      tester,
      find.byKey(
        Key('review_item_minus_${_dateKey(_today())}_BREAKFAST_pit_1'),
      ),
    );
    expect(find.text('Masala Dosa × 1'), findsOneWidget);

    // …and stepping one below a single unit removes the line, exactly
    // like clearing the item on the order page.
    await _tap(
      tester,
      find.byKey(
        Key('review_item_minus_${_dateKey(_today())}_BREAKFAST_pit_1'),
      ),
    );
    expect(find.text('Masala Dosa × 1'), findsNothing);
    expect(_reviewCardCount(tester), 0);
    expect(
      tester.widget<Text>(find.byKey(const Key('review_total'))).data,
      '₹0.00',
    );
  });

  testWidgets('each meal heading shows its delivery window timing', (
    tester,
  ) async {
    final fake =
        _FakeFoodService(
            menus: [
              _pub('pub_b', 'BREAKFAST', [_dosa]),
            ],
          )
          ..windows = const [
            ActiveDeliveryWindow(
              officeId: 'OFF1',
              mealType: 'BREAKFAST',
              windowStart: '08:00:00',
              windowEnd: '09:30:00',
            ),
            ActiveDeliveryWindow(
              officeId: 'OFF1',
              mealType: 'LUNCH',
              windowStart: '2026-01-01T12:30:00',
              windowEnd: '2026-01-01T14:00:00',
            ),
            ActiveDeliveryWindow(
              officeId: 'OFF1',
              mealType: 'DINNER',
              windowStart: '19:30',
              windowEnd: '20:30',
            ),
          ];
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    // All three meal headings carry their delivery window timing.
    expect(find.text('Delivery 8:00 AM – 9:30 AM'), findsOneWidget);
    expect(find.text('Delivery 12:30 PM – 2:00 PM'), findsOneWidget);
    expect(find.text('Delivery 7:30 PM – 8:30 PM'), findsOneWidget);
  });

  testWidgets('veg is green, non-veg is red, unknown shows no indicator', (
    tester,
  ) async {
    _setLargeViewport(tester);
    const plainRice = PublicationItem(
      id: 'pit_plain',
      itemName: 'Plain Rice',
      price: '₹10.00',
      isAvailable: true,
    );
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_dinner_diet', 'DINNER', [
          _gobi,
          _chicken,
          _mystery,
          plainRice,
        ]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    expect(_dietaryBorderColor(tester, 'pit_gobi'), const Color(0xFF16A34A));
    expect(_dietaryDotColor(tester, 'pit_gobi'), const Color(0xFF16A34A));
    expect(_dietaryBorderColor(tester, 'pit_chicken'), const Color(0xFFDC2626));
    expect(_dietaryDotColor(tester, 'pit_chicken'), const Color(0xFFDC2626));
    expect(find.byKey(const Key('dietary_mark_pit_mystery')), findsNothing);
    expect(find.byKey(const Key('dietary_mark_pit_plain')), findsNothing);
  });

  testWidgets('dietary aliases classify as veg / non-veg', (tester) async {
    _setLargeViewport(tester);
    const aliasVeg = PublicationItem(
      id: 'pit_alias_veg',
      itemName: 'Alias Veg Dish',
      price: '₹10.00',
      isAvailable: true,
      dietaryType: 'VEGETARIAN',
    );
    const aliasNonVeg = PublicationItem(
      id: 'pit_alias_nv',
      itemName: 'Alias NonVeg Dish',
      price: '₹10.00',
      isAvailable: true,
      dietaryType: 'NON-VEG',
    );
    final fake = _FakeFoodService(
      menus: [
        _pub('pub_dinner_alias', 'DINNER', [aliasVeg, aliasNonVeg]),
      ],
    );
    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    expect(
      _dietaryBorderColor(tester, 'pit_alias_veg'),
      const Color(0xFF16A34A),
    );
    expect(
      _dietaryBorderColor(tester, 'pit_alias_nv'),
      const Color(0xFFDC2626),
    );
  });

  testWidgets('session expiry error view works without an AuthProvider', (
    tester,
  ) async {
    final fake = _FakeFoodService()
      ..error = AppErrorMessages.sessionExpired;

    await tester.pumpWidget(_wrap(FoodBookingBuilderScreen(foodService: fake)));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Please log in again'), findsOneWidget);
    expect(find.text(AppErrorMessages.sessionExpired), findsOneWidget);
    expect(find.text('Log in again'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('tenant key change rebuilds the builder with a fresh cart', (
    tester,
  ) async {
    _setLargeViewport(tester);
    final firstTenant = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_dosa]),
      ],
    );
    final secondTenant = _FakeFoodService(
      menus: [
        _pub('pub_b', 'BREAKFAST', [_idli]),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: _TenantFoodHarness(
          services: {'T1': firstTenant, 'T2': secondTenant},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Masala Dosa'), findsOneWidget);
    expect(firstTenant.fetchCalls, 1);
    expect(secondTenant.fetchCalls, 0);

    await _selectMealQty(tester, 'Breakfast', 1);
    expect(_cartSummary(tester), '1 item added');

    await tester.tap(find.byKey(const Key('switch_tenant')));
    await tester.pumpAndSettle();

    expect(secondTenant.fetchCalls, 1);
    expect(find.text('Idli'), findsOneWidget);
    expect(find.text('Masala Dosa'), findsNothing);
    expect(find.byKey(const Key('food_booking_qty_pit_1')), findsNothing);
    expect(_cartSummary(tester), '0 items added');
    expect(_reviewOrderEnabled(tester), isFalse);
  });
}

class _TenantFoodHarness extends StatefulWidget {
  const _TenantFoodHarness({required this.services});

  final Map<String, _FakeFoodService> services;

  @override
  State<_TenantFoodHarness> createState() => _TenantFoodHarnessState();
}

class _TenantFoodHarnessState extends State<_TenantFoodHarness> {
  String _tenant = 'T1';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          TextButton(
            key: const Key('switch_tenant'),
            onPressed: () => setState(() => _tenant = 'T2'),
            child: const Text('Switch tenant'),
          ),
          Expanded(
            child: FoodBookingBuilderScreen(
              key: ValueKey('food-$_tenant'),
              foodService: widget.services[_tenant],
            ),
          ),
        ],
      ),
    );
  }
}
