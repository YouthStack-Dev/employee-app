import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../constants/app_theme.dart';
import '../constants/food_constants.dart';
import '../models/food_booking_model.dart';
import '../models/food_cancellation_request_model.dart';
import '../models/food_collection_model.dart';
import '../models/food_config_model.dart';
import '../models/food_timeline_model.dart';
import '../services/food_refund_sync.dart';
import '../services/food_service.dart';
import '../widgets/connectivity_widgets.dart';
import '../widgets/food_ui.dart';
import '../widgets/fx_widgets.dart';
import '../widgets/skeletons.dart';
import 'food_booking_history_screen.dart';
import 'food_payment_screen.dart';

/// The authenticated employee's MealFleet bookings with cancellation and
/// pickup details.
///
/// Web parity:
/// - CONFIRMED bookings cancel through a vendor-reviewed request carrying a
///   3..500 character reason and an `Idempotency-Key`.
/// - PENDING_PAYMENT bookings cancel directly.
/// - READY + CONFIRMED bookings expose pickup details (4-char box code,
///   collection status/timestamps, configured delivery window).
class FoodBookingsScreen extends StatefulWidget {
  const FoodBookingsScreen({super.key, this.foodService});

  /// Injectable for tests; defaults to the real [FoodService].
  final FoodService? foodService;

  @override
  State<FoodBookingsScreen> createState() => _FoodBookingsScreenState();
}

class _FoodBookingsScreenState extends State<FoodBookingsScreen>
    with WidgetsBindingObserver {
  late final FoodService _foodService;
  List<FoodBooking> _bookings = <FoodBooking>[];

  /// Delivery windows per meal type — shown on the booking cards so each
  /// booking says when its meal reaches the desk.
  final Map<String, ActiveDeliveryWindow> _deliveryWindows =
      <String, ActiveDeliveryWindow>{};

  /// Whether the office-scoped delivery-window fallback was attempted.
  bool _windowsOfficeFallbackTried = false;
  final Map<String, List<FoodCancellationRequest>> _requests =
      <String, List<FoodCancellationRequest>>{};
  bool _isLoading = true;
  String? _error;

  /// Monotonic tokens that make stale overlapping fetch results harmless.
  int _fetchGeneration = 0;
  int _windowsGeneration = 0;

  /// Client-side list filter: `upcoming` (default), `past` or `all`.
  String _filter = 'upcoming';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foodService = widget.foodService ?? FoodService();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refresh();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Vendor approvals and refund completion happen outside the app. Refresh
  /// when the user returns to the foreground so booking status and the latest
  /// cancellation decision are not left stale.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted && !_isLoading) {
      _fetch();
    }
  }

  /// Delivery windows per meal type ("8:00 AM – 9:30 AM"); failures are
  /// silent — the cards simply stay without timings.
  Future<void> _loadDeliveryWindows({String? officeId}) async {
    final generation = ++_windowsGeneration;
    final result = await _foodService.fetchActiveDeliveryWindows(
      officeId: officeId,
    );
    if (!mounted ||
        generation != _windowsGeneration ||
        result['success'] != true) {
      return;
    }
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

  /// Some deployments scope the windows by office: retry once with a
  /// booking's office when the tenant-wide query comes back empty.
  void _retryDeliveryWindowsForOffice(Iterable<FoodBooking> bookings) {
    if (_windowsOfficeFallbackTried || _deliveryWindows.isNotEmpty) return;
    for (final booking in bookings) {
      final officeId = (booking.officeId ?? '').trim();
      if (officeId.isEmpty) continue;
      _windowsOfficeFallbackTried = true;
      _loadDeliveryWindows(officeId: officeId);
      return;
    }
  }

  /// Reloads bookings (including pending refund reconciliation) and delivery
  /// windows together. Used by the Refresh pill, pull-to-refresh and startup.
  Future<void> _refresh() async {
    _windowsOfficeFallbackTried = false;
    await Future.wait([_fetch(), _loadDeliveryWindows()]);
  }

  Future<void> _fetch() async {
    final generation = ++_fetchGeneration;
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });

    for (var attempt = 0; attempt < 2; attempt++) {
      final result = await _foodService.fetchBookings();
      if (!mounted || generation != _fetchGeneration) return;

      if (result['success'] != true) {
        final fallback =
            result['error']?.toString() ??
            'Unable to load your food bookings. Please try again.';
        final accessAwareError = await _foodService.resolveAccessAwareError(
          fallback,
        );
        if (!mounted || generation != _fetchGeneration) return;
        setState(() {
          _isLoading = false;
          _bookings = <FoodBooking>[];
          _requests.clear();
          _error = accessAwareError;
        });
        return;
      }

      final data = result['data'];
      // Unpaid employee orders are intentionally not shown in My Bookings.
      // They appear only after the server confirms the payment and booking.
      final bookings = data is List
          ? data
                .whereType<FoodBooking>()
                .where((booking) => !booking.isPendingPayment)
                .toList(growable: false)
          : <FoodBooking>[];

      // Pull each booking's cancellation-request history (for status display).
      // Per-booking failures are non-fatal, mirroring useFoodBookings.
      final entries = await Future.wait(
        bookings.where((b) => (b.id ?? '').isNotEmpty).map((b) async {
          final id = b.id!;
          final res = await _foodService.fetchCancellationRequests(
            bookingId: id,
          );
          final rows = res['success'] == true && res['data'] is List
              ? (res['data'] as List)
                    .whereType<FoodCancellationRequest>()
                    .toList(growable: false)
              : const <FoodCancellationRequest>[];
          return MapEntry<String, List<FoodCancellationRequest>>(id, rows);
        }),
      );
      if (!mounted || generation != _fetchGeneration) return;

      // An approved cancellation on a still-confirmed booking may have a
      // gateway refund settled at Cashfree while the webhook was missed.
      // Reconcile it during load, then refetch bookings and requests once so
      // the card and refund state settle without a manual vendor action.
      if (attempt == 0) {
        final rowsById = <String, List<FoodCancellationRequest>>{
          for (final entry in entries) entry.key: entry.value,
        };
        final awaitingRefund = bookings.where((booking) {
          final id = booking.id;
          if (id == null || booking.status != 'CONFIRMED') return false;
          final request = _latestRequestFromRows(rowsById[id]);
          return (request?.status ?? '').trim().toUpperCase() == 'APPROVED';
        }).toList(growable: false);
        if (awaitingRefund.isNotEmpty) {
          final changed = await Future.wait(
            awaitingRefund.map((booking) async {
              final id = booking.id!;
              final refundResult = await _foodService.fetchBookingRefunds(
                bookingId: id,
              );
              if (refundResult['success'] != true ||
                  refundResult['data'] is! List) {
                return false;
              }
              final refunds = (refundResult['data'] as List)
                  .whereType<FoodRefund>()
                  .toList(growable: false);
              if (refunds.isEmpty) return false;
              return reconcilePendingGatewayRefunds(_foodService, refunds);
            }),
          );
          if (!mounted || generation != _fetchGeneration) return;
          if (changed.any((didChange) => didChange)) continue;
        }
      }

      setState(() {
        _isLoading = false;
        _bookings = bookings;
        _requests
          ..clear()
          ..addEntries(entries);
        _error = null;
      });
      _retryDeliveryWindowsForOffice(bookings);
      return;
    }
  }

  void _setFilter(String value) {
    if (_filter == value || !mounted) return;
    setState(() => _filter = value);
  }

  DateTime get _today {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  DateTime? _dateOf(FoodBooking booking) {
    final raw = booking.serviceDate;
    if (raw == null || raw.isEmpty) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return null;
    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  /// Upcoming: soonest first; past: most recent first; missing/unparseable
  /// dates stay visible in every filter.
  List<FoodBooking> get _visibleBookings {
    final today = _today;
    int byDateDesc(FoodBooking a, FoodBooking b) {
      final dateCmp = (b.serviceDate ?? '').compareTo(a.serviceDate ?? '');
      if (dateCmp != 0) return dateCmp;
      return (b.bookedAt ?? '').compareTo(a.bookedAt ?? '');
    }

    int byDateAsc(FoodBooking a, FoodBooking b) {
      final dateCmp = (a.serviceDate ?? '').compareTo(b.serviceDate ?? '');
      if (dateCmp != 0) return dateCmp;
      return (a.bookedAt ?? '').compareTo(b.bookedAt ?? '');
    }

    final undated = <FoodBooking>[];
    final upcoming = <FoodBooking>[];
    final past = <FoodBooking>[];
    for (final booking in _bookings) {
      if (booking.isPendingPayment) continue;
      final date = _dateOf(booking);
      if (date == null) {
        undated.add(booking);
      } else if (date.isBefore(today)) {
        past.add(booking);
      } else {
        upcoming.add(booking);
      }
    }
    upcoming.sort(byDateAsc);
    past.sort(byDateDesc);
    final ordered = <FoodBooking>[...undated, ...upcoming, ...past];
    if (_filter == 'upcoming') {
      return <FoodBooking>[...undated, ...upcoming];
    }
    if (_filter == 'past') {
      return <FoodBooking>[...undated, ...past];
    }
    return ordered;
  }

  FoodCancellationRequest? _latestRequest(String? bookingId) {
    if (bookingId == null) return null;
    return _latestRequestFromRows(_requests[bookingId]);
  }

  FoodCancellationRequest? _latestRequestFromRows(
    List<FoodCancellationRequest>? rows,
  ) {
    if (rows == null || rows.isEmpty) return null;
    // The API returns requests newest-first, but do not assume input order:
    // pick the newest parseable requested_at and keep server order on ties or
    // when timestamps are absent.
    FoodCancellationRequest? latest;
    DateTime? latestAt;
    for (final row in rows) {
      final parsed = DateTime.tryParse((row.requestedAt ?? '').trim());
      if (parsed != null && (latestAt == null || parsed.isAfter(latestAt))) {
        latest = row;
        latestAt = parsed;
      }
    }
    return latest ?? rows.first;
  }

  String _titleCase(String? value) {
    final v = (value ?? '').trim().replaceAll('_', ' ').toLowerCase();
    if (v.isEmpty) return '';
    return v
        .split(' ')
        .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  String _mealLabel(String? mealType) {
    final raw = (mealType ?? '').trim();
    if (raw.isEmpty) return '';
    return FoodConstants.mealLabel(raw);
  }

  String _statusLabel(String? status) {
    switch (status) {
      case 'PENDING_PAYMENT':
        return 'Pending payment';
      case 'CONFIRMED':
        return 'Confirmed';
      case 'CANCELLED':
        return 'Cancelled';
      default:
        final label = _titleCase(status);
        return label.isEmpty ? 'Unknown' : label;
    }
  }

  /// Booking status pill — web `STATUS_STYLES` (blue / amber / slate).
  Color _statusColor(String? status) {
    switch (status) {
      case 'PENDING_PAYMENT':
        return FoodColors.amber700;
      case 'CONFIRMED':
        return FoodColors.blue700;
      case 'CANCELLED':
        return FoodColors.slate500;
      default:
        return FoodColors.slate500;
    }
  }

  Color _statusBackground(String? status) {
    switch (status) {
      case 'PENDING_PAYMENT':
        return FoodColors.amber100;
      case 'CONFIRMED':
        return FoodColors.blue100;
      case 'CANCELLED':
        return FoodColors.slate100;
      default:
        return FoodColors.slate100;
    }
  }

  /// Fulfillment pill — web `FULFILLMENT_STYLES`.
  Color _fulfillmentColor(String? status) {
    switch ((status ?? '').toUpperCase()) {
      case 'NEW':
      case 'READY':
        return FoodColors.blue600;
      case 'ACCEPTED':
        return FoodColors.indigo600;
      case 'PREPARING':
        return FoodColors.amber600;
      case 'COMPLETED':
        return FoodColors.slate500;
      case 'CANCELLED':
        return FoodColors.rose500;
      default:
        return FoodColors.slate500;
    }
  }

  Color _fulfillmentBackground(String? status) {
    switch ((status ?? '').toUpperCase()) {
      case 'NEW':
      case 'READY':
        return FoodColors.blue50;
      case 'ACCEPTED':
        return FoodColors.indigo50;
      case 'PREPARING':
        return FoodColors.amber50;
      case 'COMPLETED':
        return FoodColors.slate50;
      case 'CANCELLED':
        return FoodColors.rose50;
      default:
        return FoodColors.slate100;
    }
  }

  String _formatServiceDate(String? isoDate) {
    final parsed = isoDate == null ? null : DateTime.tryParse(isoDate);
    if (parsed == null) return isoDate ?? '';
    return DateFormat('yyyy-MM-dd').format(parsed);
  }

  String _totalOf(FoodBooking booking) {
    final raw = booking.totalAmount;
    if (raw == null || raw.isEmpty) return '';
    final parsed = double.tryParse(raw);
    return parsed == null ? raw : parsed.toStringAsFixed(2);
  }

  String _shortId(String? id) {
    final value = (id ?? '').trim();
    if (value.isEmpty) return '';
    return value.length <= 8 ? value : value.substring(0, 8);
  }

  String _itemLine(FoodBookingItem item) {
    final name = (item.itemName ?? '').trim();
    final label = name.isEmpty ? 'Item' : name;
    return item.quantity == null ? label : '$label × ${item.quantity}';
  }

  /// Separate payer/payment state from the booking status so employees can
  /// tell company-paid, free and employee-paid orders apart at a glance.
  Widget? _paymentPill(FoodBooking booking) {
    if (booking.isCancelled) return null;
    if (booking.isCompanyPaid) {
      return FxPill(
        text: 'Paid by company',
        color: FoodColors.green700,
        background: FoodColors.green50,
        icon: Icons.business_center_rounded,
      );
    }
    if (booking.paymentCompleted) {
      return FxPill(
        text: 'Paid',
        color: FoodColors.green700,
        background: FoodColors.green50,
        icon: Icons.check_circle_rounded,
      );
    }
    if (booking.hasZeroTotal && booking.isConfirmed) {
      return FxPill(
        text: 'No payment due',
        color: FoodColors.green700,
        background: FoodColors.green50,
        icon: Icons.check_circle_rounded,
      );
    }
    if (booking.requiresPayment) {
      return FxPill(
        text: 'Payment required',
        color: FoodColors.amber700,
        background: FoodColors.amber100,
        icon: Icons.lock_clock_rounded,
      );
    }
    return null;
  }

  Future<void> _openCancel(FoodBooking booking) async {
    final done = await showDialog<bool>(
      context: context,
      builder: (_) =>
          _CancelBookingDialog(foodService: _foodService, booking: booking),
    );
    if (done == true && mounted) {
      FxSnackbar.showSuccess(
        context,
        booking.status == 'CONFIRMED'
            ? 'Cancellation request submitted'
            : 'Booking cancelled',
      );
      await _fetch();
    }
  }

  Future<void> _openPickup(FoodBooking booking) {
    return showDialog<void>(
      context: context,
      builder: (_) =>
          _FoodCollectionDialog(foodService: _foodService, booking: booking),
    );
  }

  Future<void> _openHistory(FoodBooking booking) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => FoodBookingHistoryScreen(
          booking: booking,
          foodService: _foodService,
        ),
      ),
    );
    if (mounted) await _fetch();
  }

  /// Opens the employee payment flow for a pending booking. The list is
  /// refreshed on return either way because the server owns payment and
  /// booking state.
  Future<void> _openPay(FoodBooking booking) async {
    final result = await Navigator.of(context).push<Object?>(
      MaterialPageRoute(
        builder: (_) =>
            FoodPaymentScreen(booking: booking, foodService: _foodService),
      ),
    );
    if (!mounted) return;

    final succeeded =
        result == true || (result is FoodPaymentResult && result.succeeded);
    if (succeeded) {
      FxSnackbar.showSuccess(context, 'Payment successful');
    }
    await _fetch();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visibleBookings;
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            // Web shell tabs (no banner): Order Food goes back to ordering.
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 20, 6),
              child: Row(
                children: [
                  if (Navigator.canPop(context)) ...[
                    IconButton(
                      tooltip: 'Back',
                      icon: const Icon(
                        Icons.arrow_back_rounded,
                        color: FoodColors.slate700,
                      ),
                      onPressed: () => Navigator.pop(context),
                    ),
                    const SizedBox(width: 4),
                  ],
                  Expanded(
                    child: FoodShellTab(
                      label: 'Order Food',
                      icon: Icons.restaurant_rounded,
                      selected: false,
                      onTap: () => Navigator.maybePop(context),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FoodShellTab(
                      label: 'My Bookings',
                      icon: Icons.receipt_long_rounded,
                      selected: true,
                      onTap: () {},
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                color: FoodColors.blue600,
                onRefresh: _refresh,
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverToBoxAdapter(child: _topBar()),
                    SliverToBoxAdapter(child: _filterRow()),
                    if (_isLoading && _bookings.isEmpty)
                      const SliverPadding(
                        padding: EdgeInsets.fromLTRB(20, 8, 20, 24),
                        sliver: SliverList(
                          delegate: SliverChildListDelegate.fixed([
                            SkeletonRideCard(),
                            SizedBox(height: 8),
                            SkeletonRideCard(),
                            SizedBox(height: 8),
                            SkeletonRideCard(),
                          ]),
                        ),
                      )
                    else if (_error != null)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _errorView(_error!, _fetch),
                      )
                    else if (visible.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _emptyState(),
                      )
                    else
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                        sliver: SliverList(
                          delegate: SliverChildBuilderDelegate(
                            (context, i) => Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: _bookingCard(visible[i], index: i),
                            ),
                            childCount: visible.length,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// "My meal bookings" heading of the history tab (web content heading).
  Widget _topBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
      child: Text(
        'My meal bookings',
        key: const Key('my_bookings_title'),
        style: FxText.headlineSm(color: FoodColors.slate900),
      ),
    );
  }

  Widget _filterRow() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _filterPill(
            key: const Key('filter_upcoming'),
            label: 'Upcoming',
            selected: _filter == 'upcoming',
            onTap: () => _setFilter('upcoming'),
          ),
          _filterPill(
            key: const Key('filter_past'),
            label: 'Past',
            selected: _filter == 'past',
            onTap: () => _setFilter('past'),
          ),
          _filterPill(
            key: const Key('filter_all'),
            label: 'All',
            selected: _filter == 'all',
            onTap: () => _setFilter('all'),
          ),
          _filterPill(
            key: const Key('filter_refresh'),
            label: 'Refresh',
            selected: false,
            icon: _isLoading ? null : Icons.refresh_rounded,
            trailing: _isLoading
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      key: Key('filter_refresh_spinner'),
                      strokeWidth: 2,
                      color: FoodColors.slate600,
                    ),
                  )
                : null,
            onTap: _isLoading ? null : _refresh,
          ),
        ],
      ),
    );
  }

  Widget _filterPill({
    Key? key,
    required String label,
    required bool selected,
    required VoidCallback? onTap,
    IconData? icon,
    Widget? trailing,
  }) {
    final foreground = selected ? Colors.white : FoodColors.slate600;
    return Material(
      key: key,
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? FoodColors.blue600 : FoodColors.slate100,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 14, color: foreground),
                const SizedBox(width: 6),
              ],
              Text(label, style: FxText.titleSm(color: foreground)),
              if (trailing != null) ...[
                const SizedBox(width: 6),
                trailing,
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _meta(
    IconData icon,
    Color color,
    String text, {
    Color textColor = FoodColors.slate600,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 6),
        Text(text, style: FxText.titleSm(color: textColor)),
      ],
    );
  }

  Widget _bookingCard(FoodBooking booking, {required int index}) {
    final statusLabel = _statusLabel(booking.status);
    final dateText = _formatServiceDate(booking.serviceDate);
    final mealType = _mealLabel(booking.mealType);
    final boxCode = (booking.boxCode ?? '').trim();
    final fulfillment = _titleCase(booking.fulfillmentStatus);
    final items = booking.items;
    final total = _totalOf(booking);
    final shortId = _shortId(booking.id);
    final request = _latestRequest(booking.id);
    final requestStatus = (request?.status ?? '').toUpperCase();
    final hasActiveRequest =
        requestStatus == 'PENDING' || requestStatus == 'APPROVED';
    final isCompleted =
        (booking.fulfillmentStatus ?? '').trim().toUpperCase() == 'COMPLETED' ||
        (booking.collectionStatus ?? '').trim().toUpperCase() == 'COLLECTED';
    final canCancel =
        (booking.status == 'CONFIRMED' ||
            booking.status == 'PENDING_PAYMENT') &&
        !hasActiveRequest &&
        !isCompleted;
    final canPickup =
        booking.status == 'CONFIRMED' && booking.fulfillmentStatus == 'READY';
    final canPay = booking.requiresPayment && (booking.id ?? '').isNotEmpty;
    final canHistory = (booking.id ?? '').trim().isNotEmpty;
    final paymentPill = _paymentPill(booking);

    final footer = <String>[
      if (total.isNotEmpty) 'Total ₹$total',
      if (shortId.isNotEmpty && !booking.requiresPayment) 'Booking $shortId',
    ].join(' · ');

    // Delivery window of this booking's meal, when configured.
    final window =
        _deliveryWindows[(booking.mealType ?? '').trim().toUpperCase()];
    final deliveryTiming = window == null
        ? null
        : 'Delivery ${foodClockLabel(window.windowStart)} – '
              '${foodClockLabel(window.windowEnd)}';

    return FxCard(
      key: Key('booking_card_$index'),
      padding: const EdgeInsets.all(16),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: FoodColors.slate100),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 14,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (dateText.isNotEmpty)
                      _meta(
                        Icons.calendar_today_rounded,
                        FoodColors.blue600,
                        dateText,
                        textColor: FoodColors.slate900,
                      ),
                    if (mealType.isNotEmpty)
                      _meta(
                        Icons.soup_kitchen_rounded,
                        FoodColors.indigo600,
                        mealType,
                      ),
                    if (deliveryTiming != null)
                      _meta(
                        Icons.schedule_rounded,
                        FoodColors.sky600,
                        deliveryTiming,
                        textColor: FoodColors.slate500,
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FxPill(
                text: statusLabel,
                color: _statusColor(booking.status),
                background: _statusBackground(booking.status),
              ),
              if (fulfillment.isNotEmpty)
                FxPill(
                  text: fulfillment,
                  color: _fulfillmentColor(booking.fulfillmentStatus),
                  background: _fulfillmentBackground(booking.fulfillmentStatus),
                ),
              if (paymentPill != null) paymentPill,
              if (boxCode.isNotEmpty && !booking.requiresPayment)
                FxPill(
                  text: 'Box $boxCode',
                  color: FoodColors.indigo700,
                  background: FoodColors.indigo50,
                ),
            ],
          ),
          if (items.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              items.map(_itemLine).join(' · '),
              style: FxText.bodySm(color: FoodColors.slate500),
            ),
          ],
          if (footer.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(footer, style: FxText.titleSm(color: FoodColors.slate900)),
          ],
          if (request != null) ...[
            const SizedBox(height: 10),
            _cancellationStatus(request, booking),
          ],
          if (canPay || canCancel || canPickup || canHistory) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (canPay)
                  FoodOutlineButton(
                    key: Key('pay_booking_${booking.id}'),
                    label: total.isEmpty ? 'Pay now' : 'Pay ₹$total',
                    icon: Icons.lock_rounded,
                    borderColor: FoodColors.green200,
                    foreground: FoodColors.green700,
                    height: 34,
                    onPressed: () => _openPay(booking),
                  ),
                if (canPickup)
                  FoodOutlineButton(
                    key: Key('pickup_booking_${booking.id}'),
                    label: 'Pickup',
                    icon: Icons.confirmation_number_outlined,
                    borderColor: FoodColors.blue200,
                    foreground: FoodColors.blue700,
                    height: 34,
                    onPressed: () => _openPickup(booking),
                  ),
                if (canCancel)
                  FoodOutlineButton(
                    key: Key('cancel_booking_${booking.id}'),
                    label: 'Cancel',
                    icon: Icons.block_rounded,
                    borderColor: FoodColors.rose200,
                    foreground: FoodColors.rose600,
                    height: 34,
                    onPressed: () => _openCancel(booking),
                  ),
                if (canHistory)
                  FoodOutlineButton(
                    key: Key('history_booking_${booking.id}'),
                    label: 'History',
                    icon: Icons.history_rounded,
                    borderColor: FoodColors.slate200,
                    foreground: FoodColors.slate700,
                    height: 34,
                    onPressed: () => _openHistory(booking),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _cancellationStatus(
    FoodCancellationRequest request,
    FoodBooking booking,
  ) {
    final status = (request.status ?? '').toUpperCase();
    final pending = status == 'PENDING';
    final approved = status == 'APPROVED';
    final rejected = status == 'REJECTED';
    final color = pending
        ? FoodColors.amber700
        : approved
        ? FoodColors.blue700
        : rejected
        ? FoodColors.rose700
        : FoodColors.slate500;
    final background = pending
        ? FoodColors.amber50
        : approved
        ? FoodColors.blue50
        : rejected
        ? FoodColors.rose50
        : FoodColors.slate100;
    final awaitingRefund = approved && booking.status == 'CONFIRMED';
    final label = pending
        ? 'Cancellation pending · awaiting vendor review'
        : awaitingRefund
        ? 'Cancellation approved · refund processing'
        : 'Cancellation ${status.toLowerCase()}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FxPill(text: label, color: color, background: background),
        if ((request.vendorResponse ?? '').trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            'Vendor: ${request.vendorResponse!.trim()}',
            style: FxText.bodySm(color: FoodColors.slate500),
          ),
        ],
      ],
    );
  }

  String get _emptyMessage {
    if (_bookings.isEmpty) return 'No food orders yet';
    switch (_filter) {
      case 'upcoming':
        return 'No upcoming bookings';
      case 'past':
        return 'No past bookings';
      default:
        return 'No bookings match this filter';
    }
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
              Icons.receipt_long_rounded,
              color: FxColors.outline,
              size: 40,
            ),
          ),
          const SizedBox(height: 18),
          Text(_emptyMessage, style: FxText.headlineSm()),
          const SizedBox(height: 4),
          Text(
            _bookings.isEmpty
                ? 'Your booked meals will appear here.'
                : 'Try another filter to see your other bookings.',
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
            const Icon(
              Icons.error_outline_rounded,
              color: FxColors.error,
              size: 56,
            ),
            const SizedBox(height: 12),
            Text(
              error,
              textAlign: TextAlign.center,
              style: FxText.body(color: FxColors.error),
            ),
            const SizedBox(height: 18),
            FxPrimaryButton(
              label: 'Try again',
              leadingIcon: Icons.refresh_rounded,
              onPressed: onRetry,
            ),
          ],
        ),
      ),
    );
  }
}

/// Cancel dialog.
///
/// CONFIRMED bookings submit a vendor-reviewed cancellation request with a
/// mandatory 3..500 character reason; PENDING_PAYMENT bookings cancel
/// immediately without a reason.
class _CancelBookingDialog extends StatefulWidget {
  const _CancelBookingDialog({
    required this.foodService,
    required this.booking,
  });

  final FoodService foodService;
  final FoodBooking booking;

  @override
  State<_CancelBookingDialog> createState() => _CancelBookingDialogState();
}

class _CancelBookingDialogState extends State<_CancelBookingDialog> {
  final TextEditingController _reasonController = TextEditingController();
  bool _isSubmitting = false;
  String? _error;

  bool get _isConfirmed => widget.booking.status == 'CONFIRMED';

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  String get _dateLabel {
    final raw = widget.booking.serviceDate;
    final parsed = raw == null ? null : DateTime.tryParse(raw);
    return parsed == null
        ? (raw ?? '')
        : DateFormat('yyyy-MM-dd').format(parsed);
  }

  Future<void> _submit() async {
    final reason = _reasonController.text.trim();
    if (_isConfirmed && reason.length < 3) {
      setState(() => _error = 'Please provide at least 3 characters.');
      return;
    }
    final id = (widget.booking.id ?? '').trim();
    if (id.isEmpty) {
      setState(() => _error = 'Booking not found.');
      return;
    }
    setState(() {
      _isSubmitting = true;
      _error = null;
    });
    final result = _isConfirmed
        ? await widget.foodService.requestCancellation(
            bookingId: id,
            reason: reason,
          )
        : await widget.foodService.cancelBooking(bookingId: id);
    if (!mounted) return;
    if (result['success'] == true) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _isSubmitting = false;
      _error =
          result['error']?.toString() ??
          'Unable to cancel your booking. Please try again.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final booking = widget.booking;
    final meal = FoodConstants.mealLabel(booking.mealType);
    final total = booking.totalAmount;
    final reason = _reasonController.text.trim();
    final reasonOk = !_isConfirmed || reason.length >= 3;
    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _isConfirmed ? 'Request cancellation' : 'Cancel booking',
                      style: FxText.headlineSm(color: FoodColors.slate900),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: FoodColors.slate400,
                    ),
                    onPressed: _isSubmitting
                        ? null
                        : () => Navigator.pop(context, false),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: FoodColors.slate100),
            Flexible(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: FoodColors.slate50,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: FoodColors.slate100),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              [
                                _dateLabel,
                                meal,
                              ].where((s) => s.isNotEmpty).join(' · '),
                              style: FxText.titleSm(color: FoodColors.slate900),
                            ),
                            if (booking.items.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                booking.items
                                    .map(
                                      (it) =>
                                          '${it.itemName ?? 'Item'} × ${it.quantity ?? 1}',
                                    )
                                    .join(' · '),
                                style: FxText.bodySm(
                                  color: FoodColors.slate500,
                                ),
                              ),
                            ],
                            if (total != null && total.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                'Total ₹$total',
                                style: FxText.bodySm(
                                  color: FoodColors.slate500,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (_isConfirmed) ...[
                        const SizedBox(height: 14),
                        FxTextField(
                          key: const Key('cancel_reason_field'),
                          controller: _reasonController,
                          label: 'Reason for cancellation',
                          hint: 'e.g. I will be out of office',
                          maxLines: 3,
                          maxLength: 500,
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'At least 3 characters. The food vendor reviews your '
                          'request before the meal is cancelled.',
                          style: FxText.bodySm(color: FoodColors.slate400),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: FoodColors.amber50,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: FoodColors.amber100),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              Icons.info_outline_rounded,
                              size: 16,
                              color: FoodColors.amber600,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _isConfirmed
                                    ? 'Your request will be sent to the vendor '
                                          'for review. The meal is cancelled only '
                                          'after approval.'
                                    : booking.isCompanyPaid ||
                                          booking.hasZeroTotal
                                    ? 'This booking will be cancelled '
                                          'immediately.'
                                    : 'This booking will be cancelled. If you '
                                          'already paid, contact your food '
                                          'vendor about a refund.',
                                style: FxText.bodySm(
                                  color: FoodColors.amber800,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          key: const Key('cancel_error'),
                          style: FxText.bodySm(color: FoodColors.rose600),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            const Divider(height: 1, color: FoodColors.slate100),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: FoodColors.slate700,
                        side: const BorderSide(color: FoodColors.slate200),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        textStyle: FxText.titleSm(color: FoodColors.slate700),
                      ),
                      onPressed: _isSubmitting
                          ? null
                          : () => Navigator.pop(context, false),
                      child: const Text('Keep booking'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton(
                      key: const Key('cancel_confirm'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: FoodColors.rose600,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        textStyle: FxText.titleSm(color: Colors.white),
                      ),
                      onPressed: _isSubmitting || !reasonOk ? null : _submit,
                      child: Text(
                        _isSubmitting
                            ? 'Submitting…'
                            : (_isConfirmed
                                  ? 'Request cancellation'
                                  : 'Cancel booking'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pickup / collection dialog for a READY order.
///
/// Shows the 4-character box code from the booking, the configured delivery
/// window for the meal slot (when present), and pickup status/timestamps from
/// `GET /bookings/{id}/collection`.
class _FoodCollectionDialog extends StatefulWidget {
  const _FoodCollectionDialog({
    required this.foodService,
    required this.booking,
  });

  final FoodService foodService;
  final FoodBooking booking;

  @override
  State<_FoodCollectionDialog> createState() => _FoodCollectionDialogState();
}

class _FoodCollectionDialogState extends State<_FoodCollectionDialog> {
  bool _isLoading = true;
  String? _error;
  FoodCollection? _collection;
  ActiveDeliveryWindow? _deliveryWindow;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final id = (widget.booking.id ?? '').trim();
    setState(() {
      _isLoading = true;
      _error = null;
    });

    final results = await Future.wait([
      id.isEmpty
          ? Future<Map<String, dynamic>>.value({
              'success': false,
              'error': 'Booking not found.',
            })
          : widget.foodService.fetchCollection(bookingId: id),
      widget.foodService.fetchActiveDeliveryWindows(),
    ]);
    if (!mounted) return;

    final collectionResult = results[0];
    final windowsResult = results[1];

    FoodCollection? collection;
    String? error;
    if (collectionResult['success'] == true &&
        collectionResult['data'] is FoodCollection) {
      collection = collectionResult['data'] as FoodCollection;
    } else {
      error =
          collectionResult['error']?.toString() ??
          'Unable to load pickup details. Please try again.';
    }

    ActiveDeliveryWindow? window;
    if (windowsResult['success'] == true && windowsResult['data'] is List) {
      final meal = (widget.booking.mealType ?? '').trim().toUpperCase();
      for (final row in windowsResult['data'] as List) {
        if (row is ActiveDeliveryWindow &&
            (row.mealType ?? '').trim().toUpperCase() == meal) {
          window = row;
          break;
        }
      }
    }

    setState(() {
      _isLoading = false;
      _collection = collection;
      _error = error;
      _deliveryWindow = window;
    });
  }

  String _fmtTime(String? iso) {
    if (iso == null || iso.isEmpty) return '—';
    final parsed = DateTime.tryParse(iso);
    if (parsed == null) return iso;
    return DateFormat('h:mm a').format(parsed.toLocal());
  }

  String _fmtClock(String? value) => foodClockLabel(value);

  /// Pickup status pill — web `STATUS_STYLE` (amber / blue / rose / slate).
  ({String label, Color color, Color background})? _statusInfo(String? status) {
    switch ((status ?? '').toUpperCase()) {
      case 'PENDING':
        return (
          label: 'Waiting for pickup',
          color: FoodColors.amber700,
          background: FoodColors.amber100,
        );
      case 'COLLECTED':
        return (
          label: 'Collected',
          color: FoodColors.blue700,
          background: FoodColors.blue100,
        );
      case 'NO_SHOW':
        return (
          label: 'No show',
          color: FoodColors.rose700,
          background: FoodColors.rose100,
        );
      case 'CANCELLED':
        return (
          label: 'Cancelled',
          color: FoodColors.slate500,
          background: FoodColors.slate100,
        );
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final booking = widget.booking;
    final boxCode = (booking.boxCode ?? '').trim();
    final meal = FoodConstants.mealLabel(booking.mealType);
    final statusInfo = _statusInfo(_collection?.status);
    final collection = _collection;
    final window = _deliveryWindow;

    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header — blue-tinted, like the web pickup modal.
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              decoration: const BoxDecoration(
                color: FoodColors.blue50,
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: FoodColors.blue600,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.inventory_2_rounded,
                      size: 16,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Pickup your meal',
                          style: FxText.headlineSm(color: FoodColors.slate900),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            booking.serviceDate ?? '',
                            meal,
                            if (boxCode.isNotEmpty) 'Box $boxCode',
                          ].where((s) => s.isNotEmpty).join(' · '),
                          style: FxText.bodySm(color: FoodColors.slate600),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: FoodColors.slate400,
                    ),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (boxCode.isNotEmpty) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [FoodColors.indigo50, FoodColors.blue50],
                          ),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: FoodColors.indigo300,
                            width: 2,
                          ),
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
                                size: 20,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 6,
                                    children: [
                                      Text(
                                        'Your box code:',
                                        style: FxText.titleSm(
                                          color: FoodColors.indigo900,
                                        ),
                                      ),
                                      Text(
                                        boxCode,
                                        key: const Key('collection_box_code'),
                                        style: FxText.headlineLg(
                                          color: FoodColors.indigo900,
                                        ).copyWith(letterSpacing: 4),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Find your meal box by this code at the '
                                    'delivery desk',
                                    style: FxText.bodySm(
                                      color: FoodColors.indigo800,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (window != null) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: FoodColors.sky50,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: FoodColors.sky100),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.local_shipping_rounded,
                                  size: 16,
                                  color: FoodColors.sky600,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'DELIVERY WINDOW',
                                  style: FxText.labelSm(
                                    color: FoodColors.sky700,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${_fmtClock(window.windowStart)} – '
                              '${_fmtClock(window.windowEnd)}',
                              style: FxText.title(color: FoodColors.slate900),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '$meal is delivered to your desk during this '
                              'window.',
                              style: FxText.bodySm(color: FoodColors.slate600),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_isLoading)
                      const Row(
                        children: [
                          SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          SizedBox(width: 10),
                          Text('Loading pickup details…'),
                        ],
                      )
                    else if (_error != null)
                      Text(
                        _error!,
                        key: const Key('collection_error'),
                        style: FxText.bodySm(color: FoodColors.rose600),
                      )
                    else if (collection != null) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: FoodColors.blue50.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: FoodColors.blue100),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.schedule_rounded,
                                  size: 16,
                                  color: FoodColors.blue600,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'PICKUP STATUS',
                                  style: FxText.labelSm(
                                    color: FoodColors.blue700,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            if (statusInfo != null)
                              FxPill(
                                text: statusInfo.label,
                                color: statusInfo.color,
                                background: statusInfo.background,
                              ),
                          ],
                        ),
                      ),
                      if ((collection.collectedAt ?? '').isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Collected at ${_fmtTime(collection.collectedAt)}',
                          style: FxText.bodySm(color: FoodColors.slate500),
                        ),
                      ],
                      if ((collection.noShowAt ?? '').isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Marked no-show at ${_fmtTime(collection.noShowAt)}',
                          style: FxText.bodySm(color: FoodColors.rose600),
                        ),
                      ],
                      if ((collection.collectionDeadline ?? '').isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Collection deadline '
                          '${_fmtTime(collection.collectionDeadline)}',
                          style: FxText.bodySm(color: FoodColors.slate500),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.pop(context),
                  style: TextButton.styleFrom(
                    foregroundColor: FoodColors.slate700,
                    textStyle: FxText.titleSm(color: FoodColors.slate700),
                  ),
                  child: const Text('Close'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
