import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../constants/app_theme.dart';
import '../models/food_booking_model.dart';
import '../models/food_timeline_model.dart';
import '../services/food_refund_sync.dart';
import '../services/food_service.dart';
import '../widgets/food_ui.dart';
import '../widgets/fx_widgets.dart';

/// Employee-visible booking timeline and refund history.
class FoodBookingHistoryScreen extends StatefulWidget {
  const FoodBookingHistoryScreen({
    super.key,
    required this.booking,
    this.foodService,
  });

  final FoodBooking booking;
  final FoodService? foodService;

  @override
  State<FoodBookingHistoryScreen> createState() =>
      _FoodBookingHistoryScreenState();
}

class _FoodBookingHistoryScreenState extends State<FoodBookingHistoryScreen> {
  late final FoodService _foodService;
  bool _isLoading = true;
  String? _error;
  List<FoodBookingTimelineEvent> _timeline = const <FoodBookingTimelineEvent>[];
  List<FoodRefund> _refunds = const <FoodRefund>[];
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _foodService = widget.foodService ?? FoodService();
    _load();
  }

  Future<void> _load() async {
    final bookingId = (widget.booking.id ?? '').trim();
    if (bookingId.isEmpty) {
      setState(() {
        _isLoading = false;
        _error = 'Booking not found.';
      });
      return;
    }
    final generation = ++_loadGeneration;
    setState(() {
      _isLoading = true;
      _error = null;
    });

    for (var attempt = 0; attempt < 2; attempt++) {
      final results = await Future.wait([
        _foodService.fetchBookingTimeline(bookingId: bookingId),
        _foodService.fetchBookingRefunds(bookingId: bookingId),
      ]);
      if (!mounted || generation != _loadGeneration) return;

      final timelineResult = results[0];
      final refundsResult = results[1];
      final timelineOk = timelineResult['success'] == true;
      final refundsOk = refundsResult['success'] == true;
      final timeline = timelineOk && timelineResult['data'] is List
          ? (timelineResult['data'] as List)
                .whereType<FoodBookingTimelineEvent>()
                .toList()
          : const <FoodBookingTimelineEvent>[];
      final refunds = refundsOk && refundsResult['data'] is List
          ? (refundsResult['data'] as List).whereType<FoodRefund>().toList()
          : const <FoodRefund>[];

      // Settle pending gateway refunds whose Cashfree webhook was missed,
      // then refetch timeline and refund records once to show final state.
      if (attempt == 0 && refundsOk && refunds.isNotEmpty) {
        final reconciled = await reconcilePendingGatewayRefunds(
          _foodService,
          refunds,
        );
        if (!mounted || generation != _loadGeneration) return;
        if (reconciled) continue;
      }

      setState(() {
        _isLoading = false;
        _timeline = timeline;
        _refunds = refunds;
        _error = timelineOk && refundsOk
            ? null
            : (timelineResult['error']?.toString() ??
                  refundsResult['error']?.toString() ??
                  'Unable to load booking history. Please try again.');
      });
      return;
    }
  }

  String _label(String? value) {
    final raw = (value ?? '').trim();
    if (raw.isEmpty) return '';
    return raw
        .toLowerCase()
        .split('_')
        .map(
          (word) => word.isEmpty
              ? word
              : '${word[0].toUpperCase()}${word.substring(1)}',
        )
        .join(' ');
  }

  String _refundStatusLabel(String? value) {
    switch ((value ?? '').trim().toUpperCase()) {
      case 'SUCCEEDED':
        return 'Refunded';
      case 'RECORDED':
        return 'Credited';
      case 'PENDING':
        return 'Pending';
      case 'FAILED':
        return 'Failed';
      default:
        return _label(value);
    }
  }

  String _timestamp(String? value) {
    final parsed = value == null ? null : DateTime.tryParse(value);
    if (parsed == null) return value ?? '';
    return DateFormat('d MMM yyyy, h:mm a').format(parsed.toLocal());
  }

  String _money(String? amount, String? currency) {
    final value = double.tryParse(amount ?? '');
    final formatted = value == null
        ? (amount ?? '0.00')
        : value.toStringAsFixed(2);
    return (currency ?? '').isEmpty ? '₹$formatted' : '$currency $formatted';
  }

  @override
  Widget build(BuildContext context) {
    final booking = widget.booking;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          elevation: 0,
          leading: IconButton(
            key: const Key('food_history_back'),
            icon: const Icon(
              Icons.arrow_back_rounded,
              color: FoodColors.slate700,
            ),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: Text(
            'Booking history',
            style: FxText.title(color: FoodColors.slate900),
          ),
          bottom: TabBar(
            labelColor: FoodColors.blue700,
            unselectedLabelColor: FoodColors.slate500,
            indicatorColor: FoodColors.blue600,
            tabs: const [
              Tab(text: 'Timeline'),
              Tab(text: 'Refunds'),
            ],
          ),
        ),
        body: _isLoading
            ? const Center(
                child: CircularProgressIndicator(color: FoodColors.blue600),
              )
            : _error != null && _timeline.isEmpty && _refunds.isEmpty
            ? _errorView()
            : TabBarView(children: [_timelineView(booking), _refundView()]),
      ),
    );
  }

  Widget _errorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              size: 44,
              color: FoodColors.slate400,
            ),
            const SizedBox(height: 12),
            Text(
              _error ?? 'Unable to load booking history.',
              textAlign: TextAlign.center,
              style: FxText.body(color: FoodColors.slate600),
            ),
            const SizedBox(height: 16),
            FxSecondaryButton(
              key: const Key('food_history_retry'),
              label: 'Retry',
              icon: Icons.refresh_rounded,
              background: FoodColors.slate100,
              foreground: FoodColors.slate700,
              onPressed: _load,
            ),
          ],
        ),
      ),
    );
  }

  Widget _timelineView(FoodBooking booking) {
    if (_timeline.isEmpty) {
      return _emptyView(
        icon: Icons.timeline_rounded,
        title: 'No timeline events yet',
        detail: 'Booking and payment updates will appear here.',
      );
    }
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          '${_label(booking.mealType)} · ${booking.serviceDate ?? ''}',
          style: FxText.titleSm(color: FoodColors.slate900),
        ),
        const SizedBox(height: 14),
        for (var i = 0; i < _timeline.length; i++) ...[
          _timelineTile(_timeline[i], isLast: i == _timeline.length - 1),
        ],
      ],
    );
  }

  Widget _timelineTile(FoodBookingTimelineEvent event, {required bool isLast}) {
    final eventType = (event.eventType ?? '').toUpperCase();
    final color =
        eventType.contains('SUCCEEDED') || eventType.contains('CONFIRMED')
        ? FoodColors.green600
        : eventType.contains('FAILED') || eventType.contains('EXPIRED')
        ? FoodColors.rose600
        : FoodColors.blue600;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          children: [
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            if (!isLast)
              Container(width: 2, height: 52, color: FoodColors.slate200),
          ],
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _label(event.eventType),
                  style: FxText.titleSm(color: FoodColors.slate900),
                ),
                if ((event.toStatus ?? '').isNotEmpty)
                  Text(
                    _label(event.toStatus),
                    style: FxText.bodySm(color: FoodColors.slate600),
                  ),
                Text(
                  _timestamp(event.occurredAt),
                  style: FxText.bodySm(color: FoodColors.slate400),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _refundView() {
    if (_refunds.isEmpty) {
      return _emptyView(
        icon: Icons.receipt_long_outlined,
        title: 'No refunds',
        detail: 'Refunds for this booking will appear here.',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(20),
      itemBuilder: (_, index) => _refundCard(_refunds[index]),
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemCount: _refunds.length,
    );
  }

  Widget _refundCard(FoodRefund refund) {
    final status = (refund.status ?? '').toUpperCase();
    final color = status == 'SUCCEEDED' || status == 'RECORDED'
        ? FoodColors.green700
        : status == 'FAILED'
        ? FoodColors.rose700
        : FoodColors.amber700;
    final background = status == 'SUCCEEDED' || status == 'RECORDED'
        ? FoodColors.green50
        : status == 'FAILED'
        ? FoodColors.rose50
        : FoodColors.amber50;
    return FxCard(
      key: Key('refund_${refund.id}'),
      padding: const EdgeInsets.all(16),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: FoodColors.slate100),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _money(refund.amount, refund.currency),
                  style: FxText.title(color: FoodColors.slate900),
                ),
              ),
              FxPill(
                text: _refundStatusLabel(refund.status),
                color: color,
                background: background,
              ),
            ],
          ),
          if ((refund.reason ?? '').isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              refund.reason!,
              style: FxText.bodySm(color: FoodColors.slate600),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            _label(refund.refundType),
            style: FxText.bodySm(color: FoodColors.slate500),
          ),
          if ((refund.createdAt ?? '').isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              _timestamp(refund.createdAt),
              style: FxText.bodySm(color: FoodColors.slate400),
            ),
          ],
        ],
      ),
    );
  }

  Widget _emptyView({
    required IconData icon,
    required String title,
    required String detail,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: FoodColors.slate400),
            const SizedBox(height: 12),
            Text(title, style: FxText.headlineSm(color: FoodColors.slate900)),
            const SizedBox(height: 4),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: FxText.body(color: FoodColors.slate500),
            ),
          ],
        ),
      ),
    );
  }
}
