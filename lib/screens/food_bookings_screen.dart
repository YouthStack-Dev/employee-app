import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../constants/app_theme.dart';
import '../models/food_booking_model.dart';
import '../services/food_service.dart';
import '../widgets/fx_widgets.dart';
import '../widgets/skeletons.dart';

/// The authenticated employee's MealFleet bookings (read-only).
///
/// Follows the `AnnouncementsScreen` state pattern: skeleton → error →
/// empty → list, with pull-to-refresh. Status labels/colors are mapped
/// locally so no shared theme code changes.
class FoodBookingsScreen extends StatefulWidget {
  const FoodBookingsScreen({super.key, this.foodService});

  /// Injectable for tests; defaults to the real [FoodService].
  final FoodService? foodService;

  @override
  State<FoodBookingsScreen> createState() => _FoodBookingsScreenState();
}

class _FoodBookingsScreenState extends State<FoodBookingsScreen> {
  /// Screen background (#F8FAFC) — kept local so no shared theme changes.
  static const Color _screenBackground = Color(0xFFF8FAFC);

  /// Active filter pill (#2554FF) with white text.
  static const Color _activeFilter = Color(0xFF2554FF);
  static const Color _blueText = Color(0xFF2554FF);
  static const Color _softBlue = Color(0x1A2554FF);
  static const Color _amberText = Color(0xFFB45309);
  static const Color _softAmber = Color(0x1AF59E0B);
  static const Color _softRose = Color(0x1AF43F5E);

  late final FoodService _foodService;
  List<FoodBooking> _bookings = [];
  bool _isLoading = true;
  String? _error;

  /// Client-side list filter: `upcoming` (default), `past` or `all`.
  /// Switching it never issues a request — only [_fetch] does.
  String _filter = 'upcoming';

  @override
  void initState() {
    super.initState();
    _foodService = widget.foodService ?? FoodService();
    WidgetsBinding.instance.addPostFrameCallback((_) => _fetch());
  }

  Future<void> _fetch() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    final result = await _foodService.fetchBookings();
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      if (result['success'] == true) {
        final data = result['data'];
        _bookings = data is List
            ? data.whereType<FoodBooking>().toList()
            : <FoodBooking>[];
        _error = null;
      } else {
        _bookings = <FoodBooking>[];
        _error = result['error']?.toString() ??
            'Unable to load your food bookings. Please try again.';
      }
    });
  }

  /// Filter change only — never triggers a fetch.
  void _setFilter(String value) {
    if (_filter == value || !mounted) return;
    setState(() => _filter = value);
  }

  DateTime get _today {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  /// Calendar date of [booking], or null when `serviceDate` is missing or
  /// unparseable. The time-of-day is stripped so comparisons use calendar
  /// dates, not timestamps.
  DateTime? _dateOf(FoodBooking booking) {
    final raw = booking.serviceDate;
    if (raw == null || raw.isEmpty) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return null;
    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  /// Bookings matching the active filter.
  ///
  /// Bookings with a missing or unparseable `serviceDate` are kept in
  /// **every** filter: they cannot be proven past or future, and silently
  /// dropping them would lose real data.
  List<FoodBooking> get _visibleBookings {
    if (_filter == 'all') return _bookings;
    final today = _today;
    return _bookings.where((booking) {
      final date = _dateOf(booking);
      if (date == null) return true;
      return _filter == 'upcoming' ? !date.isBefore(today) : date.isBefore(today);
    }).toList(growable: false);
  }

  String _titleCase(String? value) {
    final v = (value ?? '').trim().replaceAll('_', ' ').toLowerCase();
    if (v.isEmpty) return '';
    return v
        .split(' ')
        .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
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

  Color _statusColor(String? status) {
    switch (status) {
      case 'PENDING_PAYMENT':
        return _amberText;
      case 'CONFIRMED':
        return _blueText;
      case 'CANCELLED':
        return FxColors.error;
      default:
        return FxColors.outline;
    }
  }

  /// Soft chip background paired with [_statusColor].
  Color _statusBackground(String? status) {
    switch (status) {
      case 'PENDING_PAYMENT':
        return _softAmber;
      case 'CONFIRMED':
        return _softBlue;
      case 'CANCELLED':
        return _softRose;
      default:
        return FxColors.surfaceContainerLow;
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
    // Unparseable money is echoed verbatim rather than dropped.
    return parsed == null ? raw : parsed.toStringAsFixed(2);
  }

  /// First eight characters of the booking id, or '' when unavailable.
  String _shortId(String? id) {
    final value = (id ?? '').trim();
    if (value.isEmpty) return '';
    return value.length <= 8 ? value : value.substring(0, 8);
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visibleBookings;
    return Scaffold(
      backgroundColor: _screenBackground,
      body: SafeArea(
        child: RefreshIndicator(
          color: FxColors.primary,
          onRefresh: _fetch,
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
    );
  }

  Widget _topBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 16, 8),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back_rounded, color: FxColors.primary),
            onPressed: () => Navigator.pop(context),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              'My meal bookings',
              key: const Key('my_bookings_title'),
              style: FxText.headlineLg(),
            ),
          ),
        ],
      ),
    );
  }

  /// Upcoming / Past / All filter pills plus the Refresh action pill.
  ///
  /// `Wrap` keeps the row from overflowing on narrow screens. Selecting a
  /// filter only re-runs the client-side [_visibleBookings] computation —
  /// only the Refresh pill (and pull-to-refresh) call [_fetch].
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
            icon: Icons.refresh_rounded,
            onTap: _fetch,
          ),
        ],
      ),
    );
  }

  Widget _filterPill({
    Key? key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
    IconData? icon,
  }) {
    final foreground = selected ? Colors.white : FxColors.onSurfaceVariant;
    return Material(
      key: key,
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? _activeFilter : FxColors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 14, color: foreground),
                const SizedBox(width: 6),
              ],
              Text(label, style: FxText.labelSm(color: foreground)),
            ],
          ),
        ),
      ),
    );
  }

  /// One `icon + label` pair for the card's first row. The label wraps
  /// inside the card width, so long dates never overflow.
  Widget _meta(IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: FxColors.onSurfaceVariant),
        const SizedBox(width: 6),
        Text(text, style: FxText.bodySm(color: FxColors.onSurface)),
      ],
    );
  }

  String _itemLabel(FoodBookingItem item) {
    final name = (item.itemName ?? '').trim();
    return name.isEmpty ? 'Item' : name;
  }

  /// `name × qty`, or just `name` when the quantity is missing.
  String _itemLine(FoodBookingItem item) {
    final quantity = item.quantity;
    return quantity == null
        ? _itemLabel(item)
        : '${_itemLabel(item)} × $quantity';
  }

  Widget _bookingCard(FoodBooking booking, {required int index}) {
    final statusLabel = _statusLabel(booking.status);
    final isCancelled = booking.status == 'CANCELLED';
    final dateText = _formatServiceDate(booking.serviceDate);
    final mealType = _titleCase(booking.mealType);
    final boxCode = (booking.boxCode ?? '').trim();
    final fulfillment = _titleCase(booking.fulfillmentStatus);
    final items = booking.items;
    final total = _totalOf(booking);
    final shortId = _shortId(booking.id);

    final footer = <String>[
      if (total.isNotEmpty) 'Total ₹$total',
      if (shortId.isNotEmpty) 'Booking $shortId',
    ].join(' · ');

    return FxCard(
      key: Key('booking_card_$index'),
      padding: const EdgeInsets.all(16),
      borderRadius: BorderRadius.circular(18),
      border:
          Border.all(color: FxColors.outlineVariant.withValues(alpha: 0.45)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Row 1 — ISO service date, meal slot and the cancelled badge.
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 14,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _meta(Icons.calendar_today_rounded, dateText),
                    if (mealType.isNotEmpty)
                      _meta(Icons.restaurant_rounded, mealType),
                  ],
                ),
              ),
              if (isCancelled) ...[
                const SizedBox(width: 8),
                FxPill(
                  text: 'CANCELLED',
                  color: FxColors.error,
                  background: _softRose,
                ),
              ],
            ],
          ),

          // Row 2 — status chips (wrapping), plus any real secondary tag.
          const SizedBox(height: 12),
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
                  color: FxColors.onSurfaceVariant,
                  background: FxColors.surfaceContainerLow,
                ),
            ],
          ),

          // Row 3 — box / pickup code (hidden when absent).
          if (boxCode.isNotEmpty) ...[
            const SizedBox(height: 12),
            FxPill(
              text: 'Box $boxCode',
              color: _blueText,
              background: _softBlue,
            ),
          ],

          // Row 4 — item names and quantities (hidden when there are none).
          if (items.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              items.map(_itemLine).join(' · '),
              style: FxText.bodySm(color: FxColors.onSurface),
            ),
          ],

          // Row 5 — total and short booking id.
          if (footer.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(footer, style: FxText.titleSm()),
          ],
        ],
      ),
    );
  }

  /// Copy for the empty state: a genuinely empty account keeps the
  /// original wording; an empty *filter* says so instead.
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
            child: const Icon(Icons.receipt_long_rounded,
                color: FxColors.outline, size: 40),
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
