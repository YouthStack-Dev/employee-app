import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../constants/app_theme.dart';
import '../constants/food_constants.dart';
import '../models/food_booking_model.dart';
import '../models/food_cancellation_request_model.dart';
import '../models/food_collection_model.dart';
import '../models/food_config_model.dart';
import '../services/food_service.dart';
import '../widgets/connectivity_widgets.dart';
import '../widgets/fx_widgets.dart';
import '../widgets/skeletons.dart';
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

class _FoodBookingsScreenState extends State<FoodBookingsScreen> {
  static const Color _activeFilter = Color(0xFF4C40DF);
  static const Color _blueText = Color(0xFF4C40DF);
  static const Color _softBlue = Color(0x1A4C40DF);
  static const Color _amberText = Color(0xFFB45309);
  static const Color _softAmber = Color(0x1AF59E0B);
  static const Color _softRose = Color(0x1AF43F5E);
  static const Color _softGreen = Color(0x1A16A34A);
  static const Color _greenText = Color(0xFF15803D);

  late final FoodService _foodService;
  List<FoodBooking> _bookings = <FoodBooking>[];
  final Map<String, List<FoodCancellationRequest>> _requests =
      <String, List<FoodCancellationRequest>>{};
  bool _isLoading = true;
  String? _error;

  /// Client-side list filter: `upcoming` (default), `past` or `all`.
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

    if (result['success'] != true) {
      setState(() {
        _isLoading = false;
        _bookings = <FoodBooking>[];
        _requests.clear();
        _error = result['error']?.toString() ??
            'Unable to load your food bookings. Please try again.';
      });
      return;
    }

    final data = result['data'];
    final bookings = data is List
        ? data.whereType<FoodBooking>().toList(growable: false)
        : <FoodBooking>[];

    // Pull each booking's cancellation-request history (for status display).
    // Per-booking failures are non-fatal, mirroring useFoodBookings.
    final entries = await Future.wait(
      bookings.where((b) => (b.id ?? '').isNotEmpty).map((b) async {
        final id = b.id!;
        final res = await _foodService.fetchCancellationRequests(bookingId: id);
        final rows = res['success'] == true && res['data'] is List
            ? (res['data'] as List)
                .whereType<FoodCancellationRequest>()
                .toList(growable: false)
            : const <FoodCancellationRequest>[];
        return MapEntry<String, List<FoodCancellationRequest>>(id, rows);
      }),
    );
    if (!mounted) return;

    setState(() {
      _isLoading = false;
      _bookings = bookings;
      _requests
        ..clear()
        ..addEntries(entries);
      _error = null;
    });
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
    final rows = _requests[bookingId];
    if (rows == null || rows.isEmpty) return null;
    return rows.last;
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

  Color _fulfillmentColor(String? status) {
    switch ((status ?? '').toUpperCase()) {
      case 'READY':
      case 'ACCEPTED':
        return _blueText;
      case 'PREPARING':
      case 'NEW':
        return _amberText;
      case 'COMPLETED':
        return _greenText;
      case 'CANCELLED':
        return FxColors.error;
      default:
        return FxColors.onSurfaceVariant;
    }
  }

  Color _fulfillmentBackground(String? status) {
    switch ((status ?? '').toUpperCase()) {
      case 'READY':
      case 'ACCEPTED':
        return _softBlue;
      case 'PREPARING':
      case 'NEW':
        return _softAmber;
      case 'COMPLETED':
        return _softGreen;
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

  Future<void> _openCancel(FoodBooking booking) async {
    final done = await showDialog<bool>(
      context: context,
      builder: (_) => _CancelBookingDialog(
        foodService: _foodService,
        booking: booking,
      ),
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
      builder: (_) => _FoodCollectionDialog(
        foodService: _foodService,
        booking: booking,
      ),
    );
  }

  /// Opens the payment flow for a PENDING_PAYMENT booking. The list is
  /// refreshed on return either way — the payment outcome (and the booking
  /// status it drives) is authoritative only from the server.
  Future<void> _openPay(FoodBooking booking) async {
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
      FxSnackbar.showSuccess(context, 'Payment successful');
    }
    await _fetch();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visibleBookings;
    return Scaffold(
      backgroundColor: FxColors.background,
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
    final hasPendingRequest =
        (request?.status ?? '').toUpperCase() == 'PENDING';
    final canCancel = (booking.status == 'CONFIRMED' ||
            booking.status == 'PENDING_PAYMENT') &&
        !hasPendingRequest;
    final canPickup =
        booking.status == 'CONFIRMED' && booking.fulfillmentStatus == 'READY';
    final canPay = booking.status == 'PENDING_PAYMENT' &&
        (booking.id ?? '').isNotEmpty;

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
                      _meta(Icons.calendar_today_rounded, dateText),
                    if (mealType.isNotEmpty)
                      _meta(Icons.restaurant_rounded, mealType),
                  ],
                ),
              ),
              if (booking.status == 'CANCELLED') ...[
                const SizedBox(width: 8),
                FxPill(
                  text: 'CANCELLED',
                  color: FxColors.error,
                  background: _softRose,
                ),
              ],
            ],
          ),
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
                  color: _fulfillmentColor(booking.fulfillmentStatus),
                  background: _fulfillmentBackground(booking.fulfillmentStatus),
                ),
              if (boxCode.isNotEmpty)
                FxPill(
                  text: 'Box $boxCode',
                  color: _blueText,
                  background: _softBlue,
                ),
            ],
          ),
          if (items.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              items.map(_itemLine).join(' · '),
              style: FxText.bodySm(color: FxColors.onSurface),
            ),
          ],
          if (footer.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(footer, style: FxText.titleSm()),
          ],
          if (request != null) ...[
            const SizedBox(height: 10),
            _cancellationStatus(request),
          ],
          if (canPay || canCancel || canPickup) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (canPay)
                  _actionButton(
                    key: Key('pay_booking_${booking.id}'),
                    label: 'Pay',
                    icon: Icons.lock_rounded,
                    color: _greenText,
                    onTap: () => _openPay(booking),
                  ),
                if (canPickup)
                  _actionButton(
                    key: Key('pickup_booking_${booking.id}'),
                    label: 'Pickup',
                    icon: Icons.confirmation_number_outlined,
                    color: _blueText,
                    onTap: () => _openPickup(booking),
                  ),
                if (canCancel)
                  _actionButton(
                    key: Key('cancel_booking_${booking.id}'),
                    label: 'Cancel',
                    icon: Icons.block_rounded,
                    color: FxColors.error,
                    onTap: () => _openCancel(booking),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _cancellationStatus(FoodCancellationRequest request) {
    final status = (request.status ?? '').toUpperCase();
    final pending = status == 'PENDING';
    final approved = status == 'APPROVED';
    final rejected = status == 'REJECTED';
    final color = pending
        ? _amberText
        : approved
            ? _blueText
            : rejected
                ? FxColors.error
                : FxColors.onSurfaceVariant;
    final background = pending
        ? _softAmber
        : approved
            ? _softBlue
            : rejected
                ? _softRose
                : FxColors.surfaceContainerLow;
    final label = pending
        ? 'Cancellation pending · awaiting vendor review'
        : 'Cancellation ${status.toLowerCase()}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FxPill(text: label, color: color, background: background),
        if ((request.vendorResponse ?? '').trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            'Vendor: ${request.vendorResponse!.trim()}',
            style: FxText.bodySm(),
          ),
        ],
      ],
    );
  }

  Widget _actionButton({
    Key? key,
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Material(
      key: key,
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: color.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Text(label, style: FxText.labelSm(color: color)),
            ],
          ),
        ),
      ),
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
      _error = result['error']?.toString() ??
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
    return AlertDialog(
      backgroundColor: FxColors.surfaceContainerLowest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(
        _isConfirmed ? 'Request cancellation' : 'Cancel booking',
        style: FxText.headlineSm(),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: FxColors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [_dateLabel, meal].where((s) => s.isNotEmpty).join(' · '),
                    style: FxText.titleSm(),
                  ),
                  if (booking.items.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      booking.items
                          .map((it) =>
                              '${it.itemName ?? 'Item'} × ${it.quantity ?? 1}')
                          .join(' · '),
                      style: FxText.bodySm(),
                    ),
                  ],
                  if (total != null && total.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text('Total ₹$total', style: FxText.bodySm()),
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
                'At least 3 characters. The food vendor reviews your request '
                'before the meal is cancelled.',
                style: FxText.bodySm(),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              _isConfirmed
                  ? 'Your request will be sent to the vendor for review. The '
                      'meal is cancelled only after approval.'
                  : 'This booking has no payment yet and will be cancelled '
                      'immediately.',
              style: FxText.bodySm(color: const Color(0xFFB45309)),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                key: const Key('cancel_error'),
                style: FxText.bodySm(color: FxColors.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSubmitting ? null : () => Navigator.pop(context, false),
          child: const Text('Keep booking'),
        ),
        ElevatedButton(
          key: const Key('cancel_confirm'),
          style: ElevatedButton.styleFrom(
            backgroundColor: FxColors.error,
            foregroundColor: Colors.white,
          ),
          onPressed: _isSubmitting || !reasonOk ? null : _submit,
          child: Text(
            _isSubmitting
                ? 'Submitting…'
                : (_isConfirmed ? 'Request cancellation' : 'Cancel booking'),
          ),
        ),
      ],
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
          ? Future<Map<String, dynamic>>.value(
              {'success': false, 'error': 'Booking not found.'})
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
      error = collectionResult['error']?.toString() ??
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

  String _fmtClock(String? value) {
    if (value == null || value.isEmpty) return '—';
    final parts = value.split(':');
    final hour = int.tryParse(parts[0]);
    if (hour == null) return value;
    final minute = parts.length > 1
        ? (int.tryParse(parts[1]) ?? 0).toString().padLeft(2, '0')
        : '00';
    final suffix = hour >= 12 ? 'PM' : 'AM';
    final h12 = hour % 12 == 0 ? 12 : hour % 12;
    return '$h12:$minute $suffix';
  }

  ({String label, Color color, Color background})? _statusInfo(String? status) {
    switch ((status ?? '').toUpperCase()) {
      case 'PENDING':
        return (
          label: 'Waiting for pickup',
          color: const Color(0xFFB45309),
          background: const Color(0x1AF59E0B),
        );
      case 'COLLECTED':
        return (
          label: 'Collected',
          color: const Color(0xFF4C40DF),
          background: const Color(0x1A4C40DF),
        );
      case 'NO_SHOW':
        return (
          label: 'No show',
          color: FxColors.error,
          background: const Color(0x1AF43F5E),
        );
      case 'CANCELLED':
        return (
          label: 'Cancelled',
          color: FxColors.onSurfaceVariant,
          background: FxColors.surfaceContainerLow,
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

    return AlertDialog(
      backgroundColor: FxColors.surfaceContainerLowest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Row(
        children: [
          Expanded(child: Text('Pickup your meal', style: FxText.headlineSm())),
          IconButton(
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [
                booking.serviceDate ?? '',
                meal,
              ].where((s) => s.isNotEmpty).join(' · '),
              style: FxText.bodySm(),
            ),
            if (boxCode.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0x1A4C40DF),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Your box code', style: FxText.labelSm(color: _blue)),
                    const SizedBox(height: 4),
                    Text(
                      boxCode,
                      key: const Key('collection_box_code'),
                      style: FxText.headlineLg(color: _blue).copyWith(
                        letterSpacing: 4,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Find your meal box by this code at the delivery desk',
                      style: FxText.bodySm(),
                    ),
                  ],
                ),
              ),
            ],
            if (window != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0x1A0EA5E9),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('DELIVERY WINDOW', style: FxText.labelSm()),
                    const SizedBox(height: 4),
                    Text(
                      '${_fmtClock(window.windowStart)} – ${_fmtClock(window.windowEnd)}',
                      style: FxText.title(),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$meal is delivered to your desk during this window.',
                      style: FxText.bodySm(),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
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
                style: FxText.bodySm(color: FxColors.error),
              )
            else if (collection != null) ...[
              Text('PICKUP STATUS', style: FxText.labelSm()),
              const SizedBox(height: 6),
              if (statusInfo != null)
                FxPill(
                  text: statusInfo.label,
                  color: statusInfo.color,
                  background: statusInfo.background,
                ),
              if ((collection.collectedAt ?? '').isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Collected at ${_fmtTime(collection.collectedAt)}',
                  style: FxText.bodySm(),
                ),
              ],
              if ((collection.noShowAt ?? '').isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'Marked no-show at ${_fmtTime(collection.noShowAt)}',
                  style: FxText.bodySm(color: FxColors.error),
                ),
              ],
              if ((collection.collectionDeadline ?? '').isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'Collection deadline ${_fmtTime(collection.collectionDeadline)}',
                  style: FxText.bodySm(),
                ),
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }

  static const Color _blue = Color(0xFF4C40DF);
}
