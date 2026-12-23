import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../constants/app_theme.dart';
import '../models/food_menu_model.dart';
import '../services/food_service.dart';
import '../widgets/fx_widgets.dart';
import '../widgets/skeletons.dart';
import 'food_booking_builder_screen.dart';
import 'food_bookings_screen.dart';
import 'food_menu_detail_screen.dart';

/// Published MealFleet menus for a chosen service date (read-only).
///
/// Follows the `AnnouncementsScreen` state pattern: skeleton → error →
/// empty → list, with pull-to-refresh. No `FoodSession` fields are used.
class FoodMenuScreen extends StatefulWidget {
  const FoodMenuScreen({super.key, this.foodService});

  /// Injectable for tests; defaults to the real [FoodService].
  final FoodService? foodService;

  @override
  State<FoodMenuScreen> createState() => _FoodMenuScreenState();
}

class _FoodMenuScreenState extends State<FoodMenuScreen> {
  static const List<String> _mealTypes = ['BREAKFAST', 'LUNCH', 'DINNER'];

  late final FoodService _foodService;
  DateTime _serviceDate = DateTime.now();
  int _mealIndex = 0;
  List<MenuPublication> _menus = [];
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _foodService = widget.foodService ?? FoodService();
    WidgetsBinding.instance.addPostFrameCallback((_) => _fetch());
  }

  String get _dateParam => DateFormat('yyyy-MM-dd').format(_serviceDate);

  Future<void> _fetch() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    final result =
        await _foodService.fetchPublishedMenus(serviceDate: _dateParam);
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      if (result['success'] == true) {
        final data = result['data'];
        _menus = data is List
            ? data.whereType<MenuPublication>().toList()
            : <MenuPublication>[];
        _error = null;
      } else {
        _menus = <MenuPublication>[];
        _error = result['error']?.toString() ??
            'Unable to load menus. Please try again.';
      }
    });
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: _serviceDate.isBefore(today) ? today : _serviceDate,
      firstDate: today,
      lastDate: today.add(const Duration(days: 30)),
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
          colorScheme: const ColorScheme.light(primary: FxColors.primary),
        ),
        child: child!,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _serviceDate = picked;
      _menus = <MenuPublication>[];
    });
    await _fetch();
  }

  String _titleCase(String? value) {
    final v = (value ?? '').trim().replaceAll('_', ' ').toLowerCase();
    if (v.isEmpty) return '';
    return v
        .split(' ')
        .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  String get _mealLabel => _titleCase(_mealTypes[_mealIndex]);

  String get _dateLabel {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));
    final date = DateTime(_serviceDate.year, _serviceDate.month, _serviceDate.day);
    final formatted = DateFormat('EEE, d MMM').format(date);
    if (date == today) return 'Today · $formatted';
    if (date == tomorrow) return 'Tomorrow · $formatted';
    return formatted;
  }

  @override
  Widget build(BuildContext context) {
    final selectedMeal = _mealTypes[_mealIndex];
    final filtered = _menus
        .where((m) => (m.mealType ?? '').toUpperCase() == selectedMeal)
        .toList();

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
              SliverToBoxAdapter(child: _dateRow()),
              SliverToBoxAdapter(child: _mealRow()),
              if (_isLoading && _menus.isEmpty)
                const SliverPadding(
                  padding: EdgeInsets.fromLTRB(20, 8, 20, 24),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate.fixed([
                      SkeletonAnnouncementRow(),
                      SizedBox(height: 8),
                      SkeletonAnnouncementRow(),
                      SizedBox(height: 8),
                      SkeletonAnnouncementRow(),
                      SizedBox(height: 8),
                      SkeletonAnnouncementRow(),
                      SizedBox(height: 8),
                      SkeletonAnnouncementRow(),
                    ]),
                  ),
                )
              else if (_error != null)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _errorView(_error!, _fetch),
                )
              else if (filtered.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _emptyState(),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 112),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, i) => Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _menuCard(filtered[i]),
                      ),
                      childCount: filtered.length,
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
          if (Navigator.canPop(context))
            IconButton(
              icon: const Icon(Icons.arrow_back_rounded, color: FxColors.primary),
              onPressed: () => Navigator.pop(context),
            )
          else
            const SizedBox(width: 48, height: 48),
          const SizedBox(width: 4),
          Expanded(child: Text('Food', style: FxText.headlineLg())),
          IconButton(
            tooltip: 'Book a meal',
            icon: const Icon(Icons.edit_calendar_rounded,
                color: FxColors.primary),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => FoodBookingBuilderScreen(
                  foodService: widget.foodService,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'My Food Bookings',
            icon: const Icon(Icons.receipt_long_rounded,
                color: FxColors.primary),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => FoodBookingsScreen(
                  foodService: widget.foodService,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _dateRow() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(_dateLabel, style: FxText.title()),
          ),
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: _pickDate,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.calendar_month_rounded,
                      size: 18, color: FxColors.primary),
                  const SizedBox(width: 6),
                  Text('Change date',
                      style: FxText.titleSm(color: FxColors.primary)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _mealRow() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: FxSegmented(
        labels: const ['Breakfast', 'Lunch', 'Dinner'],
        selectedIndex: _mealIndex,
        onChanged: (i) => setState(() => _mealIndex = i),
      ),
    );
  }

  Widget _menuCard(MenuPublication publication) {
    final itemCount = publication.items.length;
    final foodType = _titleCase(publication.foodType);
    final status = _titleCase(publication.status);
    return FxCard(
      padding: const EdgeInsets.all(16),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => FoodMenuDetailScreen(publication: publication),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: FxColors.primary.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(Icons.restaurant_rounded, color: FxColors.primary),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _titleCase(publication.mealType).isEmpty
                      ? 'Menu'
                      : _titleCase(publication.mealType),
                  style: FxText.title(),
                ),
                const SizedBox(height: 4),
                Text(
                  '$itemCount ${itemCount == 1 ? 'item' : 'items'}',
                  style: FxText.bodySm(),
                ),
                if (foodType.isNotEmpty || status.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      if (foodType.isNotEmpty) FxPill(text: foodType),
                      if (status.isNotEmpty)
                        FxPill(
                          text: status,
                          color: FxColors.success,
                          background:
                              FxColors.success.withValues(alpha: 0.12),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded,
              size: 20, color: FxColors.primary),
        ],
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
          Text('No menus published', style: FxText.headlineSm()),
          const SizedBox(height: 4),
          Text(
            '$_mealLabel menus for $_dateLabel will appear here once published.',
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
