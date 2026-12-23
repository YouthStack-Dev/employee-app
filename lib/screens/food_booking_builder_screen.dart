import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../constants/app_theme.dart';
import '../models/food_booking_model.dart';
import '../models/food_menu_model.dart';
import '../services/food_service.dart';
import '../widgets/fx_widgets.dart';
import '../widgets/skeletons.dart';
import 'food_bookings_screen.dart';
import 'food_payment_screen.dart';

/// Multi-date, multi-meal booking builder (local selection only).
///
/// The employee picks one or more service dates (today … today+30). Each
/// date loads its **own** published menus, and meals/quantities are selected
/// independently per date — selections are preserved while switching between
/// dates and are dropped only when their date is removed. Each selected
/// date/meal keeps its own publication id and its own publication item ids;
/// ids are never reused across dates.
///
/// Confirming the review submits one booking per selected publication
/// through [FoodService.createBooking] (one date + meal may span several
/// publications, shown as one section/card but booked separately); each
/// successful publication is cleared immediately so a retry after a
/// partial failure re-submits only what failed. Client-computed prices
/// are never sent — the server owns money.
class FoodBookingBuilderScreen extends StatefulWidget {
  const FoodBookingBuilderScreen({super.key, this.foodService});

  /// Injectable for tests; defaults to the real [FoodService].
  final FoodService? foodService;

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
/// publications of the same meal apart. [booking] carries the created
/// booking on success so the results view can offer payment for bookings
/// left in `PENDING_PAYMENT`.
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
}

class _FoodBookingBuilderScreenState extends State<FoodBookingBuilderScreen> {
  static const List<String> _mealOrder = ['BREAKFAST', 'LUNCH', 'DINNER'];

  static String _dateKey(DateTime date) =>
      DateFormat('yyyy-MM-dd').format(date);

  late final FoodService _foodService;

  /// Selected service dates, ascending, without duplicates.
  late final List<DateTime> _dates;

  /// The date whose menus are on screen right now; always one of [_dates].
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

  /// Whether the booking status has been fetched at least once.
  bool _bookingsLoaded = false;

  /// Set when fetching booking status failed; the previously known
  /// booked keys are kept and no new bookings are assumed.
  String? _bookingsError;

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
    });
  }

  String get _activeKey => _dateKey(_activeDate);

  /// Booking key for a (date key, meal type) pair.
  String _bookedKey(String dateKey, String mealType) =>
      '$dateKey|${mealType.toUpperCase()}';

  /// Whether [mealType] is already booked for the date with key
  /// [dateKey] by a booking that carries no publication id. Only active
  /// bookings (PENDING_PAYMENT, CONFIRMED) count; CANCELLED bookings never
  /// block a new booking.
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

  /// Whether every publication of [mealType] on the date handled by [sel]
  /// is already booked, so the meal as a whole can no longer be ordered.
  /// A meal with no publications is never "fully booked" here.
  bool _isMealFullyBooked(
    String dateKey,
    String mealType,
    _DateSelection sel,
  ) {
    if (_isBookedFor(dateKey, mealType)) return true;
    final publications = _publicationsFor(sel, mealType);
    if (publications.isEmpty) return false;
    return publications.every((p) => _isPublicationBooked(dateKey, p));
  }

  /// Fetches the current employee's bookings once (or on force) and
  /// records the (date, meal) pairs that are already booked.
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
      if (data is List) {
        for (final b in data.whereType<FoodBooking>()) {
          if (b.status != 'PENDING_PAYMENT' && b.status != 'CONFIRMED') {
            continue;
          }
          final serviceDate = b.serviceDate;
          final mealType = b.mealType;
          if (serviceDate == null || serviceDate.isEmpty ||
              mealType == null || mealType.isEmpty) {
            continue;
          }
          final d = DateTime.tryParse(serviceDate);
          if (d == null) continue;
          final dateKey = _dateKey(d);
          final publicationId = b.publicationId ?? '';
          if (publicationId.isNotEmpty) {
            // Booked at publication granularity: this blocks only that
            // publication, never a sibling publication of the same meal.
            publicationKeys.add('$dateKey|$publicationId');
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
      });
      _pruneBookedSelections();
    } else {
      // Keep any previously known booked keys; do not assume the
      // request succeeded or that nothing is booked.
      _bookingsLoaded = true;
      _bookingsError = result['error']?.toString() ??
          'Unable to load your food bookings. Please try again.';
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
    final result =
        await _foodService.fetchPublishedMenus(serviceDate: key);
    if (!mounted) return;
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
        sel.menus = <MenuPublication>[];
        sel.error = result['error']?.toString() ??
            'Unable to load menus. Please try again.';
      }
    });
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
      for (var i = 0; i < 7; i++)
        _weekStart.add(Duration(days: i)),
    ].where((d) => !d.isBefore(today) && !d.isAfter(last)).toList();
  }

  bool get _canPrevWeek => _weekStart.isAfter(_mondayOf(_today0));

  bool get _canNextWeek =>
      !_mondayOf(_today0.add(const Duration(days: 30)))
          .isBefore(_weekStart.add(const Duration(days: 7)));

  void _shiftWeek(int direction) {
    final next = _weekStart.add(Duration(days: 7 * direction));
    if (direction < 0 && !_mondayOf(_today0).isBefore(next)) {
      // Clamp to today's week.
      setState(() => _weekStart = _mondayOf(_today0));
      return;
    }
    if (direction > 0 &&
        _weekStart.add(const Duration(days: 7)).isAfter(
              _mondayOf(_today0.add(const Duration(days: 30))),
            )) {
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

  bool _isDateSelected(DateTime date) =>
      _dates.any((d) => _dateKey(d) == _dateKey(date));

  /// Tapping a date card: a new date becomes selected and active; an
  /// already-selected (inactive) date becomes active. Tapping never
  /// deselects (the card's close button does that).
  Future<void> _onDateCardTap(DateTime date) async {
    final d = DateTime(date.year, date.month, date.day);
    if (!_isDateSelected(d)) {
      setState(() {
        _dates.add(d);
        _dates.sort();
        _activeDate = d;
      });
      await _load(d);
    } else if (_dateKey(d) != _activeKey) {
      await _switchDate(d);
    }
  }

  Future<void> _switchDate(DateTime date) async {
    final key = _dateKey(date);
    if (key == _activeKey) return;
    setState(() => _activeDate = date);
    await _load(date);
  }

  void _removeDate(DateTime date) {
    if (_dates.length <= 1) return;
    final key = _dateKey(date);
    setState(() {
      _dates.removeWhere((d) => _dateKey(d) == key);
      // Drops only this date's menus, load state and selections.
      _byDate.remove(key);
      if (key == _activeKey) {
        _activeDate = _dates.first;
      }
    });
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
    final byPublished =
        (a.publishedAt ?? '').compareTo(b.publishedAt ?? '');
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
      sum += _orderedItemQuantities(sel, entry.value)
          .values
          .fold<int>(0, (a, b) => a + b);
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
    if (perMeal == null) return const <MapEntry<MenuPublication, PublicationItem>>[];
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
  List<MenuPublication> _bookablePublications(
    _DateSelection sel,
    String meal,
  ) {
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

  bool _isSelected(MenuPublication publication) =>
      _sel.selectedMeals.contains((publication.mealType ?? '').toUpperCase());

  void _toggleMeal(MenuPublication publication) {
    final meal = (publication.mealType ?? '').toUpperCase();
    // A meal whose publications are all already booked cannot be
    // (re)selected for this date; a partially booked meal still can.
    if (_isMealFullyBooked(_activeKey, meal, _sel)) return;
    final sel = _sel;
    setState(() {
      if (!sel.selectedMeals.remove(meal)) {
        sel.selectedMeals.add(meal);
        sel.quantities.putIfAbsent(meal, () => <String, int>{});
      }
    });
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
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        );
      return;
    }
    _showReview();
  }

  /// Compact cart chips: one date chip and one meal-quantity chip per
  /// selected (date, meal) combination that has at least one item.
  List<String> get _cartChips {
    final chips = <String>[];
    for (final date in _dates) {
      final sel = _byDate[_dateKey(date)];
      if (sel == null) continue;
      var dateHasQty = false;
      final mealChips = <String>[];
      for (final meal in _mealOrder) {
        if (!sel.selectedMeals.contains(meal)) continue;
        final ordered = _orderedItemQuantities(sel, meal);
        if (ordered.isEmpty) continue;
        final qty = ordered.values.fold<int>(0, (a, b) => a + b);
        dateHasQty = true;
        mealChips.add('${_titleCase(meal)} · $qty');
      }
      if (dateHasQty) {
        chips.add(_dateKey(date));
        chips.addAll(mealChips);
      }
    }
    return chips;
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
            return Scaffold(
              backgroundColor: FxColors.surfaceContainerLowest,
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
                              onConfirm: () async {
                                setPageState(() => submitting = true);
                                final submitted = await _submitBookings();
                                if (!pageContext.mounted) return;
                                setPageState(() {
                                  outcomes = submitted;
                                  submitting = false;
                                });
                              },
                            )
                          : results.every((o) => o.ok)
                              ? _bookingSuccessView(pageContext, results)
                              : _bookingResultsView(pageContext, results),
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

  /// Top action row of the dedicated Review Order page.
  Widget _reviewTopBar(BuildContext pageContext) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 16, 4),
      child: Row(
        children: [
          IconButton(
            key: const Key('review_back'),
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(pageContext),
          ),
          TextButton(
            key: const Key('review_back_to_menu'),
            onPressed: () => Navigator.pop(pageContext),
            child: const Text('Back to menu'),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Review your order',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: FxText.headlineSm(),
            ),
          ),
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
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: FxColors.outlineVariant)),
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
                      style: FxText.titleSm(),
                    ),
                  ),
                  Text(
                    '₹${_money(_grandTotal)}',
                    key: const Key('review_total'),
                    style: FxText.title(),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Estimated total ₹${_money(_grandTotal)}',
                style: FxText.bodySm(color: FxColors.onSurfaceVariant),
              ),
              const SizedBox(height: 4),
              Text(
                'No booking has been placed yet — prices are for display only.',
                textAlign: TextAlign.center,
                style: FxText.bodySm(color: FxColors.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              FxPrimaryButton(
                key: const Key('review_confirm'),
                label: n == 1 ? 'Confirm 1 Booking' : 'Confirm $n Bookings',
                loading: submitting,
                onPressed: submitting || n == 0 ? null : onConfirm,
              ),
              const SizedBox(height: 10),
              Text(
                'Each meal is booked separately. Payment, if required for '
                'your booking, is completed right after it is placed.',
                textAlign: TextAlign.center,
                style: FxText.bodySm(),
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
    int qty(PublicationItem item) =>
        sel.quantities[meal]?[item.id ?? ''] ?? 0;
    // Lines across every publication of this meal, deduped by item id —
    // exactly what [_validCombos] counted, so the card is never empty.
    final lines = _orderedLines(sel, meal);
    final items = lines.map((line) => line.value).toList(growable: false);
    return FxCard(
      key: Key('review_card_${dateKey}_$meal'),
      padding: const EdgeInsets.all(16),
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
              ),
              const SizedBox(width: 8),
              _reviewPill(mealLabel),
              const Spacer(),
              IconButton(
                key: Key('review_remove_${dateKey}_$meal'),
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: () => _removeReviewCombo(date, meal, setPageState),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  if ((item.dietaryType ?? '').toUpperCase() == 'VEG') ...[
                    Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: const Color(0xFF16A34A),
                          width: 1.5,
                        ),
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: const Center(
                        child: Icon(
                          Icons.circle,
                          size: 6,
                          color: Color(0xFF16A34A),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      '${item.itemName ?? 'Item'} × ${qty(item)}',
                      style: FxText.body(),
                    ),
                  ),
                  Text(
                    '₹${_money(qty(item) * _priceOf(item))}',
                    style: FxText.bodySm(),
                  ),
                ],
              ),
            ),
          const Divider(height: 1),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              '₹${_money(_comboSubtotal(sel, meal))}',
              key: scopedKeys
                  ? Key('review_meal_total_${dateKey}_$meal')
                  : Key('review_meal_total_$meal'),
              style: FxText.titleSm(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _reviewPill(String text, {Key? key}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: FxColors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: FxColors.outlineVariant),
      ),
      child: Text(text, key: key, style: FxText.labelSm()),
    );
  }

  /// Shown when every attempted booking succeeded: how many were created
  /// and a Done action that closes the sheet. Bookings left in
  /// `PENDING_PAYMENT` additionally get a Pay action each.
  Widget _bookingSuccessView(
    BuildContext sheetContext,
    List<_SubmitOutcome> results,
  ) {
    final count = results.length;
    final unpaid = _unpaidOutcomes(results);
    return Column(
      key: const Key('booking_results'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const SizedBox(height: 8),
        const Icon(
          Icons.check_circle_rounded,
          color: FxColors.success,
          size: 52,
        ),
        const SizedBox(height: 14),
        Text(
          count == 1 ? '1 booking created' : '$count bookings created',
          textAlign: TextAlign.center,
          style: FxText.headlineSm(),
        ),
        const SizedBox(height: 6),
        Text(
          unpaid.isEmpty
              ? 'Your meals are booked.'
              : 'Payment is required to confirm your meal.',
          textAlign: TextAlign.center,
          style: FxText.bodySm(),
        ),
        if (unpaid.isNotEmpty) _paySection(unpaid),
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: FxPrimaryButton(
            key: const Key('booking_done'),
            label: 'Done',
            onPressed: () => Navigator.pop(sheetContext),
          ),
        ),
      ],
    );
  }

  /// Outcomes whose created booking still awaits payment.
  List<_SubmitOutcome> _unpaidOutcomes(List<_SubmitOutcome> results) {
    return results
        .where((o) => o.ok && (o.booking?.status ?? '') == 'PENDING_PAYMENT')
        .toList(growable: false);
  }

  /// One Pay button per booking awaiting payment — each booking is paid
  /// separately through its own Cashfree checkout.
  Widget _paySection(List<_SubmitOutcome> unpaid) {
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final outcome in unpaid)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: FxSecondaryButton(
                key: Key('pay_booking_${outcome.booking!.id}'),
                label: 'Pay ₹${_money(_bookingAmount(outcome.booking!))} · '
                    '${_labelFor(outcome.date)} · ${_titleCase(outcome.meal)}',
                onPressed: () => _openPayment(outcome.booking!),
              ),
            ),
        ],
      ),
    );
  }

  double _bookingAmount(FoodBooking booking) =>
      double.tryParse(booking.totalAmount ?? '') ?? 0;

  /// Opens the payment flow for one created booking and refreshes the
  /// booked markers afterwards (a paid booking moves to CONFIRMED).
  Future<void> _openPayment(FoodBooking booking) async {
    final paid = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => FoodPaymentScreen(
          booking: booking,
          foodService: _foodService,
        ),
      ),
    );
    if (!mounted) return;
    if (paid == true) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: const Text('Payment successful'),
            backgroundColor: FxColors.success,
            behavior: SnackBarBehavior.floating,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        );
    }
    await _loadBookings(force: true);
  }

  /// Shown when at least one booking failed: every attempt with its
  /// outcome, a summary, and Close. Failed meals keep their selections so
  /// they can be reviewed and retried; successful ones are already cleared.
  Widget _bookingResultsView(
    BuildContext sheetContext,
    List<_SubmitOutcome> results,
  ) {
    final okCount = results.where((o) => o.ok).length;
    final unpaid = _unpaidOutcomes(results);
    // How many publications were submitted per (date, meal): when a meal was
    // split across publications, each row must identify its own publication
    // (by its item names) instead of repeating the bare meal label.
    int groupCount(_SubmitOutcome outcome) => results
        .where(
          (o) =>
              _dateKey(o.date) == _dateKey(outcome.date) &&
              o.meal == outcome.meal,
        )
        .length;
    return Column(
      key: const Key('booking_results'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Booking results', style: FxText.headlineSm()),
        const SizedBox(height: 12),
        for (final outcome in results)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              key: Key(
                () {
                  final base = outcome.ok
                      ? 'booking_ok_${_dateKey(outcome.date)}_${outcome.meal}'
                      : 'booking_err_${_dateKey(outcome.date)}_${outcome.meal}';
                  return groupCount(outcome) > 1
                      ? '${base}_${outcome.publicationId}'
                      : base;
                }(),
              ),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  outcome.ok
                      ? Icons.check_circle_rounded
                      : Icons.error_outline_rounded,
                  size: 18,
                  color: outcome.ok ? FxColors.success : FxColors.error,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${_labelFor(outcome.date)} · ${_titleCase(outcome.meal)}'
                    '${groupCount(outcome) > 1 && outcome.itemNames.isNotEmpty ? ' · ${outcome.itemNames}' : ''}'
                    '${outcome.ok ? ' — Booked' : ' — ${outcome.error}'}',
                    style: FxText.bodySm(),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 4),
        Text(
          '$okCount of ${results.length} bookings created. The rest were '
          'not booked — their selections are still selected so you can '
          'try again.',
          style: FxText.bodySm(),
        ),
        if (unpaid.isNotEmpty) _paySection(unpaid),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FxSecondaryButton(
            label: 'Close',
            onPressed: () => Navigator.pop(sheetContext),
          ),
        ),
      ],
    );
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
        outcomes.add(_SubmitOutcome(
          date: date,
          meal: meal,
          publicationId: publicationId,
          ok: ok,
          error: ok
              ? null
              : result['error']?.toString() ??
                  'Unable to create your booking. Please try again.',
          itemNames: itemNames.join(', '),
          booking: ok && result['data'] is FoodBooking
              ? result['data'] as FoodBooking
              : null,
        ));
        if (ok && mounted) {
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
    final loading = active == null ||
        (active.isLoading && active.menus.isEmpty && active.error == null);
    final activeError = active?.error;
    final activeMenus = active?.menus ?? const <MenuPublication>[];
    return Scaffold(
      backgroundColor: FxColors.background,
      body: SafeArea(
        child: RefreshIndicator(
          color: FxColors.primary,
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
              else if (activeError != null)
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
              else ...[
                SliverToBoxAdapter(child: _mealSectionHeader()),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
                    child: Column(
                      children: [
                        for (final mealType in _mealOrder) ...[
                          _mealSection(mealType),
                          const SizedBox(height: 12),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          margin: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(
            color: FxColors.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(20),
            boxShadow: FxShadows.bottomNav,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.shopping_basket_rounded,
                    color: FxColors.primary,
                    size: 22,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '$_selectedDateMealCombinations '
                          '${_selectedDateMealCombinations == 1 ? 'meal' : 'meals'} · '
                          '$_totalQty ${_totalQty == 1 ? 'item' : 'items'}',
                          key: const Key('summary_combinations'),
                          style: FxText.titleSm(),
                        ),
                        Text(
                          'Estimated total ₹${_money(_grandTotal)}',
                          key: const Key('summary_total'),
                          style: FxText.bodySm(),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const Key('clear_cart'),
                    tooltip: 'Clear selection',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: _totalQty == 0 ? null : _confirmClearCart,
                  ),
                ],
              ),
              if (_cartChips.isNotEmpty) ...[
                const SizedBox(height: 8),
                SizedBox(
                  height: 28,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final chip in _cartChips) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: FxColors.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: FxColors.outlineVariant,
                            ),
                          ),
                          child: Text(chip, style: FxText.labelSm()),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 10),
              FxPrimaryButton(
                key: const Key('review_order'),
                label: 'Review Order',
                trailingIcon: Icons.arrow_forward_rounded,
                onPressed: _totalQty == 0 ? null : _onReviewTap,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Order Food / My Bookings capsule tabs at the top of the screen.
  /// Order Food is selected on this screen; My Bookings opens the history.
  Widget _tabs() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
      child: Row(
        children: [
          if (Navigator.canPop(context)) ...[
            IconButton(
              key: const Key('food_builder_back'),
              tooltip: 'Back',
              icon: const Icon(Icons.arrow_back_rounded,
                  color: FxColors.primary),
              onPressed: () => Navigator.maybePop(context),
            ),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: _tab(
              label: 'Order Food',
              icon: Icons.restaurant_rounded,
              selected: true,
              onTap: () {},
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _tab(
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

  Widget _tab({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(22),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? FxColors.primary : FxColors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(22),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 18,
              color: selected ? FxColors.onPrimary : FxColors.onSurface,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: FxText.titleSm(
                color: selected ? FxColors.onPrimary : FxColors.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Weekly date selector: calendar + "Choose a date" + week navigation,
  /// followed by horizontally scrollable date cards for the displayed week.
  Widget _chooseDateSection() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                key: const Key('choose_date_calendar'),
                icon: const Icon(
                  Icons.calendar_today_rounded,
                  color: FxColors.primary,
                ),
                onPressed: () =>
                    setState(() => _weekStart = _mondayOf(_today0)),
              ),
              Expanded(child: Text('Choose a date', style: FxText.title())),
              IconButton(
                key: const Key('choose_date_prev'),
                icon: const Icon(Icons.chevron_left_rounded),
                onPressed: _canPrevWeek ? () => _shiftWeek(-1) : null,
              ),
              Text(
                _weekRangeLabel,
                key: const Key('choose_date_range'),
                style: FxText.titleSm(),
              ),
              IconButton(
                key: const Key('choose_date_next'),
                icon: const Icon(Icons.chevron_right_rounded),
                onPressed: _canNextWeek ? () => _shiftWeek(1) : null,
              ),
            ],
          ),
          if (_bookingsError != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _bookingsError!,
                style: FxText.body(color: FxColors.error),
              ),
            ),
          const SizedBox(height: 8),
          SizedBox(
            height: 90,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final date in _weekDates) _dateCard(date),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// "Select meals" label above the Breakfast / Lunch / Dinner cards.
  Widget _mealSectionHeader() {
    return const Padding(
      padding: EdgeInsets.fromLTRB(20, 8, 20, 4),
      child: Align(
        alignment: Alignment.centerLeft,
        child: FxMetaLabel('Select meals'),
      ),
    );
  }

  Widget _dateCard(DateTime date) {
    final key = _dateKey(date);
    final selected = _isDateSelected(date);
    final active = key == _activeKey;
    final removable = selected && _dates.length > 1;
    final hasMenus = (_byDate[key]?.menus.isNotEmpty ?? false);
    final selColor = FxColors.onPrimary;
    final unselMute = FxColors.onSurfaceVariant;
    return Container(
      key: Key('date_chip_$key'),
      width: 64,
      height: 90,
      margin: const EdgeInsets.only(right: 8),
      decoration: BoxDecoration(
        color: selected ? FxColors.primary : FxColors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: selected
            ? (active
                ? Border.all(color: FxColors.onPrimary, width: 2)
                : null)
            : Border.all(color: FxColors.outlineVariant),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _onDateCardTap(date),
        child: Stack(
          children: [
            Padding(
              padding: active
                  ? const EdgeInsets.fromLTRB(6, 8, 6, 6)
                  : const EdgeInsets.fromLTRB(8, 10, 8, 8),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    DateFormat('EEE').format(date).toUpperCase(),
                    style: FxText.bodySm(
                      color: selected ? selColor : unselMute,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${date.day}',
                    style: FxText.headlineSm(
                      color: selected ? selColor : FxColors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    DateFormat('MMM').format(date),
                    style: FxText.bodySm(
                      color: selected ? selColor : unselMute,
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (hasMenus)
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: selected
                            ? FxColors.onPrimary
                            : FxColors.primary,
                      ),
                    ),
                ],
              ),
            ),
            if (selected)
              Positioned(
                top: 6,
                right: 6,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(0xFFF59E0B),
                  ),
                ),
              ),
            if (removable)
              Positioned(
                top: 2,
                left: 2,
                child: InkWell(
                  key: Key('date_remove_$key'),
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => _removeDate(date),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.close_rounded,
                      size: 12,
                      color: selected
                          ? FxColors.onPrimary
                          : FxColors.outline,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// One fixed Breakfast → Lunch → Dinner section for the active date.
  ///
  /// All three sections are always present so the reading order never
  /// changes; a meal that has no publication (or no items) renders its
  /// "No … published for this date." message instead of vanishing.
  Widget _mealSection(String mealType) {
    final mealLabel = _titleCase(mealType);
    // Every publication of this meal, in the same order the cart, the
    // review page and submission resolve — one section per meal slot.
    final publications = _publicationsFor(_sel, mealType);
    if (publications.isEmpty) {
      return FxCard(
        padding: const EdgeInsets.all(16),
        color: FxColors.surfaceContainerLow,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.soup_kitchen_rounded,
                  size: 18,
                  color: FxColors.primary,
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(mealLabel, style: FxText.title())),
              ],
            ),
            const SizedBox(height: 8),
            const Divider(height: 1),
            const SizedBox(height: 8),
            Text(
              'No ${mealLabel.toLowerCase()} published for this date.',
              style: FxText.bodySm(color: FxColors.onSurfaceVariant),
            ),
          ],
        ),
      );
    }
    return _mealCard(publications);
  }

  /// All items of [publications] as one flat list, deduped by item id so a
  /// duplicated id renders once (and can never duplicate a widget key).
  /// Items of an already-booked publication render without steppers.
  Widget _mealItems(List<MenuPublication> publications) {
    final children = <Widget>[];
    final seenIds = <String>{};
    for (var p = 0; p < publications.length; p++) {
      final publication = publications[p];
      final booked = _isPublicationBooked(_activeKey, publication);
      for (final item in publication.items) {
        final id = item.id ?? '';
        if (id.isNotEmpty && !seenIds.add(id)) continue;
        if (children.isNotEmpty) {
          children.add(const SizedBox(height: 10));
        }
        children.add(_itemRow(publication, item, booked: booked));
      }
      if (publications.length > 1 && p != publications.length - 1) {
        children.add(const SizedBox(height: 12));
        children.add(const Divider(height: 1));
        children.add(const SizedBox(height: 12));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  Widget _mealCard(List<MenuPublication> publications) {
    final first = publications.first;
    final meal = (first.mealType ?? '').toUpperCase();
    final selected = _isSelected(first);
    final mealLabel = _titleCase(first.mealType);
    final itemCount =
        publications.fold<int>(0, (sum, p) => sum + p.items.length);
    final hasItems = publications.any((p) => p.items.isNotEmpty);
    // A meal is only shown as booked when *every* publication of it is
    // already booked; otherwise its open publications stay orderable and
    // only the booked ones render their items as booked.
    if (_isMealFullyBooked(_activeKey, meal, _sel)) {
      return FxCard(
        padding: const EdgeInsets.all(16),
        color: FxColors.surfaceContainerLow,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.bookmark_added_rounded,
                  size: 20,
                  color: FxColors.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    mealLabel.isEmpty ? 'Menu' : mealLabel,
                    style: FxText.title(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Already booked for this date',
              style: FxText.bodySm(color: FxColors.outline),
            ),
          ],
        ),
      );
    }

    return FxCard(
      padding: const EdgeInsets.all(16),
      color: selected
          ? FxColors.surfaceContainerLowest
          : FxColors.surfaceContainerLow,
      showShadow: selected,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _toggleMeal(first),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: selected ? FxColors.primary : FxColors.outline,
                    size: 24,
                  ),
                  const SizedBox(width: 12),
                  const Icon(
                    Icons.soup_kitchen_rounded,
                    size: 18,
                    color: FxColors.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          mealLabel.isEmpty ? 'Menu' : mealLabel,
                          style: FxText.title(),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$itemCount ${itemCount == 1 ? 'item' : 'items'}',
                          style: FxText.bodySm(),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Divider(height: 1),
          const SizedBox(height: 8),
          if (!hasItems)
            Text(
              'No ${mealLabel.toLowerCase()} published for this date.',
              style: FxText.bodySm(color: FxColors.onSurfaceVariant),
            )
          else
            _mealItems(publications),
          ],
      ),
    );
  }

  Widget _itemRow(
    MenuPublication publication,
    PublicationItem item, {
    bool booked = false,
  }) {
    final available = _isAvailable(item);
    final meal = (publication.mealType ?? '').toUpperCase();
    final qty = _qty(meal, item.id ?? '');
    final price = item.price == null ? '' : '₹${_money(_priceOf(item))}';
    final isVeg = (item.dietaryType ?? '').toUpperCase() == 'VEG';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isVeg) ...[
          Container(
            key: Key('veg_mark_${item.id}'),
            width: 14,
            height: 14,
            margin: const EdgeInsets.only(top: 3),
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFF16A34A), width: 1.5),
              borderRadius: BorderRadius.circular(3),
            ),
            child: const Center(
              child: Icon(Icons.circle, size: 6, color: Color(0xFF16A34A)),
            ),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.itemName ?? 'Item',
                style: available && !booked
                    ? FxText.body()
                    : FxText.body(color: FxColors.outline),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if ((item.dietaryType ?? '').isNotEmpty)
                    FxPill(text: _titleCase(item.dietaryType)),
                  if (booked)
                    const FxPill(text: 'Booked')
                  else if (!available)
                    const FxPill(
                      text: 'Unavailable',
                      color: FxColors.error,
                      background: Color(0x1AB41340),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (price.isNotEmpty)
              Text(price, style: FxText.titleSm()),
            if (available && !booked) ...[
              const SizedBox(height: 4),
              Container(
                decoration: BoxDecoration(
                  color: FxColors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: FxColors.outlineVariant),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _stepButton(
                      icon: Icons.remove_rounded,
                      enabled: qty > 0,
                      onTap: () => _decrement(publication, item),
                    ),
                    SizedBox(
                      width: 28,
                      child: Center(
                        child: Text(
                          '$qty',
                          key: Key('food_booking_qty_${item.id}'),
                          style: FxText.titleSm(),
                        ),
                      ),
                    ),
                    _stepButton(
                      icon: Icons.add_rounded,
                      enabled: true,
                      filled: true,
                      onTap: () => _increment(publication, item),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _stepButton({
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
    bool filled = false,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: enabled ? onTap : null,
      child: Container(
        decoration: BoxDecoration(
          color: filled ? FxColors.primary : null,
          borderRadius: BorderRadius.circular(10),
          border: filled
              ? null
              : Border.all(
                  color: enabled
                      ? FxColors.primary
                      : FxColors.outlineVariant,
                ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(
            icon,
            size: 18,
            color: filled
                ? FxColors.onPrimary
                : (enabled ? FxColors.primary : FxColors.outlineVariant),
          ),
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
            child: const Icon(Icons.restaurant_menu_rounded,
                color: FxColors.outline, size: 40),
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

  Widget _errorView(String error, VoidCallback onRetry) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded,
                color: FxColors.error, size: 56),
            const SizedBox(height: 12),
            Text(error,
                textAlign: TextAlign.center,
                style: FxText.body(color: FxColors.error)),
            const SizedBox(height: 18),
            FxPrimaryButton(
                label: 'Try again',
                leadingIcon: Icons.refresh_rounded,
                onPressed: onRetry),
          ],
        ),
      ),
    );
  }
}
