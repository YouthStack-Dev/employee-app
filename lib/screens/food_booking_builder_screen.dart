import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../constants/app_theme.dart';
import '../constants/error_messages.dart';
import '../models/food_booking_model.dart';
import '../providers/auth_provider.dart';
import '../models/food_config_model.dart';
import '../models/food_menu_model.dart';
import '../services/food_service.dart';
import '../widgets/food_ui.dart';
import '../widgets/fx_widgets.dart';
import '../widgets/skeletons.dart';
import 'food_bookings_screen.dart';
import 'food_group_payment_screen.dart';
import 'food_payment_screen.dart';

/// Multi-date, multi-meal booking builder (local selection only).
///
/// The employee browses one service date at a time (today … today+30), like
/// the web booking flow: touching a date switches to it and loads its
/// published menus. Meals/quantities are kept per date, so the order
/// accumulates across dates just by visiting them — selections survive
/// switching and are dropped only from the review page. Each date/meal keeps
/// its own publication id and its own publication item ids; ids are never
/// reused across dates.
///
/// Confirming the review submits one booking per selected publication
/// through [FoodService.createBooking] (one date + meal may span several
/// publications, shown as one section/card but booked separately); each
/// successful publication is cleared immediately so a retry after a
/// partial failure re-submits only what failed. Client-computed prices
/// are never sent — the server owns money.
class FoodBookingBuilderScreen extends StatefulWidget {
  const FoodBookingBuilderScreen({
    super.key,
    this.foodService,
    this.embedded = false,
  });

  /// Injectable for tests; defaults to the real [FoodService].
  final FoodService? foodService;

  /// True when hosted in the dashboard, whose navigation bar is already
  /// responsible for the bottom inset.
  final bool embedded;

  @override
  State<FoodBookingBuilderScreen> createState() =>
      _FoodBookingBuilderScreenState();
}

/// Everything the builder knows about a single service date: that date's
/// published menus, its load state, and the meal/item selections made for it.
class _DateSelection {
  List<MenuPublication> menus = [];

  /// A request for this date has completed (successfully or not).
  bool fetched = false;
  bool isLoading = false;
  String? error;

  /// Selected meal types for this date only.
  final Set<String> selectedMeals = <String>{};

  /// mealType → (publication item id → quantity) for this date only.
  final Map<String, Map<String, int>> quantities = <String, Map<String, int>>{};
}

/// Outcome of submitting one publication booking during review.
///
/// The API books one publication per request, so success/failure is tracked
/// per publication — never per (date, meal) alone. [itemNames] records the
/// ordered item names of that publication so the results view can tell two
/// publications of the same meal apart. [booking] is the server's created
/// booking (id, status, total, box code) when the submission succeeded.
class _SubmitOutcome {
  const _SubmitOutcome({
    required this.date,
    required this.meal,
    required this.publicationId,
    required this.ok,
    this.error,
    this.itemNames = '',
    this.booking,
  });

  final DateTime date;
  final String meal;
  final String publicationId;
  final bool ok;
  final String? error;
  final String itemNames;
  final FoodBooking? booking;

  _SubmitOutcome copyWith({
    DateTime? date,
    String? meal,
    String? publicationId,
    bool? ok,
    String? error,
    String? itemNames,
    FoodBooking? booking,
  }) {
    return _SubmitOutcome(
      date: date ?? this.date,
      meal: meal ?? this.meal,
      publicationId: publicationId ?? this.publicationId,
      ok: ok ?? this.ok,
      error: error ?? this.error,
      itemNames: itemNames ?? this.itemNames,
      booking: booking ?? this.booking,
    );
  }
}

class _FoodBookingBuilderScreenState extends State<FoodBookingBuilderScreen> {
  static const List<String> _mealOrder = ['BREAKFAST', 'LUNCH', 'DINNER'];

  /// Web "blue-600 → blue-700" button gradient (Fleet food theme).
  static const LinearGradient _blueGradient = LinearGradient(
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
    colors: [FoodColors.blue600, FoodColors.blue700],
  );

  static String _dateKey(DateTime date) =>
      DateFormat('yyyy-MM-dd').format(date);

  late final FoodService _foodService;

  /// Service dates visited so far, ascending, without duplicates — the
  /// dates whose cart items take part in review and submission.
  late final List<DateTime> _dates;

  /// The date whose menus are on screen right now; always one of [_dates].
  /// This is the only date card shown as selected (web parity).
  late DateTime _activeDate;

  /// Monday of the week currently shown in the date selector.
  late DateTime _weekStart;

  /// Per-date menus, load state and selections, keyed by `yyyy-MM-dd`.
  final Map<String, _DateSelection> _byDate = <String, _DateSelection>{};

  /// Already-booked (date, meal) keys for active bookings that carry no
  /// publication id, e.g. '2026-12-20|BREAKFAST'. Such legacy bookings block
  /// the whole meal. Only non-cancelled bookings (PENDING_PAYMENT or
  /// CONFIRMED) are treated as booked.
  final Set<String> _bookedKeys = <String>{};

  /// Already-booked (date, publication id) keys for active bookings that do
  /// carry a publication id, e.g. '2026-12-20|pub_42'. A booking for one
  /// publication of a meal never blocks another publication of that meal.
  final Set<String> _bookedPublicationKeys = <String>{};

  /// Items actually ordered in a CONFIRMED publication booking, keyed by
  /// `'date|publicationId'` → publication item id → ordered quantity. Only
  /// these items carry the "Booked" badge; the rest of the publication is
  /// merely no longer orderable (one active booking per publication).
  final Map<String, Map<String, int>> _bookedItemsByPublication =
      <String, Map<String, int>>{};

  /// Whether the booking status has been fetched at least once.
  bool _bookingsLoaded = false;

  /// Set when fetching booking status failed; the previously known
  /// booked keys are kept and no new bookings are assumed.
  String? _bookingsError;

  /// Item ids whose long description is currently expanded to full text.
  final Set<String> _expandedDescriptions = <String>{};

  /// Delivery windows per meal type ("8:00 AM – 9:30 AM"), shown with each
  /// meal heading so employees know when the meal reaches the desk.
  final Map<String, ActiveDeliveryWindow> _deliveryWindows =
      <String, ActiveDeliveryWindow>{};

  /// Whether the office-scoped delivery-window fallback was attempted.
  bool _windowsOfficeFallbackTried = false;

  @override
  void initState() {
    super.initState();
    _foodService = widget.foodService ?? FoodService();
    final now = DateTime.now();
    _dates = <DateTime>[DateTime(now.year, now.month, now.day)];
    _activeDate = _dates.first;
    _weekStart = _mondayOf(_activeDate);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _load(_activeDate);
      _loadBookings();
      _loadDeliveryWindows();
    });
  }

  /// Fetches the configured delivery windows so each meal heading can
  /// show when the meal is delivered. Failures are silent — the headings
  /// simply stay without timings.
  Future<void> _loadDeliveryWindows({String? officeId}) async {
    final result = await _foodService.fetchActiveDeliveryWindows(
      officeId: officeId,
    );
    if (!mounted || result['success'] != true) return;
    final data = result['data'];
    if (data is! List) return;
    final windows = <String, ActiveDeliveryWindow>{};
    for (final row in data.whereType<ActiveDeliveryWindow>()) {
      final meal = (row.mealType ?? '').trim().toUpperCase();
      if (meal.isNotEmpty) windows[meal] = row;
    }
    if (windows.isEmpty && _deliveryWindows.isNotEmpty) return;
    setState(
      () => _deliveryWindows
        ..clear()
        ..addAll(windows),
    );
  }

  /// Some deployments scope the effective windows by office: when the
  /// tenant-wide query comes back empty, retry once with the office of the
  /// loaded menus.
  void _retryDeliveryWindowsForOffice(Iterable<MenuPublication> menus) {
    if (_windowsOfficeFallbackTried || _deliveryWindows.isNotEmpty) return;
    for (final menu in menus) {
      final officeId = (menu.officeId ?? '').trim();
      if (officeId.isEmpty) continue;
      _windowsOfficeFallbackTried = true;
      _loadDeliveryWindows(officeId: officeId);
      return;
    }
  }

  String get _activeKey => _dateKey(_activeDate);

  /// Booking key for a (date key, meal type) pair.
  String _bookedKey(String dateKey, String mealType) =>
      '$dateKey|${mealType.toUpperCase()}';

  /// Whether [mealType] is already booked for the date with key
  /// [dateKey] by a booking that carries no publication id. Only CONFIRMED
  /// bookings count; unpaid PENDING_PAYMENT and CANCELLED bookings never block
  /// a new booking.
  bool _isBookedFor(String dateKey, String? mealType) {
    if (mealType == null || mealType.isEmpty) return false;
    return _bookedKeys.contains(_bookedKey(dateKey, mealType));
  }

  /// Whether [publication] itself is already booked for [dateKey] — either
  /// by a booking naming that publication, or by a legacy meal-level booking
  /// with no publication id.
  bool _isPublicationBooked(String dateKey, MenuPublication publication) {
    final mealType = (publication.mealType ?? '').toUpperCase();
    if (mealType.isNotEmpty && _isBookedFor(dateKey, mealType)) return true;
    final id = publication.id ?? '';
    if (id.isEmpty) return false;
    return _bookedPublicationKeys.contains('$dateKey|$id');
  }

  /// Whether [item] was actually ordered in the confirmed booking for
  /// [publication] on [dateKey]. A legacy meal-level booking (no publication
  /// id) cannot identify items, so it marks every item of the meal as booked;
  /// a publication-level booking with no item details falls back to treating
  /// the whole publication as booked.
  bool _isItemBooked(
    String dateKey,
    MenuPublication publication,
    PublicationItem item,
  ) {
    final mealType = (publication.mealType ?? '').toUpperCase();
    if (mealType.isNotEmpty && _isBookedFor(dateKey, mealType)) return true;
    final publicationId = publication.id ?? '';
    if (publicationId.isEmpty) return false;
    final publicationKey = '$dateKey|$publicationId';
    if (!_bookedPublicationKeys.contains(publicationKey)) return false;
    final bookedItems = _bookedItemsByPublication[publicationKey];
    if (bookedItems == null || bookedItems.isEmpty) return true;
    final itemId = item.id ?? '';
    return itemId.isNotEmpty && bookedItems.containsKey(itemId);
  }

  /// Quantity ordered for [item] in the confirmed booking, or null when it
  /// was not part of a booking or the quantity is unknown (legacy bookings).
  int? _bookedQuantityFor(
    String dateKey,
    MenuPublication publication,
    PublicationItem item,
  ) {
    final publicationId = publication.id ?? '';
    final itemId = item.id ?? '';
    if (publicationId.isEmpty || itemId.isEmpty) return null;
    return _bookedItemsByPublication['$dateKey|$publicationId']?[itemId];
  }

  /// Whether every publication of [mealType] on the date handled by [sel]
  /// is already booked, so the meal as a whole can no longer be ordered.
  /// A meal with no publications is never "fully booked" here.
  bool _isMealFullyBooked(String dateKey, String mealType, _DateSelection sel) {
    if (_isBookedFor(dateKey, mealType)) return true;
    final publications = _publicationsFor(sel, mealType);
    if (publications.isEmpty) return false;
    return publications.every((p) => _isPublicationBooked(dateKey, p));
  }

  /// Fetches the current employee's bookings once (or on force) and records the
  /// (date, meal) pairs that are confirmed. Unpaid bookings do not block the
  /// cart and are reused when the order is confirmed again.
  Future<void> _loadBookings({bool force = false}) async {
    if (!force && _bookingsLoaded) return;
    final result = await _foodService.fetchBookings();
    if (!mounted) return;
    if (result['success'] == true) {
      _bookingsLoaded = true;
      _bookingsError = null;
      final data = result['data'];
      final keys = <String>{};
      final publicationKeys = <String>{};
      final bookedItemsByPublication = <String, Map<String, int>>{};
      if (data is List) {
        for (final b in data.whereType<FoodBooking>()) {
          // Only a confirmed booking blocks re-ordering. A PENDING_PAYMENT
          // order is unpaid and must remain available to add to the cart.
          if (!b.isConfirmed) {
            continue;
          }
          final serviceDate = b.serviceDate;
          final mealType = b.mealType;
          if (serviceDate == null ||
              serviceDate.isEmpty ||
              mealType == null ||
              mealType.isEmpty) {
            continue;
          }
          final d = DateTime.tryParse(serviceDate);
          if (d == null) continue;
          final dateKey = _dateKey(d);
          final publicationId = b.publicationId ?? '';
          if (publicationId.isNotEmpty) {
            // Booked at publication granularity: this blocks only that
            // publication, never a sibling publication of the same meal.
            final publicationKey = '$dateKey|$publicationId';
            publicationKeys.add(publicationKey);
            // Record only the items actually ordered so the UI can mark
            // those items as Booked instead of every item in the menu.
            final bookedItems = <String, int>{};
            for (final item in b.items) {
              final itemId = item.publicationItemId ?? '';
              if (itemId.isEmpty) continue;
              final quantity = item.quantity;
              bookedItems[itemId] = quantity == null || quantity < 1
                  ? 1
                  : quantity;
            }
            bookedItemsByPublication[publicationKey] = bookedItems;
          } else {
            keys.add(_bookedKey(dateKey, mealType));
          }
        }
      }
      setState(() {
        _bookedKeys
          ..clear()
          ..addAll(keys);
        _bookedPublicationKeys
          ..clear()
          ..addAll(publicationKeys);
        _bookedItemsByPublication
          ..clear()
          ..addAll(bookedItemsByPublication);
      });
      _pruneBookedSelections();
    } else {
      // Keep any previously known booked keys; do not assume the
      // request succeeded or that nothing is booked.
      _bookingsLoaded = true;
      final fallback =
          result['error']?.toString() ??
          'Unable to load your food bookings. Please try again.';
      _bookingsError = await _foodService.resolveAccessAwareError(
        fallback,
        statusCode: result['statusCode'] as int?,
        errorCode: result['errorCode']?.toString(),
      );
    }
  }

  /// Drops selections that are already booked, so booked publications are
  /// never submitted. Pruning is per publication: quantities belonging to a
  /// booked publication are removed, while quantities of sibling
  /// publications of the same meal stay selected. A legacy meal-level
  /// booking (no publication id) still drops the whole meal.
  void _pruneBookedSelections() {
    for (final date in _dates) {
      final key = _dateKey(date);
      final sel = _byDate[key];
      if (sel == null) continue;
      for (final meal in List<String>.from(sel.selectedMeals)) {
        if (_isBookedFor(key, meal)) {
          sel.selectedMeals.remove(meal);
          sel.quantities.remove(meal);
          continue;
        }
        final publications = _publicationsFor(sel, meal);
        if (publications.isEmpty) continue;
        final perMeal = sel.quantities[meal];
        if (perMeal == null) continue;
        var changed = false;
        for (final publication in publications) {
          if (!_isPublicationBooked(key, publication)) continue;
          for (final item in publication.items) {
            final id = item.id ?? '';
            if (id.isEmpty) continue;
            if (perMeal.remove(id) != null) changed = true;
          }
        }
        if (changed && _orderedItemQuantities(sel, meal).isEmpty) {
          sel.selectedMeals.remove(meal);
          sel.quantities.remove(meal);
        }
      }
    }
  }

  /// Selection state of the active date (created on first mutation).
  _DateSelection get _sel =>
      _byDate.putIfAbsent(_activeKey, () => _DateSelection());

  /// Fetches the published menus for [date], caching the outcome so that
  /// switching between dates never issues a duplicate request. [force]
  /// re-fetches (retry / pull-to-refresh) even when a result is cached.
  Future<void> _load(DateTime date, {bool force = false}) async {
    final key = _dateKey(date);
    final sel = _byDate.putIfAbsent(key, () => _DateSelection());
    if (sel.isLoading) return;
    if (!force && sel.fetched) return;
    setState(() {
      sel.isLoading = true;
      sel.error = null;
    });
    final result = await _foodService.fetchPublishedMenus(serviceDate: key);
    if (!mounted) return;
    String? loadError;
    if (result['success'] != true) {
      final fallback =
          result['error']?.toString() ??
          'Unable to load menus. Please try again.';
      loadError = await _foodService.resolveAccessAwareError(
        fallback,
        statusCode: result['statusCode'] as int?,
        errorCode: result['errorCode']?.toString(),
      );
      if (!mounted) return;
    }
    setState(() {
      sel.isLoading = false;
      sel.fetched = true;
      if (result['success'] == true) {
        final data = result['data'];
        sel.menus = data is List
            ? data.whereType<MenuPublication>().toList()
            : <MenuPublication>[];
        sel.error = null;
      } else {
        sel.error = loadError ?? 'Unable to load menus. Please try again.';
      }
    });
    if (result['success'] == true) {
      _retryDeliveryWindowsForOffice(sel.menus);
    }
  }

  /// Today at midnight (the local booking-range start).
  DateTime get _today0 {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  /// Monday of [date]'s week.
  DateTime _mondayOf(DateTime date) {
    final d = DateTime(date.year, date.month, date.day);
    return d.subtract(Duration(days: d.weekday - 1));
  }

  /// The in-range dates of the currently displayed week, in order.
  List<DateTime> get _weekDates {
    final today = _today0;
    final last = today.add(const Duration(days: 30));
    return <DateTime>[
      for (var i = 0; i < 7; i++) _weekStart.add(Duration(days: i)),
    ].where((d) => !d.isBefore(today) && !d.isAfter(last)).toList();
  }

  bool get _canPrevWeek => _weekStart.isAfter(_mondayOf(_today0));

  bool get _canNextWeek => !_mondayOf(
    _today0.add(const Duration(days: 30)),
  ).isBefore(_weekStart.add(const Duration(days: 7)));

  void _shiftWeek(int direction) {
    final next = _weekStart.add(Duration(days: 7 * direction));
    if (direction < 0 && !_mondayOf(_today0).isBefore(next)) {
      // Clamp to today's week.
      setState(() => _weekStart = _mondayOf(_today0));
      return;
    }
    if (direction > 0 &&
        _weekStart
            .add(const Duration(days: 7))
            .isAfter(_mondayOf(_today0.add(const Duration(days: 30))))) {
      return;
    }
    setState(() => _weekStart = next);
  }

  /// Range label of the displayed week, e.g. 'Dec 20 – Dec 26'.
  String get _weekRangeLabel {
    final end = _weekStart.add(const Duration(days: 6));
    return '${DateFormat('MMM d').format(_weekStart)} – '
        '${DateFormat('MMM d').format(end)}';
  }

  /// Tapping a date card **switches to that date** — web `handleDateClick`:
  /// exactly one date (the viewed one) is highlighted at a time and its
  /// menus load. Items already picked for other dates stay in the cart, so
  /// a multi-date order is built just by visiting each date.
  Future<void> _onDateCardTap(DateTime date) async {
    final d = DateTime(date.year, date.month, date.day);
    if (_dateKey(d) == _activeKey) return;
    setState(() {
      _activeDate = d;
      // Keep the visited date in the ordering set so anything ordered for
      // it stays part of the cart, review and submission.
      if (!_dates.any((x) => _dateKey(x) == _dateKey(d))) {
        _dates
          ..add(d)
          ..sort();
      }
    });
    await _load(d);
  }

  String _titleCase(String? value) {
    final v = (value ?? '').trim().replaceAll('_', ' ').toLowerCase();
    if (v.isEmpty) return '';
    return v
        .split(' ')
        .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  String _labelFor(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));
    final d = DateTime(date.year, date.month, date.day);
    final formatted = DateFormat('EEE, d MMM').format(d);
    if (d == today) return 'Today · $formatted';
    if (d == tomorrow) return 'Tomorrow · $formatted';
    return formatted;
  }

  String get _dateLabel => _labelFor(_activeDate);

  bool _isAvailable(PublicationItem item) => item.isAvailable != false;

  /// Display price of an item. The API returns a human readable string that
  /// may carry a currency symbol or a thousands separator (`₹25.50`), so the
  /// numeric part is extracted before parsing. Unparseable prices are 0.
  double _priceOf(PublicationItem item) {
    final raw = (item.price ?? '').trim();
    if (raw.isEmpty) return 0;
    final numeric = raw.replaceAll(RegExp(r'[^0-9.]'), '');
    if (numeric.isEmpty) return 0;
    return double.tryParse(numeric) ?? 0;
  }

  String _money(double value) => value.toStringAsFixed(2);

  /// Vegetarian / non-vegetarian indicator colors.
  static const Color _vegColor = Color(0xFF16A34A);
  static const Color _nonVegColor = Color(0xFFDC2626);

  /// Returns null when the server gives no reliable veg/non-veg signal so the
  /// app never shows a misleading dietary mark.
  Color? _dietaryColor(String? dietaryType) {
    final normalized = (dietaryType ?? '').trim().toUpperCase().replaceAll(
      RegExp(r'[\s\-_]'),
      '',
    );
    if (normalized == 'VEG' || normalized == 'VEGETARIAN') return _vegColor;
    if (normalized == 'NONVEG') return _nonVegColor;
    return null;
  }

  Widget _dietaryMark(Key key, Color color, {bool topAligned = false}) {
    return Container(
      key: key,
      width: 14,
      height: 14,
      margin: EdgeInsets.only(top: topAligned ? 3 : 0),
      decoration: BoxDecoration(
        border: Border.all(color: color, width: 1.5),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Center(child: Icon(Icons.circle, size: 6, color: color)),
    );
  }

  int _mealIndex(String? mealType) {
    final i = _mealOrder.indexOf((mealType ?? '').toUpperCase());
    return i == -1 ? _mealOrder.length : i;
  }

  /// Deterministic publication order: meal slot first, then publication
  /// timestamp, then publication id. ([MenuPublication] carries no
  /// sortOrder of its own, so `publishedAt` is the ordering key where
  /// available.)
  int _comparePublications(MenuPublication a, MenuPublication b) {
    final byMeal = _mealIndex(a.mealType).compareTo(_mealIndex(b.mealType));
    if (byMeal != 0) return byMeal;
    final byPublished = (a.publishedAt ?? '').compareTo(b.publishedAt ?? '');
    if (byPublished != 0) return byPublished;
    return (a.id ?? '').compareTo(b.id ?? '');
  }

  /// Menus of [sel] ordered Breakfast → Lunch → Dinner for display/review,
  /// with publications of the same meal in [_comparePublications] order.
  List<MenuPublication> _orderedMenusOf(_DateSelection sel) {
    final list = [...sel.menus];
    list.sort(_comparePublications);
    return list;
  }

  /// **All** publications of [mealType] for [sel], in deterministic order.
  ///
  /// A service date may publish several rows for the same meal slot; every
  /// one of them belongs to that meal's single section, cart, review card
  /// and submission set.
  List<MenuPublication> _publicationsFor(_DateSelection sel, String mealType) {
    return _orderedMenusOf(sel)
        .where((menu) => (menu.mealType ?? '').toUpperCase() == mealType)
        .toList(growable: false);
  }

  int _qty(String mealType, String itemId) =>
      _sel.quantities[mealType]?[itemId] ?? 0;

  /// Total selected quantity across **all** selected dates.
  int get _totalQty {
    var sum = 0;
    for (final entry in _validCombos) {
      final sel = _byDate[_dateKey(entry.key)];
      if (sel == null) continue;
      sum += _orderedItemQuantities(
        sel,
        entry.value,
      ).values.fold<int>(0, (a, b) => a + b);
    }
    return sum;
  }

  /// Ordered (publication, item) lines for one (date, meal), across **all**
  /// publications of that meal, deduped by publication item id so a
  /// duplicated id is never counted or rendered twice. A line only exists
  /// if its publication really carries that item with quantity > 0.
  List<MapEntry<MenuPublication, PublicationItem>> _orderedLines(
    _DateSelection sel,
    String meal,
  ) {
    final perMeal = sel.quantities[meal];
    if (perMeal == null) {
      return const <MapEntry<MenuPublication, PublicationItem>>[];
    }
    final seen = <String>{};
    final lines = <MapEntry<MenuPublication, PublicationItem>>[];
    for (final publication in _publicationsFor(sel, meal)) {
      for (final item in publication.items) {
        final id = item.id ?? '';
        if (id.isEmpty || !seen.add(id)) continue;
        if ((perMeal[id] ?? 0) <= 0) continue;
        lines.add(MapEntry(publication, item));
      }
    }
    return lines;
  }

  /// Quantities of [meal] ordered on [sel], unioned across all publications
  /// of that meal, with zero, empty-id and orphaned (unknown item) entries
  /// dropped and duplicate item ids counted once.
  ///
  /// This is the single source of truth for "what is actually ordered" —
  /// an entry only exists if one of its publications really carries it.
  Map<String, int> _orderedItemQuantities(_DateSelection sel, String meal) {
    final perMeal = sel.quantities[meal];
    if (perMeal == null) return const <String, int>{};
    final ordered = <String, int>{};
    for (final line in _orderedLines(sel, meal)) {
      final id = line.value.id!;
      ordered[id] = perMeal[id] ?? 0;
    }
    return ordered;
  }

  /// Publications of [meal] carrying at least one ordered item — each one
  /// becomes exactly one booking request at submission time.
  List<MenuPublication> _bookablePublications(_DateSelection sel, String meal) {
    final perMeal = sel.quantities[meal];
    if (perMeal == null) return const <MenuPublication>[];
    return _publicationsFor(sel, meal)
        .where(
          (publication) => publication.items.any(
            (item) => (perMeal[item.id ?? ''] ?? 0) > 0,
          ),
        )
        .toList(growable: false);
  }

  /// Every (date, meal) combination that carries at least one ordered item.
  /// This is the single rule shared by the cart summary, the review page
  /// and submission, so their counts can never disagree.
  List<MapEntry<DateTime, String>> get _validCombos {
    final combos = <MapEntry<DateTime, String>>[];
    for (final date in _dates) {
      final sel = _byDate[_dateKey(date)];
      if (sel == null) continue;
      for (final meal in _mealOrder) {
        if (!sel.selectedMeals.contains(meal)) continue;
        if (_orderedItemQuantities(sel, meal).isEmpty) continue;
        combos.add(MapEntry(date, meal));
      }
    }
    return combos;
  }

  /// Number of valid date/meal combinations in the cart: only combinations
  /// with at least one item ordered, matching Review Order and submission.
  int get _selectedDateMealCombinations => _validCombos.length;

  /// Subtotal of one (date, meal) across all its publications, from the
  /// deduped ordered lines so duplicate item ids are priced once.
  double _comboSubtotal(_DateSelection sel, String meal) {
    var total = 0.0;
    for (final line in _orderedLines(sel, meal)) {
      final id = line.value.id ?? '';
      total += (sel.quantities[meal]?[id] ?? 0) * _priceOf(line.value);
    }
    return total;
  }

  /// Grand total across every selected date and meal.
  double get _grandTotal {
    var total = 0.0;
    for (final entry in _validCombos) {
      final sel = _byDate[_dateKey(entry.key)];
      if (sel == null) continue;
      total += _comboSubtotal(sel, entry.value);
    }
    return total;
  }

  /// Number of booking requests the Confirm action will send: one per
  /// publication carrying ordered items. This — not the (date, meal) count —
  /// is what the Confirm label must claim.
  int get _submissionCount {
    var count = 0;
    for (final entry in _validCombos) {
      final sel = _byDate[_dateKey(entry.key)];
      if (sel == null) continue;
      count += _bookablePublications(sel, entry.value).length;
    }
    return count;
  }

  void _increment(MenuPublication publication, PublicationItem item) {
    if (!_isAvailable(item)) return;
    final meal = (publication.mealType ?? '').toUpperCase();
    // Items are visible directly; adding one selects its meal. Items of an
    // already-booked publication can never be (re)added.
    if (_isPublicationBooked(_activeKey, publication)) return;
    final itemId = item.id ?? '';
    if (itemId.isEmpty) return;
    final sel = _sel;
    setState(() {
      sel.selectedMeals.add(meal);
      final perMeal = sel.quantities.putIfAbsent(meal, () => <String, int>{});
      final current = perMeal[itemId] ?? 0;
      if (current < 100) perMeal[itemId] = current + 1;
    });
  }

  void _decrement(MenuPublication publication, PublicationItem item) {
    final meal = (publication.mealType ?? '').toUpperCase();
    final itemId = item.id ?? '';
    final perMeal = _sel.quantities[meal];
    if (perMeal == null) return;
    final current = perMeal[itemId] ?? 0;
    if (current <= 0) return;
    setState(() {
      if (current == 1) {
        perMeal.remove(itemId);
      } else {
        perMeal[itemId] = current - 1;
      }
    });
  }

  void _onReviewTap() {
    if (_totalQty == 0) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: const Text('Select at least one item to review.'),
            backgroundColor: FxColors.primary,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
      return;
    }
    _showReview();
  }

  /// Clears every selected item quantity (dates themselves stay selected).
  void _clearAllSelections() {
    setState(() {
      for (final date in _dates) {
        final sel = _byDate[_dateKey(date)];
        if (sel == null) continue;
        sel.selectedMeals.clear();
        sel.quantities.clear();
      }
    });
  }

  /// The cart's clear action is destructive, so it asks for confirmation
  /// instead of wiping the selection with a single tap.
  Future<void> _confirmClearCart() async {
    if (_totalQty == 0) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Clear selection?', style: FxText.headlineSm()),
        content: Text(
          'Every selected meal and quantity will be removed. '
          'Your selected dates stay selected.',
          style: FxText.body(),
        ),
        actions: [
          TextButton(
            key: const Key('clear_cart_cancel'),
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('clear_cart_confirm'),
            style: TextButton.styleFrom(foregroundColor: FxColors.error),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) _clearAllSelections();
  }

  void _showReview() {
    // Single selected date keeps the Stage 3 keys; multiple dates use
    // date-scoped keys so every section is unambiguous.
    final scopedKeys = _dates.length > 1;
    // Page-local submission state: in flight, and the outcomes once done.
    var submitting = false;
    List<_SubmitOutcome>? outcomes;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (pageContext) => StatefulBuilder(
          builder: (pageContext, setPageState) {
            final results = outcomes;

            Future<void> payFor(
              _SubmitOutcome outcome, {
              bool continuePaymentQueue = true,
            }) async {
              final booking = outcome.booking;
              if (booking == null) return;
              final result = await _openPayment(booking);
              if (!pageContext.mounted || result == null) return;

              var updated = result.booking ?? booking;
              if (result.succeeded && updated.isPendingPayment) {
                // A succeeded MealFleet payment confirms the booking in the
                // same server operation. Reflect that immediately if the
                // follow-up booking refresh was temporarily unavailable.
                updated = updated.copyWith(status: 'CONFIRMED');
              }
              setPageState(() {
                outcomes = [
                  for (final current in outcomes ?? const <_SubmitOutcome>[])
                    if (current.publicationId == outcome.publicationId &&
                        current.booking?.id == booking.id)
                      current.copyWith(booking: updated)
                    else
                      current,
                ];
              });

              if (!result.succeeded || !continuePaymentQueue) return;
              final remaining = (outcomes ?? const <_SubmitOutcome>[])
                  .where((o) => o.ok && (o.booking?.requiresPayment ?? false))
                  .toList(growable: false);
              if (remaining.isNotEmpty && pageContext.mounted) {
                await payFor(remaining.first);
              }
            }

            Future<void> payForGroup(List<_SubmitOutcome> group) async {
              final bookings = [
                for (final outcome in group)
                  if (outcome.booking != null) outcome.booking!,
              ];
              if (bookings.length < 2) {
                if (group.isNotEmpty) await payFor(group.first);
                return;
              }
              final result = await _openGroupPayment(bookings);
              if (!pageContext.mounted || result == null) return;

              final updatedById = <String, FoodBooking>{
                for (final booking in result.bookings)
                  if ((booking.id ?? '').trim().isNotEmpty)
                    booking.id!.trim(): booking,
              };
              setPageState(() {
                outcomes = [
                  for (final current in outcomes ?? const <_SubmitOutcome>[])
                    if (current.booking?.id != null &&
                        updatedById.containsKey(current.booking!.id!.trim()))
                      current.copyWith(
                        booking:
                            result.succeeded &&
                                updatedById[current.booking!.id!.trim()]!
                                    .isPendingPayment
                            ? updatedById[current.booking!.id!.trim()]!
                                  .copyWith(status: 'CONFIRMED')
                            : updatedById[current.booking!.id!.trim()]!,
                      )
                    else
                      current,
                ];
              });
            }

            Future<void> payForUnpaid(List<_SubmitOutcome> unpaid) async {
              if (unpaid.isEmpty) return;
              final byVendor = <String, List<_SubmitOutcome>>{};
              for (final outcome in unpaid) {
                final vendorId = (outcome.booking?.vendorId ?? '').trim();
                final key = vendorId.isEmpty ? 'unknown' : vendorId;
                byVendor
                    .putIfAbsent(key, () => <_SubmitOutcome>[])
                    .add(outcome);
              }
              for (final group in byVendor.values) {
                if (!pageContext.mounted) return;
                final vendorId = (group.first.booking?.vendorId ?? '').trim();
                if (group.length > 1 && vendorId.isNotEmpty) {
                  await payForGroup(group);
                } else {
                  for (final outcome in group) {
                    if (!pageContext.mounted) return;
                    await payFor(outcome);
                  }
                }
              }
            }

            Future<void> submit() async {
              setPageState(() => submitting = true);
              final submitted = await _submitBookings();
              if (!pageContext.mounted) return;
              setPageState(() {
                outcomes = submitted;
                submitting = false;
              });

              // Employee-prepaid bookings are not confirmed yet: go straight
              // to payment. Multiple items from the same vendor share one
              // checkout instead of creating separate payments.
              final unpaid = submitted
                  .where((o) => o.ok && (o.booking?.requiresPayment ?? false))
                  .toList(growable: false);
              if (unpaid.isNotEmpty) {
                await payForUnpaid(unpaid);
              }
            }

            return Scaffold(
              backgroundColor: Colors.white,
              body: SafeArea(
                child: Column(
                  children: [
                    _reviewTopBar(pageContext),
                    Expanded(
                      child: results == null
                          ? _reviewPageContent(
                              pageContext,
                              setPageState,
                              scopedKeys: scopedKeys,
                              submitting: submitting,
                              onConfirm: submit,
                            )
                          : _bookingResultsView(
                              pageContext,
                              results,
                              submitting: submitting,
                              onRetryFailed: results.any((o) => !o.ok)
                                  ? submit
                                  : null,
                              onPay: payFor,
                              onPayAll: payForUnpaid,
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Opens payment for one just-created booking and returns the refreshed
  /// payment result. The builder's booked markers are refreshed afterwards.
  Future<FoodPaymentResult?> _openPayment(FoodBooking booking) async {
    final result = await Navigator.of(context).push<Object?>(
      MaterialPageRoute(
        builder: (_) =>
            FoodPaymentScreen(booking: booking, foodService: _foodService),
      ),
    );
    if (!mounted) return null;

    FoodPaymentResult? paymentResult;
    if (result is FoodPaymentResult) {
      paymentResult = result;
    } else if (result == true) {
      paymentResult = FoodPaymentResult(succeeded: true, booking: booking);
    }
    if (paymentResult?.succeeded == true) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: const Text('Payment successful'),
            backgroundColor: FoodColors.green600,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
    }
    await _loadBookings(force: true);
    return paymentResult;
  }

  /// Opens one combined payment for several pending bookings from the same
  /// vendor and returns the refreshed booking states.
  Future<FoodGroupPaymentResult?> _openGroupPayment(
    List<FoodBooking> bookings,
  ) async {
    final result = await Navigator.of(context).push<Object?>(
      MaterialPageRoute(
        builder: (_) => FoodGroupPaymentScreen(
          bookings: bookings,
          foodService: _foodService,
        ),
      ),
    );
    if (!mounted) return null;

    FoodGroupPaymentResult? paymentResult;
    if (result is FoodGroupPaymentResult) {
      paymentResult = result;
    }
    if (paymentResult?.succeeded == true) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: const Text('Payment successful — order confirmed'),
            backgroundColor: FoodColors.green600,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
    }
    await _loadBookings(force: true);
    return paymentResult;
  }

  /// Top action row of the dedicated Review Order page — web parity:
  /// a "Back to menu" action and the "Review your order" heading. The
  /// heading gets the full remaining width so it never truncates.
  Widget _reviewTopBar(BuildContext pageContext) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 16, 4),
      child: Row(
        children: [
          TextButton.icon(
            key: const Key('review_back_to_menu'),
            onPressed: () => Navigator.pop(pageContext),
            icon: const Icon(
              Icons.arrow_back_rounded,
              size: 16,
              color: FoodColors.slate700,
            ),
            label: const Text('Back to menu'),
            style: TextButton.styleFrom(
              foregroundColor: FoodColors.slate700,
              textStyle: FxText.titleSm(color: FoodColors.slate700),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Review your order',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: FxText.headlineSm(color: FoodColors.slate900),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  /// Removes one (date, meal) combination from the review selections.
  void _removeReviewCombo(
    DateTime date,
    String meal,
    StateSetter setPageState,
  ) {
    setState(() {
      final sel = _byDate[_dateKey(date)];
      if (sel == null) return;
      sel.selectedMeals.remove(meal);
      sel.quantities.remove(meal);
    });
    setPageState(() {});
  }

  /// Removes a single item from one (date, meal) selection — the rest of
  /// the card's items stay. When the last item goes, the card disappears
  /// with it.
  void _removeReviewItem(
    DateTime date,
    String meal,
    String itemId,
    StateSetter setPageState,
  ) {
    if (itemId.isEmpty) return;
    setState(() {
      final sel = _byDate[_dateKey(date)];
      if (sel == null) return;
      sel.quantities[meal]?.remove(itemId);
      if (_orderedItemQuantities(sel, meal).isEmpty) {
        sel.selectedMeals.remove(meal);
        sel.quantities.remove(meal);
      }
    });
    setPageState(() {});
  }

  /// Sets an item's exact quantity from the review page (1..100). A
  /// quantity of zero removes the line — so stepping one below a single
  /// unit deletes it, exactly like clearing it on the order page.
  void _setReviewItemQty(
    DateTime date,
    String meal,
    String itemId,
    int quantity,
    StateSetter setPageState,
  ) {
    if (itemId.isEmpty) return;
    if (quantity <= 0) {
      _removeReviewItem(date, meal, itemId, setPageState);
      return;
    }
    setState(() {
      final perMeal = _byDate[_dateKey(date)]?.quantities[meal];
      if (perMeal == null) return;
      perMeal[itemId] = quantity.clamp(1, 100);
    });
    setPageState(() {});
  }

  /// "Edit quantity" dialog for one review line — type the exact number
  /// (e.g. 10 → 2) instead of stepping all the way down.
  Future<void> _editReviewItemQty(
    DateTime date,
    String meal,
    String itemId,
    String itemName,
    int current,
    StateSetter setPageState,
  ) async {
    final updated = await showDialog<int>(
      context: context,
      builder: (dialogContext) =>
          _EditQuantityDialog(itemName: itemName, current: current),
    );
    if (updated != null && mounted) {
      _setReviewItemQty(date, meal, itemId, updated, setPageState);
    }
  }

  /// Compact [−] qty [+] control on the review page item rows — the same
  /// shape as the order page's stepper. Stepping below one removes the line.
  Widget _reviewStepper({
    required Key minusKey,
    required Key plusKey,
    required int qty,
    required VoidCallback onMinus,
    required VoidCallback onPlus,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _reviewStepButton(
          key: minusKey,
          icon: Icons.remove_rounded,
          enabled: true,
          onTap: onMinus,
        ),
        SizedBox(
          width: 26,
          child: Center(
            child: Text(
              '$qty',
              style: FxText.titleSm(color: FoodColors.slate900),
            ),
          ),
        ),
        _reviewStepButton(
          key: plusKey,
          icon: Icons.add_rounded,
          enabled: qty < 100,
          onTap: onPlus,
        ),
      ],
    );
  }

  /// One stepper square of the review page's [−] qty [+] control.
  Widget _reviewStepButton({
    required Key key,
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      borderRadius: BorderRadius.circular(8),
      onTap: enabled ? onTap : null,
      child: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: enabled ? FoodColors.blue600 : FoodColors.slate200,
          ),
        ),
        child: Icon(
          icon,
          size: 15,
          color: enabled ? FoodColors.blue700 : FoodColors.slate300,
        ),
      ),
    );
  }

  /// The pre-submission review page: one card per (date, meal) combination,
  /// the summary, the helper note, and the Confirm action.
  ///
  /// Cards are driven by [_validCombos] — never by raw publication rows —
  /// so a meal published twice for one date still yields exactly one card,
  /// and every card's delete action targets that one combination.
  Widget _reviewPageContent(
    BuildContext pageContext,
    StateSetter setPageState, {
    required bool scopedKeys,
    required bool submitting,
    required VoidCallback onConfirm,
  }) {
    final combos = <Widget>[];
    for (final entry in _validCombos) {
      final date = entry.key;
      final meal = entry.value;
      final dateKey = _dateKey(date);
      final sel = _byDate[dateKey];
      if (sel == null) continue;
      final publications = _publicationsFor(sel, meal);
      if (publications.isEmpty) continue;
      combos.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _reviewComboCard(
            date,
            dateKey,
            sel,
            publications,
            scopedKeys: scopedKeys,
            setPageState: setPageState,
          ),
        ),
      );
    }
    // The Confirm label counts publication requests, not (date, meal) cards.
    final n = _submissionCount;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            children: combos,
          ),
        ),
        Container(
          margin: const EdgeInsets.fromLTRB(20, 4, 20, 16),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: FoodColors.blue50.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: FoodColors.blue200),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '$_selectedDateMealCombinations '
                      '${_selectedDateMealCombinations == 1 ? 'meal' : 'meals'} · '
                      '$_totalQty ${_totalQty == 1 ? 'item' : 'items'}',
                      style: FxText.titleSm(color: FoodColors.slate900),
                    ),
                  ),
                  Text(
                    '₹${_money(_grandTotal)}',
                    key: const Key('review_total'),
                    style: FxText.title(color: FoodColors.slate900),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Estimated total ₹${_money(_grandTotal)}',
                style: FxText.bodySm(color: FoodColors.slate500),
              ),
              const SizedBox(height: 12),
              FxPrimaryButton(
                key: const Key('review_confirm'),
                label: n == 1 ? 'Confirm 1 Booking' : 'Confirm $n Bookings',
                loading: submitting,
                gradient: _blueGradient,
                boxShadow: const [],
                height: 52,
                radius: 14,
                onPressed: submitting || n == 0 ? null : onConfirm,
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// One review card for a (date, meal) combination.
  ///
  /// The card carries a stable key derived from its date and meal type, so
  /// the list can never confuse two combinations — including the same meal
  /// type on two different dates.
  Widget _reviewComboCard(
    DateTime date,
    String dateKey,
    _DateSelection sel,
    List<MenuPublication> publications, {
    required bool scopedKeys,
    required StateSetter setPageState,
  }) {
    final meal = (publications.first.mealType ?? '').toUpperCase();
    final mealLabel = _titleCase(publications.first.mealType);
    int qty(PublicationItem item) => sel.quantities[meal]?[item.id ?? ''] ?? 0;
    // Lines across every publication of this meal, deduped by item id —
    // exactly what [_validCombos] counted, so the card is never empty.
    final lines = _orderedLines(sel, meal);
    final items = lines.map((line) => line.value).toList(growable: false);
    return FxCard(
      key: Key('review_card_${dateKey}_$meal'),
      padding: const EdgeInsets.all(16),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: FoodColors.slate100),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _reviewPill(
                _labelFor(date),
                key: scopedKeys
                    ? Key('review_date_$dateKey')
                    : const Key('review_date'),
                background: FoodColors.blue50,
                color: FoodColors.blue700,
                icon: Icons.calendar_today_rounded,
              ),
              const SizedBox(width: 8),
              _reviewPill(
                mealLabel,
                background: FoodColors.indigo50,
                color: FoodColors.indigo700,
                icon: Icons.soup_kitchen_rounded,
              ),
              const Spacer(),
              IconButton(
                key: Key('review_remove_${dateKey}_$meal'),
                tooltip: 'Remove this meal',
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  size: 20,
                  color: FoodColors.slate400,
                ),
                onPressed: () => _removeReviewCombo(date, meal, setPageState),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  if (_dietaryColor(item.dietaryType) != null) ...[
                    _dietaryMark(
                      Key('dietary_mark_${item.id}'),
                      _dietaryColor(item.dietaryType)!,
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: GestureDetector(
                      key: Key(
                        'review_item_edit_${dateKey}_${meal}_${item.id ?? ''}',
                      ),
                      onTap: () => _editReviewItemQty(
                        date,
                        meal,
                        item.id ?? '',
                        item.itemName ?? 'Item',
                        qty(item),
                        setPageState,
                      ),
                      child: Text(
                        '${item.itemName ?? 'Item'} × ${qty(item)}',
                        style: FxText.body(color: FoodColors.slate800),
                      ),
                    ),
                  ),
                  _reviewStepper(
                    minusKey: Key(
                      'review_item_minus_${dateKey}_${meal}_${item.id ?? ''}',
                    ),
                    plusKey: Key(
                      'review_item_plus_${dateKey}_${meal}_${item.id ?? ''}',
                    ),
                    qty: qty(item),
                    onMinus: () => _setReviewItemQty(
                      date,
                      meal,
                      item.id ?? '',
                      qty(item) - 1,
                      setPageState,
                    ),
                    onPlus: () => _setReviewItemQty(
                      date,
                      meal,
                      item.id ?? '',
                      qty(item) + 1,
                      setPageState,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '₹${_money(qty(item) * _priceOf(item))}',
                    style: FxText.titleSm(color: FoodColors.slate900),
                  ),
                  // Per-item delete: a meal card holding several items can
                  // drop just one of them without losing the rest.
                  IconButton(
                    key: Key(
                      'review_item_remove_${dateKey}_${meal}_${item.id ?? ''}',
                    ),
                    tooltip: 'Remove item',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 30,
                      height: 30,
                    ),
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 15,
                      color: FoodColors.slate400,
                    ),
                    onPressed: () => _removeReviewItem(
                      date,
                      meal,
                      item.id ?? '',
                      setPageState,
                    ),
                  ),
                ],
              ),
            ),
          const Divider(height: 1, color: FoodColors.slate100),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text(
                'Subtotal ',
                style: FxText.bodySm(color: FoodColors.slate500),
              ),
              Text(
                '₹${_money(_comboSubtotal(sel, meal))}',
                key: scopedKeys
                    ? Key('review_meal_total_${dateKey}_$meal')
                    : Key('review_meal_total_$meal'),
                style: FxText.titleSm(color: FoodColors.slate900),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _reviewPill(
    String text, {
    Key? key,
    Color background = FoodColors.slate100,
    Color color = FoodColors.slate700,
    IconData? icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            key: key,
            style: FxText.labelSm(color: color),
          ),
        ],
      ),
    );
  }

  /// Web-parity results page for the batch booking: summary banner (blue →
  /// indigo for a full success, amber for a partial one), one result card per
  /// submitted publication (booking id / status / total, items, box code) and
  /// the "Retry failed" / "Book more meals" actions.
  ///
  /// Failed meals keep their selections so they can be reviewed and retried;
  /// successful ones are already cleared — a retry re-submits exactly what
  /// failed.
  Widget _bookingResultsView(
    BuildContext sheetContext,
    List<_SubmitOutcome> results, {
    required bool submitting,
    Future<void> Function()? onRetryFailed,
    required Future<void> Function(_SubmitOutcome outcome) onPay,
    required Future<void> Function(List<_SubmitOutcome> outcomes) onPayAll,
  }) {
    final okCount = results.where((o) => o.ok).length;
    final failedCount = results.length - okCount;
    final allOk = failedCount == 0;
    final unpaid = _unpaidOutcomes(results);
    final canPayAll = unpaid.length > 1 && _sameVendorOutcomes(unpaid);
    final companyPaidCount = results
        .where((o) => o.ok && (o.booking?.isCompanyPaid ?? false))
        .length;
    final paidCount = results
        .where((o) => o.ok && (o.booking?.paymentCompleted ?? false))
        .length;
    final needsPayment = allOk && unpaid.isNotEmpty;
    // How many publications were submitted per (date, meal): when a meal was
    // split across publications, each card must identify its own publication
    // (by its item names) instead of repeating the bare meal label.
    int groupCount(_SubmitOutcome outcome) => results
        .where(
          (o) =>
              _dateKey(o.date) == _dateKey(outcome.date) &&
              o.meal == outcome.meal,
        )
        .length;
    String plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';

    return Column(
      key: const Key('booking_results'),
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: allOk && !needsPayment
                        ? const [FoodColors.blue50, FoodColors.indigo50]
                        : const [FoodColors.amber50, Color(0xFFFFF7ED)],
                  ),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: allOk && !needsPayment
                        ? FoodColors.blue200
                        : FoodColors.amber200,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: allOk && !needsPayment
                            ? FoodColors.blue600
                            : FoodColors.amber500,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        allOk && !needsPayment
                            ? Icons.check_circle_rounded
                            : needsPayment
                            ? Icons.lock_clock_rounded
                            : Icons.warning_amber_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            allOk
                                ? needsPayment
                                      ? 'Payment required'
                                      : '${plural(okCount, 'meal')} booked '
                                            'successfully!'
                                : '$okCount of ${results.length} booked',
                            style: FxText.headlineSm(
                              color: FoodColors.slate900,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            allOk
                                ? _successDetail(
                                    unpaidCount: unpaid.length,
                                    companyPaidCount: companyPaidCount,
                                    paidCount: paidCount,
                                    totalCount: okCount,
                                  )
                                : '${plural(failedCount, 'meal')} couldn\'t '
                                      'be booked — see below.',
                            style: FxText.bodySm(color: FoodColors.slate600),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              for (final outcome in results) ...[
                _resultCard(
                  outcome,
                  groupCount(outcome),
                  onPay,
                  showPayButton: !canPayAll,
                ),
                const SizedBox(height: 8),
              ],
              if (unpaid.isNotEmpty) ...[
                const SizedBox(height: 4),
                _paySection(unpaid, onPay, onPayAll),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
          child: Row(
            children: [
              if (failedCount > 0) ...[
                Expanded(
                  child: FoodOutlineButton(
                    label: 'Retry failed',
                    borderColor: FoodColors.amber500,
                    foreground: FoodColors.amber700,
                    onPressed: submitting || onRetryFailed == null
                        ? null
                        : () => onRetryFailed(),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: FoodOutlineButton(
                  key: const Key('booking_done'),
                  label: 'Book more meals',
                  borderColor: FoodColors.blue600,
                  foreground: FoodColors.blue700,
                  onPressed: () => Navigator.pop(sheetContext),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// One result card of the batch booking (web `FoodBookingConfirm` row).
  Widget _resultCard(
    _SubmitOutcome outcome,
    int groupCount,
    Future<void> Function(_SubmitOutcome outcome) onPay, {
    required bool showPayButton,
  }) {
    final booking = outcome.booking;
    final mealLabel = _titleCase(outcome.meal);
    final items = booking?.items ?? const <FoodBookingItem>[];
    final boxCode = (booking?.boxCode ?? '').trim();
    final bookingId = (booking?.id ?? '').trim();
    return Container(
      key: Key(() {
        final base = outcome.ok
            ? 'booking_ok_${_dateKey(outcome.date)}_${outcome.meal}'
            : 'booking_err_${_dateKey(outcome.date)}_${outcome.meal}';
        return groupCount > 1 ? '${base}_${outcome.publicationId}' : base;
      }()),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: outcome.ok
            ? Colors.white
            : FoodColors.rose50.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: outcome.ok ? FoodColors.blue100 : FoodColors.rose200,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                outcome.ok ? Icons.check_circle_rounded : Icons.cancel_rounded,
                size: 16,
                color: outcome.ok ? FoodColors.blue600 : FoodColors.rose600,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_labelFor(outcome.date)} · $mealLabel'
                      '${groupCount > 1 && outcome.itemNames.isNotEmpty ? ' · ${outcome.itemNames}' : ''}',
                      style: FxText.titleSm(color: FoodColors.slate900),
                    ),
                    const SizedBox(height: 2),
                    if (outcome.ok)
                      Text(
                        (booking?.requiresPayment ?? false)
                            ? 'Payment pending · ₹${booking?.totalAmount ?? '0'}'
                            : bookingId.isEmpty
                            ? 'Booked'
                            : 'Booking ${_shortId(bookingId)} · '
                                  '${_titleCase(booking!.status)} · '
                                  '₹${booking.totalAmount ?? '0'}',
                        style: FxText.bodySm(color: FoodColors.slate500),
                      )
                    else
                      Text(
                        outcome.error ?? '',
                        style: FxText.bodySm(color: FoodColors.rose700),
                      ),
                  ],
                ),
              ),
              if (outcome.ok && items.isNotEmpty)
                Text(
                  '${items.length} ${items.length == 1 ? 'item' : 'items'}',
                  style: FxText.bodySm(color: FoodColors.slate500),
                ),
            ],
          ),
          if (outcome.ok && items.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.only(top: 8),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: FoodColors.slate100)),
              ),
              child: Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  for (final item in items)
                    Text(
                      '${item.itemName ?? 'Item'} × ${item.quantity ?? 1}',
                      style: FxText.bodySm(color: FoodColors.slate500),
                    ),
                ],
              ),
            ),
          ],
          if (outcome.ok && booking != null) ...[
            const SizedBox(height: 10),
            _paymentStateSection(
              booking,
              outcome,
              onPay,
              showPayButton: showPayButton,
            ),
          ],
          if (outcome.ok &&
              boxCode.isNotEmpty &&
              !(booking?.requiresPayment ?? false))
            _boxCodeCard(boxCode),
        ],
      ),
    );
  }

  /// Successful outcomes whose booking still needs an employee payment.
  List<_SubmitOutcome> _unpaidOutcomes(List<_SubmitOutcome> results) {
    return results
        .where((o) => o.ok && (o.booking?.requiresPayment ?? false))
        .toList(growable: false);
  }

  String _successDetail({
    required int unpaidCount,
    required int companyPaidCount,
    required int paidCount,
    required int totalCount,
  }) {
    if (unpaidCount > 0) {
      return unpaidCount == 1
          ? 'Complete payment to confirm your meal.'
          : 'Complete payment to confirm your meals.';
    }
    if (companyPaidCount > 0 && companyPaidCount == totalCount) {
      return 'Your company pays for these meals.';
    }
    if (companyPaidCount > 0) {
      return 'Your company pays for company-billed meals.';
    }
    if (paidCount > 0 && paidCount == totalCount) {
      return 'Payment received. Your meals are confirmed.';
    }
    return 'Your meals are booked.';
  }

  /// Per-booking payer/payment state inside a result card.
  Widget _paymentStateSection(
    FoodBooking booking,
    _SubmitOutcome outcome,
    Future<void> Function(_SubmitOutcome outcome) onPay, {
    required bool showPayButton,
  }) {
    if (booking.isCancelled) return const SizedBox.shrink();

    if (booking.isCompanyPaid) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _paymentInfoPill(
            text: 'Paid by company',
            icon: Icons.business_center_rounded,
            color: FoodColors.green700,
            background: FoodColors.green50,
          ),
          const SizedBox(height: 4),
          Text(
            'Your company will pay — no payment is needed.',
            style: FxText.bodySm(color: FoodColors.slate500),
          ),
        ],
      );
    }

    if (booking.paymentCompleted) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _paymentInfoPill(
            text: 'Paid',
            icon: Icons.check_circle_rounded,
            color: FoodColors.green700,
            background: FoodColors.green50,
          ),
          const SizedBox(height: 4),
          Text(
            'Payment received.',
            style: FxText.bodySm(color: FoodColors.slate500),
          ),
        ],
      );
    }

    if (booking.hasZeroTotal) {
      return _paymentInfoPill(
        text: 'No payment due',
        icon: Icons.check_circle_rounded,
        color: FoodColors.green700,
        background: FoodColors.green50,
      );
    }

    if (booking.requiresPayment) {
      final amount = _bookingAmount(booking);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _paymentInfoPill(
            text: 'Payment required',
            icon: Icons.lock_clock_rounded,
            color: FoodColors.amber700,
            background: FoodColors.amber100,
          ),
          const SizedBox(height: 6),
          Text(
            'Pay now to confirm this meal, or pay later from My Bookings.',
            style: FxText.bodySm(color: FoodColors.slate500),
          ),
          if (showPayButton) ...[
            const SizedBox(height: 8),
            FoodOutlineButton(
              key: Key('pay_booking_${booking.id}'),
              label: amount.isEmpty ? 'Pay now' : 'Pay ₹$amount',
              icon: Icons.lock_rounded,
              borderColor: FoodColors.green200,
              foreground: FoodColors.green700,
              height: 38,
              onPressed: () => onPay(outcome),
            ),
          ],
        ],
      );
    }

    return const SizedBox.shrink();
  }

  Widget _paymentInfoPill({
    required String text,
    required IconData icon,
    required Color color,
    required Color background,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 5),
          Text(text, style: FxText.titleSm(color: color)),
        ],
      ),
    );
  }

  bool _sameVendorOutcomes(List<_SubmitOutcome> outcomes) {
    if (outcomes.isEmpty) return false;
    final firstVendor = (outcomes.first.booking?.vendorId ?? '').trim();
    if (firstVendor.isEmpty) return false;
    return outcomes.every(
      (outcome) => (outcome.booking?.vendorId ?? '').trim() == firstVendor,
    );
  }

  String _totalOfOutcomes(List<_SubmitOutcome> outcomes) {
    var total = 0.0;
    for (final outcome in outcomes) {
      total += double.tryParse(outcome.booking?.totalAmount ?? '') ?? 0;
    }
    return total.toStringAsFixed(2);
  }

  /// Batch-level payment shortcut when one or more created bookings are
  /// waiting for employee payment. Same-vendor items use one combined checkout.
  Widget _paySection(
    List<_SubmitOutcome> unpaid,
    Future<void> Function(_SubmitOutcome outcome) onPay,
    Future<void> Function(List<_SubmitOutcome> outcomes) onPayAll,
  ) {
    final canPayAll = unpaid.length > 1 && _sameVendorOutcomes(unpaid);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: FoodColors.amber50,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: FoodColors.amber100),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            unpaid.length == 1
                ? 'One meal is waiting for payment'
                : '${unpaid.length} meals are waiting for payment',
            style: FxText.titleSm(color: FoodColors.amber800),
          ),
          const SizedBox(height: 4),
          Text(
            canPayAll
                ? 'All selected items are included in one payment. You can '
                      'also pay later from My Bookings.'
                : 'Each booking is paid separately. You can also pay later '
                      'from My Bookings.',
            style: FxText.bodySm(color: FoodColors.amber700),
          ),
          const SizedBox(height: 10),
          if (canPayAll)
            FoodOutlineButton(
              key: const Key('pay_all_bookings'),
              label: 'Pay all ₹${_totalOfOutcomes(unpaid)}',
              icon: Icons.lock_rounded,
              borderColor: FoodColors.amber200,
              foreground: FoodColors.amber800,
              height: 40,
              onPressed: () => onPayAll(unpaid),
            )
          else
            for (final outcome in unpaid)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: FoodOutlineButton(
                  key: Key('pay_section_booking_${outcome.booking!.id}'),
                  label:
                      'Pay ₹${_bookingAmount(outcome.booking!)} · '
                      '${_labelFor(outcome.date)} · ${_titleCase(outcome.meal)}',
                  icon: Icons.lock_rounded,
                  borderColor: FoodColors.amber200,
                  foreground: FoodColors.amber800,
                  height: 40,
                  onPressed: () => onPay(outcome),
                ),
              ),
        ],
      ),
    );
  }

  String _bookingAmount(FoodBooking booking) {
    final raw = (booking.totalAmount ?? '').trim();
    if (raw.isEmpty) return '';
    final value = double.tryParse(raw);
    return value == null ? raw : value.toStringAsFixed(2);
  }

  /// Prominent "Your box code" card (delivery-desk pickup identifier).
  Widget _boxCodeCard(String boxCode) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [FoodColors.indigo50, FoodColors.blue50],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: FoodColors.indigo300, width: 2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: FoodColors.indigo600,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.inventory_2_rounded,
              color: Colors.white,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  children: [
                    Text(
                      'Your box code:',
                      style: FxText.titleSm(color: FoodColors.indigo900),
                    ),
                    Text(
                      boxCode,
                      key: const Key('booking_box_code'),
                      style: FxText.headlineMd(
                        color: FoodColors.indigo900,
                      ).copyWith(letterSpacing: 3),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Find your meal box by this code at the delivery desk',
                  style: FxText.bodySm(color: FoodColors.indigo800),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Short form of a booking id for the results cards.
  String _shortId(String? id) {
    final value = (id ?? '').trim();
    if (value.isEmpty) return '';
    return value.length <= 8 ? value : value.substring(0, 8);
  }

  /// Submits one booking **per publication** — the API books exactly one
  /// publication per request, so item ids from different publications are
  /// never combined into one call. Order: ascending date, Breakfast →
  /// Lunch → Dinner, then deterministic publication order within a meal.
  ///
  /// Every successful publication's quantities are cleared immediately (it
  /// is booked) while failed publications keep theirs, so after a partial
  /// failure only the failed publications remain selected and a retry
  /// re-submits exactly those — a successful publication is never sent
  /// again. Never called automatically.
  Future<List<_SubmitOutcome>> _submitBookings() async {
    final outcomes = <_SubmitOutcome>[];
    // Snapshot of the valid combinations up front: the loops clear every
    // successful publication from the selection as they go.
    for (final entry in List<MapEntry<DateTime, String>>.from(_validCombos)) {
      final date = entry.key;
      final meal = entry.value;
      final dateKey = _dateKey(date);
      final sel = _byDate[dateKey];
      if (sel == null) continue;
      // Snapshot this meal's bookable publications before clearing any.
      final publications = List<MenuPublication>.from(
        _bookablePublications(sel, meal),
      );
      for (final publication in publications) {
        final publicationId = publication.id ?? '';
        if (publicationId.isEmpty) continue;
        // Already-booked publications are never submitted.
        if (_isPublicationBooked(dateKey, publication)) continue;
        // Only this publication's own item ids, quantities > 0.
        final itemQuantities = <String, int>{};
        final itemNames = <String>[];
        for (final item in publication.items) {
          final id = item.id ?? '';
          if (id.isEmpty) continue;
          final qty = sel.quantities[meal]?[id] ?? 0;
          if (qty <= 0 || itemQuantities.containsKey(id)) continue;
          itemQuantities[id] = qty;
          itemNames.add(item.itemName ?? 'Item');
        }
        if (itemQuantities.isEmpty) continue;
        final result = await _foodService.createBooking(
          publicationId: publicationId,
          itemQuantities: itemQuantities,
        );
        final ok = result['success'] == true;
        final data = result['data'];
        final createdBooking = data is FoodBooking ? data : null;
        outcomes.add(
          _SubmitOutcome(
            date: date,
            meal: meal,
            publicationId: publicationId,
            ok: ok,
            error: ok
                ? null
                : result['error']?.toString() ??
                      'Unable to create your booking. Please try again.',
            itemNames: itemNames.join(', '),
            booking: createdBooking,
          ),
        );
        // Keep employee-prepaid selections in the cart until payment succeeds.
        // Confirmed/company-paid bookings are already complete and clear now.
        final keepInCart = createdBooking?.requiresPayment ?? false;
        if (ok && mounted && !keepInCart) {
          setState(() {
            // Clear only this publication's submitted quantities; sibling
            // publications of the same meal keep theirs for retry.
            final perMeal = sel.quantities[meal];
            if (perMeal != null) {
              for (final item in publication.items) {
                final id = item.id ?? '';
                if (id.isNotEmpty) perMeal.remove(id);
              }
            }
            // Drop the meal selection only once nothing ordered remains.
            if (_orderedItemQuantities(sel, meal).isEmpty) {
              sel.selectedMeals.remove(meal);
              sel.quantities.remove(meal);
            }
          });
        }
      }
    }
    // Refresh booking status after a successful booking so the newly
    // booked publication is marked as already booked.
    if (outcomes.any((o) => o.ok)) {
      await _loadBookings(force: true);
    }
    return outcomes;
  }

  @override
  Widget build(BuildContext context) {
    final active = _byDate[_activeKey];
    final loading =
        active == null ||
        (active.isLoading && active.menus.isEmpty && active.error == null);
    final activeError = active?.error;
    final activeMenus = active?.menus ?? const <MenuPublication>[];
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        bottom: !widget.embedded,
        child: Column(
          children: [
            Expanded(
              child: RefreshIndicator(
                color: FoodColors.blue600,
                onRefresh: () => _load(_activeDate, force: true),
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverToBoxAdapter(child: _tabs()),
                    SliverToBoxAdapter(child: _chooseDateSection()),
                    if (loading)
                      const SliverPadding(
                        padding: EdgeInsets.fromLTRB(20, 8, 20, 24),
                        sliver: SliverList(
                          delegate: SliverChildListDelegate.fixed([
                            SkeletonAnnouncementRow(),
                            SizedBox(height: 8),
                            SkeletonAnnouncementRow(),
                            SizedBox(height: 8),
                            SkeletonAnnouncementRow(),
                          ]),
                        ),
                      )
                    else if (activeError != null && activeMenus.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: true,
                        child: _centeredScrollable(
                          _errorView(
                            activeError,
                            () => _load(_activeDate, force: true),
                          ),
                        ),
                      )
                    else if (activeMenus.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: true,
                        child: _centeredScrollable(_emptyState()),
                      )
                    else
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                          child: Column(
                            children: [
                              if (activeError != null) ...[
                                _inlineError(
                                  activeError,
                                  () => _load(_activeDate, force: true),
                                ),
                                const SizedBox(height: 16),
                              ],
                              for (final mealType in _mealOrder) ...[
                                _mealSection(mealType),
                                const SizedBox(height: 20),
                              ],
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (widget.embedded) _cartBar(embedded: true),
          ],
        ),
      ),
      bottomNavigationBar: widget.embedded ? null : _cartBar(),
    );
  }

  /// Sticky order summary (web `FoodCartBar`): basket tile, items added,
  /// estimated total, clear action and Review Order. The date · meal
  /// breakdown is on the Review Order page instead — the bar stays compact.
  Widget _cartBar({bool embedded = false}) {
    final bar = Container(
      key: const Key('cart_bar'),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: FoodColors.blue200),
        boxShadow: const [
          BoxShadow(
            color: Color(0x140F172A),
            blurRadius: 16,
            offset: Offset(0, -2),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: FoodColors.blue100,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.shopping_basket_rounded,
              color: FoodColors.blue700,
              size: 18,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Scale down rather than clip — the counts and the total
                // must always be readable.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '$_totalQty ${_totalQty == 1 ? 'item' : 'items'} added',
                    key: const Key('summary_combinations'),
                    maxLines: 1,
                    style: FxText.titleSm(color: FoodColors.slate900),
                  ),
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Estimated total ₹${_money(_grandTotal)}',
                    key: const Key('summary_total'),
                    maxLines: 1,
                    style: FxText.bodySm(color: FoodColors.slate500),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            key: const Key('clear_cart'),
            tooltip: 'Clear selection',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            icon: const Icon(
              Icons.close_rounded,
              size: 18,
              color: FoodColors.slate400,
            ),
            onPressed: _totalQty == 0 ? null : _confirmClearCart,
          ),
          FxPrimaryButton(
            key: const Key('review_order'),
            label: 'Review Order',
            trailingIcon: Icons.arrow_forward_rounded,
            height: 44,
            radius: 12,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            gradient: _blueGradient,
            boxShadow: const [],
            onPressed: _totalQty == 0 ? null : _onReviewTap,
          ),
        ],
      ),
    );
    if (embedded) {
      return Padding(padding: const EdgeInsets.only(bottom: 4), child: bar);
    }
    return SafeArea(child: bar);
  }

  /// Order Food / My Bookings pill tabs at the top of the screen — the web
  /// shell's tabs, with a Back affordance when the builder was pushed.
  /// Order Food is selected on this screen; My Bookings opens the history.
  Widget _tabs() {
    if (widget.embedded) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
        child: Row(
          children: [
            Expanded(child: Text('Order Food', style: FxText.headlineMd())),
            TextButton.icon(
              onPressed: _openBookings,
              icon: const Icon(Icons.receipt_long_rounded, size: 18),
              label: const Text('My Bookings'),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 20, 6),
      child: Row(
        children: [
          if (Navigator.canPop(context)) ...[
            IconButton(
              key: const Key('food_builder_back'),
              tooltip: 'Back',
              icon: const Icon(
                Icons.arrow_back_rounded,
                color: FoodColors.slate700,
              ),
              onPressed: () => Navigator.maybePop(context),
            ),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: FoodShellTab(
              label: 'Order Food',
              icon: Icons.restaurant_rounded,
              selected: true,
              onTap: () {},
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FoodShellTab(
              label: 'My Bookings',
              icon: Icons.receipt_long_rounded,
              selected: false,
              onTap: _openBookings,
            ),
          ),
        ],
      ),
    );
  }

  void _openBookings() {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => FoodBookingsScreen(foodService: widget.foodService),
      ),
    );
  }

  /// Weekly date selector: calendar + "Choose a date" + week navigation,
  /// followed by horizontally scrollable date cards for the displayed week.
  Widget _chooseDateSection() {
    final checking = _byDate.values.any((s) => s.isLoading);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                key: const Key('choose_date_calendar'),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 36,
                ),
                icon: const Icon(
                  Icons.calendar_today_rounded,
                  size: 18,
                  color: FoodColors.blue600,
                ),
                onPressed: () =>
                    setState(() => _weekStart = _mondayOf(_today0)),
              ),
              Flexible(
                child: Text(
                  'Choose a date',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: FxText.title(color: FoodColors.slate900),
                ),
              ),
              if (checking) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'checking…',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: FxText.bodySm(color: FoodColors.slate400),
                  ),
                ),
              ],
              const Spacer(),
              IconButton(
                key: const Key('choose_date_prev'),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 36,
                ),
                icon: const Icon(
                  Icons.chevron_left_rounded,
                  size: 18,
                  color: FoodColors.slate600,
                ),
                style: IconButton.styleFrom(
                  side: const BorderSide(color: FoodColors.slate200),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed: _canPrevWeek ? () => _shiftWeek(-1) : null,
              ),
              Flexible(
                child: Text(
                  _weekRangeLabel,
                  key: const Key('choose_date_range'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: FxText.titleSm(color: FoodColors.slate600),
                ),
              ),
              IconButton(
                key: const Key('choose_date_next'),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 36,
                ),
                icon: const Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: FoodColors.slate600,
                ),
                style: IconButton.styleFrom(
                  side: const BorderSide(color: FoodColors.slate200),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed: _canNextWeek ? () => _shiftWeek(1) : null,
              ),
            ],
          ),
          if (_bookingsError != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _bookingsError!,
                style: FxText.body(color: FoodColors.rose600),
              ),
            ),
          const SizedBox(height: 8),
          SizedBox(
            height: 88,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [for (final date in _weekDates) _dateCard(date)],
            ),
          ),
        ],
      ),
    );
  }

  Widget _dateCard(DateTime date) {
    final key = _dateKey(date);
    // Web date picker: only the viewed date is highlighted; tapping any
    // other date switches to it (the cart keeps every date's items).
    final active = key == _activeKey;
    final hasMenus = (_byDate[key]?.menus.isNotEmpty ?? false);
    // The amber corner dot marks a date with items in the order (web parity).
    final inCart = _validCombos.any((entry) => _dateKey(entry.key) == key);
    final foreground = active
        ? Colors.white
        : hasMenus
        ? FoodColors.slate800
        : FoodColors.slate400;
    final muted = active
        ? Colors.white.withValues(alpha: 0.9)
        : hasMenus
        ? FoodColors.slate500
        : FoodColors.slate400;
    return Container(
      key: Key('date_chip_$key'),
      width: 64,
      height: 88,
      margin: const EdgeInsets.only(right: 8),
      decoration: BoxDecoration(
        color: active
            ? FoodColors.blue600
            : hasMenus
            ? Colors.white
            : FoodColors.slate50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: active
              ? FoodColors.blue600
              : hasMenus
              ? FoodColors.blue200
              : FoodColors.slate200,
        ),
        boxShadow: active
            ? const [
                BoxShadow(
                  color: Color(0x332563EB),
                  blurRadius: 10,
                  offset: Offset(0, 2),
                ),
              ]
            : null,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _onDateCardTap(date),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    DateFormat('EEE').format(date).toUpperCase(),
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.5,
                      color: muted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${date.day}',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      height: 1.1,
                      color: foreground,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    DateFormat('MMM').format(date),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w500,
                      color: muted,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: active
                          ? Colors.white
                          : hasMenus
                          ? FoodColors.blue500
                          : FoodColors.slate300,
                    ),
                  ),
                ],
              ),
            ),
            if (inCart)
              Positioned(
                top: 4,
                right: 4,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: FoodColors.amber400,
                    border: Border.all(color: Colors.white, width: 1),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// One fixed Breakfast → Lunch → Dinner section for the active date —
  /// the web menu step: an indigo icon tile + meal label + item count
  /// header, then one bordered card per published item.
  ///
  /// All three sections are always present so the reading order never
  /// changes; a meal that has no publication (or no items) renders its
  /// "No … published for this date." message instead of vanishing.
  Widget _mealSection(String mealType) {
    final mealLabel = _titleCase(mealType);
    // Every publication of this meal, in the same order the cart, the
    // review page and submission resolve — one section per meal slot.
    final publications = _publicationsFor(_sel, mealType);
    final itemCount = publications.fold<int>(
      0,
      (sum, p) => sum + p.items.length,
    );
    final window = _deliveryWindows[mealType];
    return SizedBox(
      width: double.infinity,
      key: Key('meal_section_$mealType'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: FoodColors.indigo50,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.soup_kitchen_rounded,
                  size: 16,
                  color: FoodColors.indigo600,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                mealLabel.isEmpty ? 'Menu' : mealLabel,
                style: FxText.title(color: FoodColors.slate900),
              ),
              if (itemCount > 0) ...[
                const SizedBox(width: 6),
                Text(
                  '$itemCount ${itemCount == 1 ? 'item' : 'items'}',
                  style: FxText.bodySm(color: FoodColors.slate400),
                ),
              ],
            ],
          ),
          // When the meal reaches the desk (configured delivery window).
          if (window != null) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: FoodColors.sky50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: FoodColors.sky100),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.schedule_rounded,
                    size: 12,
                    color: FoodColors.sky600,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Delivery ${foodClockLabel(window.windowStart)} – '
                    '${foodClockLabel(window.windowEnd)}',
                    style: FxText.bodySm(color: FoodColors.sky700),
                  ),
                ],
              ),
            ),
          ],
          if (_isMealFullyBooked(_activeKey, mealType, _sel)) ...[
            const SizedBox(height: 6),
            Text(
              'Already booked for this date',
              style: FxText.bodySm(color: FoodColors.slate400),
            ),
          ],
          const SizedBox(height: 8),
          if (itemCount == 0)
            Text(
              'No ${mealLabel.toLowerCase()} published for this date.',
              style: FxText.bodySm(color: FoodColors.slate400),
            )
          else
            _mealItems(publications),
        ],
      ),
    );
  }

  /// All items of [publications] as one flat list of web-style item cards,
  /// deduped by item id so a duplicated id renders once (and can never
  /// duplicate a widget key). Only the items actually ordered in a confirmed
  /// booking render with the "Booked" badge; the remaining items of that
  /// publication stay visible but cannot be ordered (one active booking per
  /// publication).
  Widget _mealItems(List<MenuPublication> publications) {
    final children = <Widget>[];
    final seenIds = <String>{};
    for (final publication in publications) {
      final publicationBooked = _isPublicationBooked(_activeKey, publication);
      for (final item in publication.items) {
        final id = item.id ?? '';
        if (id.isNotEmpty && !seenIds.add(id)) continue;
        final itemBooked = _isItemBooked(_activeKey, publication, item);
        children.add(
          _itemCard(
            publication,
            item,
            booked: itemBooked,
            bookedQuantity: _bookedQuantityFor(_activeKey, publication, item),
            locked: publicationBooked && !itemBooked,
          ),
        );
        children.add(const SizedBox(height: 8));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  /// One published menu item as a web `FoodItemCard`: dietary mark, name,
  /// description, price and — depending on state — a "Booked" badge, the
  /// "Unavailable" badge, an "Add" button or the quantity stepper.
  ///
  /// [booked] marks an item that was actually ordered; [locked] marks an
  /// unbought item of an already-booked publication, which can no longer be
  /// added to that booking (shown as unavailable rather than booked).
  Widget _itemCard(
    MenuPublication publication,
    PublicationItem item, {
    bool booked = false,
    int? bookedQuantity,
    bool locked = false,
  }) {
    final available = _isAvailable(item) && !locked;
    final meal = (publication.mealType ?? '').toUpperCase();
    final qty = _qty(meal, item.id ?? '');
    final dietaryColor = _dietaryColor(item.dietaryType);
    final description = (item.description ?? '').trim();
    final itemId = item.id ?? '';
    final descExpanded = _expandedDescriptions.contains(itemId);
    final price = item.price == null ? '' : '₹${_money(_priceOf(item))}';

    return Container(
      key: Key('item_card_${item.id}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: booked || qty > 0
            ? FoodColors.blue50.withValues(alpha: 0.4)
            : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: booked
              ? FoodColors.blue200
              : qty > 0
              ? FoodColors.blue300
              : FoodColors.slate100,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (dietaryColor != null) ...[
            _dietaryMark(
              Key('dietary_mark_${item.id}'),
              dietaryColor,
              topAligned: true,
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.itemName ?? 'Item',
                  style: FxText.titleSm(
                    color: available && !booked
                        ? FoodColors.slate900
                        : FoodColors.slate500,
                  ),
                ),
                if (description.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  // Long descriptions clamp to two lines — tap to read the
                  // full text or collapse it again.
                  GestureDetector(
                    key: Key('item_desc_$itemId'),
                    onTap: () => setState(() {
                      if (!_expandedDescriptions.remove(itemId)) {
                        _expandedDescriptions.add(itemId);
                      }
                    }),
                    child: Text(
                      description,
                      maxLines: descExpanded ? null : 2,
                      overflow: descExpanded ? null : TextOverflow.ellipsis,
                      style: FxText.bodySm(color: FoodColors.slate500),
                    ),
                  ),
                ],
                if (price.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    price,
                    style: FxText.titleSm(color: FoodColors.slate900),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (booked)
            _bookedBadge(quantity: bookedQuantity)
          else if (!available)
            _unavailableBadge()
          else if (qty == 0)
            _addButton(publication, item)
          else
            _stepper(publication, item, qty),
        ],
      ),
    );
  }

  /// "Add" button shown until the first unit of an item is selected.
  Widget _addButton(MenuPublication publication, PublicationItem item) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => _increment(publication, item),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: FoodColors.blue600),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.add_rounded,
                size: 14,
                color: FoodColors.blue700,
              ),
              const SizedBox(width: 4),
              Text('Add', style: FxText.titleSm(color: FoodColors.blue700)),
            ],
          ),
        ),
      ),
    );
  }

  /// Quantity stepper (minus / qty / plus) shown once an item is selected.
  Widget _stepper(MenuPublication publication, PublicationItem item, int qty) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _stepButton(
          icon: Icons.remove_rounded,
          onTap: () => _decrement(publication, item),
        ),
        SizedBox(
          width: 28,
          child: Center(
            child: Text(
              '$qty',
              key: Key('food_booking_qty_${item.id}'),
              style: FxText.titleSm(color: FoodColors.slate900),
            ),
          ),
        ),
        _stepButton(
          icon: Icons.add_rounded,
          onTap: () => _increment(publication, item),
        ),
      ],
    );
  }

  /// Blue "Booked" badge — this item was part of a confirmed booking. Shows
  /// the ordered quantity when more than one unit was booked.
  Widget _bookedBadge({int? quantity}) {
    final label = quantity != null && quantity > 1
        ? 'Booked × $quantity'
        : 'Booked';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: FoodColors.blue100,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: FoodColors.blue200),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.check_circle_rounded,
            size: 13,
            color: FoodColors.blue700,
          ),
          const SizedBox(width: 4),
          Text(label, style: FxText.titleSm(color: FoodColors.blue700)),
        ],
      ),
    );
  }

  /// Rose "Unavailable" badge — the item cannot be ordered at all.
  Widget _unavailableBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: FoodColors.rose50,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        'Unavailable',
        style: FxText.titleSm(color: FoodColors.rose600),
      ),
    );
  }

  /// One quantity stepper button — web parity: small blue-outlined square.
  Widget _stepButton({required IconData icon, required VoidCallback onTap}) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: FoodColors.blue600),
          ),
          child: Icon(icon, size: 16, color: FoodColors.blue700),
        ),
      ),
    );
  }

  /// Vertically centres the empty / error copy when it fits and lets it
  /// scroll when it does not, so the action stays reachable on short screens.
  Widget _centeredScrollable(Widget child) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: child,
        ),
      ),
    );
  }

  Widget _emptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(
              color: FxColors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(28),
            ),
            child: const Icon(
              Icons.restaurant_menu_rounded,
              color: FxColors.outline,
              size: 40,
            ),
          ),
          const SizedBox(height: 18),
          Text('No meals published', style: FxText.headlineSm()),
          const SizedBox(height: 4),
          Text(
            'Meals for $_dateLabel will appear here once published.',
            textAlign: TextAlign.center,
            style: FxText.body(color: FxColors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _inlineError(String error, VoidCallback onRetry) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: FoodColors.amber50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: FoodColors.amber200),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.info_outline_rounded,
            color: FoodColors.amber700,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              error,
              style: FxText.bodySm(color: FoodColors.slate700),
            ),
          ),
          IconButton(
            tooltip: 'Try again',
            onPressed: onRetry,
            icon: const Icon(
              Icons.refresh_rounded,
              color: FoodColors.blue700,
              size: 20,
            ),
          ),
        ],
      ),
    );
  }

  Widget _errorView(String error, VoidCallback onRetry) {
    AuthProvider? auth;
    try {
      auth = Provider.of<AuthProvider>(context, listen: false);
    } catch (_) {
      auth = null;
    }
    final sessionExpired =
        (auth != null && auth.user == null) ||
        error == AppErrorMessages.sessionExpired ||
        error.toLowerCase().contains('session has expired');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              sessionExpired
                  ? Icons.lock_outline_rounded
                  : Icons.cloud_off_rounded,
              color: FxColors.onSurfaceVariant,
              size: 52,
            ),
            const SizedBox(height: 12),
            Text(
              sessionExpired
                  ? 'Please log in again'
                  : 'We couldn\'t load meals',
              textAlign: TextAlign.center,
              style: FxText.headlineSm(),
            ),
            const SizedBox(height: 8),
            Text(
              error,
              textAlign: TextAlign.center,
              style: FxText.body(color: FxColors.onSurfaceVariant),
            ),
            const SizedBox(height: 18),
            FxPrimaryButton(
              label: sessionExpired ? 'Log in again' : 'Try again',
              leadingIcon: sessionExpired
                  ? Icons.login_rounded
                  : Icons.refresh_rounded,
              onPressed: sessionExpired
                  ? () => Navigator.pushNamedAndRemoveUntil(
                      context,
                      '/login',
                      (route) => false,
                    )
                  : onRetry,
            ),
          ],
        ),
      ),
    );
  }
}

/// "Edit quantity" dialog for one review line. Owns its [TextEditingController]
/// so it is disposed with the dialog, after its exit animation completes.
class _EditQuantityDialog extends StatefulWidget {
  const _EditQuantityDialog({required this.itemName, required this.current});

  final String itemName;
  final int current;

  @override
  State<_EditQuantityDialog> createState() => _EditQuantityDialogState();
}

class _EditQuantityDialogState extends State<_EditQuantityDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: '${widget.current}',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = int.tryParse(_controller.text.trim());
    Navigator.pop(context, value ?? widget.current);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Edit quantity',
                style: FxText.headlineSm(color: FoodColors.slate900),
              ),
              const SizedBox(height: 4),
              Text(
                widget.itemName,
                style: FxText.bodySm(color: FoodColors.slate500),
              ),
              const SizedBox(height: 16),
              FxTextField(
                key: const Key('edit_qty_field'),
                controller: _controller,
                keyboardType: TextInputType.number,
                hint: 'Quantity',
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: FoodColors.slate700,
                        side: const BorderSide(color: FoodColors.slate200),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton(
                      key: const Key('edit_qty_confirm'),
                      onPressed: _submit,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: FoodColors.blue600,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: const Text('Update'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
