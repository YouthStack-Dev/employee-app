import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../constants/app_theme.dart';
import '../models/food_menu_model.dart';
import '../widgets/fx_widgets.dart';

/// One published menu's items with quantity selection (read-only).
///
/// Accepts a [MenuPublication] through its constructor, keeps the selection
/// in local state and offers a "Review Selection" sheet only — it never
/// submits a booking (no write API exists in this stage).
class FoodMenuDetailScreen extends StatefulWidget {
  const FoodMenuDetailScreen({super.key, required this.publication});

  final MenuPublication publication;

  @override
  State<FoodMenuDetailScreen> createState() => _FoodMenuDetailScreenState();
}

class _FoodMenuDetailScreenState extends State<FoodMenuDetailScreen> {
  /// Quantity per item, keyed by position in the publication's item list.
  final Map<int, int> _quantities = {};

  List<PublicationItem> get _items => widget.publication.items;

  int _qty(int index) => _quantities[index] ?? 0;

  bool _isAvailable(PublicationItem item) => item.isAvailable != false;

  double _priceOf(PublicationItem item) =>
      double.tryParse(item.price ?? '') ?? 0;

  int get _totalQty =>
      _quantities.values.fold<int>(0, (sum, qty) => sum + qty);

  double get _total {
    var total = 0.0;
    for (var i = 0; i < _items.length; i++) {
      total += _qty(i) * _priceOf(_items[i]);
    }
    return total;
  }

  String _money(double value) => value.toStringAsFixed(2);

  /// Vegetarian / non-vegetarian indicator colors (Stage 7.9) — the same
  /// square-with-dot mark and palette as the booking builder.
  static const Color _vegColor = Color(0xFF16A34A);
  static const Color _nonVegColor = Color(0xFFDC2626);

  /// Indicator color for a raw `dietary_type`, or null when the value gives
  /// no evidence either way. VEG / VEGETARIAN → green; NON_VEG / NON-VEG /
  /// NONVEG → red; anything else (unknown, missing, blank) → null, so such
  /// items never render a misleading veg/non-veg mark.
  Color? _dietaryColor(String? dietaryType) {
    final normalized = (dietaryType ?? '')
        .trim()
        .toUpperCase()
        .replaceAll(RegExp(r'[\s\-_]'), '');
    if (normalized == 'VEG' || normalized == 'VEGETARIAN') return _vegColor;
    if (normalized == 'NONVEG') return _nonVegColor;
    return null;
  }

  /// The square-with-dot dietary indicator in [color]: identical size,
  /// shape and border/dot styling for veg and non-veg alike.
  Widget _dietaryMark(Key key, Color color) {
    return Container(
      key: key,
      width: 14,
      height: 14,
      margin: const EdgeInsets.only(top: 3),
      decoration: BoxDecoration(
        border: Border.all(color: color, width: 1.5),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Center(
        child: Icon(Icons.circle, size: 6, color: color),
      ),
    );
  }

  void _increment(int index) {
    if (!_isAvailable(_items[index])) return;
    setState(() => _quantities[index] = _qty(index) + 1);
  }

  void _decrement(int index) {
    if (_qty(index) <= 0) return;
    setState(() => _quantities[index] = _qty(index) - 1);
  }

  String _titleCase(String? value) {
    final v = (value ?? '').trim().replaceAll('_', ' ').toLowerCase();
    if (v.isEmpty) return '';
    return v
        .split(' ')
        .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  String _formatDate(String? isoDate) {
    final parsed = isoDate == null ? null : DateTime.tryParse(isoDate);
    if (parsed == null) return isoDate ?? '';
    return DateFormat('EEE, d MMM yyyy').format(parsed);
  }

  String _formatPublishedAt(String? isoDateTime) {
    final parsed = isoDateTime == null ? null : DateTime.tryParse(isoDateTime);
    if (parsed == null) return '';
    return DateFormat('d MMM yyyy, h:mm a').format(parsed);
  }

  void _showReview() {
    final selected = <MapEntry<int, PublicationItem>>[];
    for (var i = 0; i < _items.length; i++) {
      if (_qty(i) > 0) selected.add(MapEntry(i, _items[i]));
    }
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: FxColors.surfaceContainerLowest,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Review selection', style: FxText.headlineSm()),
            const SizedBox(height: 16),
            for (final entry in selected)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${_qty(entry.key)} × ${entry.value.itemName ?? 'Item'}',
                        style: FxText.body(),
                      ),
                    ),
                    Text(
                      _money(_qty(entry.key) * _priceOf(entry.value)),
                      style: FxText.titleSm(),
                    ),
                  ],
                ),
              ),
            const Divider(),
            Row(
              children: [
                Expanded(child: Text('Total', style: FxText.title())),
                Text(_money(_total), style: FxText.title()),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              'Online ordering is not enabled yet — no order has been placed.',
              textAlign: TextAlign.center,
              style: FxText.bodySm(),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FxSecondaryButton(
                label: 'Close',
                onPressed: () => Navigator.pop(sheetContext),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final publication = widget.publication;
    final publishedAt = _formatPublishedAt(publication.publishedAt);

    return Scaffold(
      backgroundColor: FxColors.background,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(child: _topBar()),
            SliverToBoxAdapter(child: _headerCard(publication, publishedAt)),
            const SliverToBoxAdapter(child: _SectionLabel('Items')),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, i) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _itemCard(i, _items[i]),
                  ),
                  childCount: _items.length,
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          decoration: const BoxDecoration(
            color: FxColors.surfaceContainerLowest,
            boxShadow: FxShadows.bottomNav,
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Total', style: FxText.labelSm()),
                    Text(
                      _money(_total),
                      key: const Key('food_detail_total'),
                      style: FxText.headlineSm(),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              FxPrimaryButton(
                label: 'Review Selection',
                onPressed: _totalQty > 0 ? _showReview : null,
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
          Expanded(child: Text('Menu Details', style: FxText.headlineLg())),
        ],
      ),
    );
  }

  Widget _headerCard(MenuPublication publication, String publishedAt) {
    final foodType = _titleCase(publication.foodType);
    final status = _titleCase(publication.status);
    final mealType = _titleCase(publication.mealType);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: FxCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    mealType.isEmpty ? 'Menu' : mealType,
                    style: FxText.headlineSm(),
                  ),
                ),
                if (status.isNotEmpty)
                  FxPill(
                    text: status,
                    color: FxColors.success,
                    background: FxColors.success.withValues(alpha: 0.12),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _formatDate(publication.serviceDate),
              style: FxText.body(color: FxColors.onSurfaceVariant),
            ),
            if (foodType.isNotEmpty) ...[
              const SizedBox(height: 8),
              FxPill(text: foodType),
            ],
            if (publishedAt.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('Published $publishedAt', style: FxText.labelSm()),
            ],
          ],
        ),
      ),
    );
  }

  Widget _itemCard(int index, PublicationItem item) {
    final available = _isAvailable(item);
    final qty = _qty(index);
    final price = item.price == null ? '' : _money(_priceOf(item));
    final dietaryColor = _dietaryColor(item.dietaryType);

    return FxCard(
      padding: const EdgeInsets.all(16),
      color: available
          ? FxColors.surfaceContainerLowest
          : FxColors.surfaceContainerLow,
      showShadow: available,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (dietaryColor != null) ...[
                _dietaryMark(Key('dietary_mark_$index'), dietaryColor),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.itemName ?? 'Item',
                      style: available ? FxText.title() : FxText.title(color: FxColors.outline),
                    ),
                    if (item.description != null &&
                        item.description!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        item.description!,
                        style: FxText.bodySm(),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        if ((item.dietaryType ?? '').isNotEmpty)
                          FxPill(text: _titleCase(item.dietaryType)),
                        if (!available)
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
              if (price.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 8, top: 2),
                  child: Text(price, style: FxText.title()),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Container(
                decoration: BoxDecoration(
                  color: FxColors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _stepButton(
                      icon: Icons.remove_rounded,
                      enabled: available && qty > 0,
                      onTap: () => _decrement(index),
                    ),
                    SizedBox(
                      width: 32,
                      child: Center(
                        child: Text('$qty', style: FxText.titleSm()),
                      ),
                    ),
                    _stepButton(
                      icon: Icons.add_rounded,
                      enabled: available,
                      onTap: () => _increment(index),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stepButton({
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: enabled ? onTap : null,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Icon(
          icon,
          size: 20,
          color: enabled ? FxColors.primary : FxColors.outlineVariant,
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: FxMetaLabel(text),
    );
  }
}
