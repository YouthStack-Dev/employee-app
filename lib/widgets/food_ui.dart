import 'package:flutter/material.dart';

import '../constants/app_theme.dart';

/// Fleet blue / indigo / slate palette used by the Food (MealFleet) screens.
///
/// Mirrors the web Food Booking module's Tailwind theme (the "Fleet
/// blue/indigo/slate" food UI), so the employee app matches the web booking
/// screens without changing the global app theme.
class FoodColors {
  FoodColors._();

  // Blue — primary accent (buttons, headers, selected states).
  static const Color blue50 = Color(0xFFEFF6FF);
  static const Color blue100 = Color(0xFFDBEAFE);
  static const Color blue200 = Color(0xFFBFDBFE);
  static const Color blue300 = Color(0xFF93C5FD);
  static const Color blue500 = Color(0xFF3B82F6);
  static const Color blue600 = Color(0xFF2563EB);
  static const Color blue700 = Color(0xFF1D4ED8);
  static const Color blue800 = Color(0xFF1E40AF);

  // Indigo — secondary accent (meal icons, box codes).
  static const Color indigo50 = Color(0xFFEEF2FF);
  static const Color indigo100 = Color(0xFFE0E7FF);
  static const Color indigo200 = Color(0xFFC7D2FE);
  static const Color indigo300 = Color(0xFFA5B4FC);
  static const Color indigo600 = Color(0xFF4F46E5);
  static const Color indigo700 = Color(0xFF4338CA);
  static const Color indigo800 = Color(0xFF3730A3);
  static const Color indigo900 = Color(0xFF312E81);

  // Slate — text and neutral surfaces.
  static const Color slate50 = Color(0xFFF8FAFC);
  static const Color slate100 = Color(0xFFF1F5F9);
  static const Color slate200 = Color(0xFFE2E8F0);
  static const Color slate300 = Color(0xFFCBD5E1);
  static const Color slate400 = Color(0xFF94A3B8);
  static const Color slate500 = Color(0xFF64748B);
  static const Color slate600 = Color(0xFF475569);
  static const Color slate700 = Color(0xFF334155);
  static const Color slate800 = Color(0xFF1E293B);
  static const Color slate900 = Color(0xFF0F172A);

  // Amber — pending / warning states.
  static const Color amber50 = Color(0xFFFFFBEB);
  static const Color amber100 = Color(0xFFFEF3C7);
  static const Color amber200 = Color(0xFFFDE68A);
  static const Color amber400 = Color(0xFFFBBF24);
  static const Color amber500 = Color(0xFFF59E0B);
  static const Color amber600 = Color(0xFFD97706);
  static const Color amber700 = Color(0xFFB45309);
  static const Color amber800 = Color(0xFF92400E);

  // Rose — errors and destructive actions.
  static const Color rose50 = Color(0xFFFFF1F2);
  static const Color rose100 = Color(0xFFFFE4E6);
  static const Color rose200 = Color(0xFFFECDD3);
  static const Color rose500 = Color(0xFFF43F5E);
  static const Color rose600 = Color(0xFFE11D48);
  static const Color rose700 = Color(0xFFBE123C);

  // Dietary marks.
  static const Color veg = Color(0xFF16A34A);
  static const Color nonVeg = Color(0xFFDC2626);

  // Green — paid / company-paid confirmation states.
  static const Color green50 = Color(0xFFF0FDF4);
  static const Color green100 = Color(0xFFDCFCE7);
  static const Color green200 = Color(0xFFBBF7D0);
  static const Color green600 = Color(0xFF16A34A);
  static const Color green700 = Color(0xFF15803D);

  // Sky — delivery-window info.
  static const Color sky50 = Color(0xFFF0F9FF);
  static const Color sky100 = Color(0xFFE0F2FE);
  static const Color sky600 = Color(0xFF0284C7);
  static const Color sky700 = Color(0xFF0369A1);
}

/// MealFleet wall-clock times formatted like "8:00 AM".
///
/// Accepts "HH:MM", "HH:MM[:SS]" and full ISO timestamps
/// ("2026-01-01T08:00:00") — anything else is returned as sent.
String foodClockLabel(String? value) {
  if (value == null || value.trim().isEmpty) return '—';
  final raw = value.trim();
  var text = raw;
  if (text.contains('T')) text = text.split('T').last;
  text = text.split('.').first;
  if (text.endsWith('Z')) text = text.substring(0, text.length - 1);
  final parts = text.split(':');
  final hour = int.tryParse(parts[0]);
  if (hour == null || parts.length < 2) return raw;
  final minute = (int.tryParse(parts[1]) ?? 0).toString().padLeft(2, '0');
  final suffix = hour >= 12 ? 'PM' : 'AM';
  final h12 = hour % 12 == 0 ? 12 : hour % 12;
  return '$h12:$minute $suffix';
}

/// Order Food / My Bookings capsule tab, matching the web shell's pill tabs.
class FoodShellTab extends StatelessWidget {
  const FoodShellTab({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? FoodColors.blue600 : FoodColors.slate100,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            boxShadow: selected
                ? const [
                    BoxShadow(
                      color: Color(0x26000000),
                      blurRadius: 8,
                      offset: Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? Colors.white : FoodColors.slate600,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: FxText.titleSm(
                    color: selected ? Colors.white : FoodColors.slate600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The green (veg) / red (non-veg) square + dot indicator shown for **every**
/// menu item, exactly like the web `FoodItemCard`.
class FoodDietaryMark extends StatelessWidget {
  const FoodDietaryMark({super.key, required this.isVeg});

  final bool isVeg;

  @override
  Widget build(BuildContext context) {
    final color = isVeg ? FoodColors.veg : FoodColors.nonVeg;
    return Semantics(
      label: isVeg ? 'Veg' : 'Non-veg',
      child: Container(
        width: 14,
        height: 14,
        margin: const EdgeInsets.only(top: 2),
        decoration: BoxDecoration(
          border: Border.all(color: color, width: 2),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Center(
          child: Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
        ),
      ),
    );
  }
}

/// Outlined pill-style action button (web `border-blue-600 text-blue-700`
/// buttons: "Book more meals", "Retry failed", "Pickup", "Cancel", …).
class FoodOutlineButton extends StatelessWidget {
  const FoodOutlineButton({
    super.key,
    required this.label,
    required this.borderColor,
    required this.foreground,
    this.icon,
    this.onPressed,
    this.height = 44,
  });

  final String label;
  final Color borderColor;
  final Color foreground;
  final IconData? icon;
  final VoidCallback? onPressed;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onPressed,
        child: Container(
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: onPressed == null
                  ? borderColor.withValues(alpha: 0.4)
                  : borderColor,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 16,
                  color: onPressed == null
                      ? foreground.withValues(alpha: 0.5)
                      : foreground,
                ),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: FxText.titleSm(
                  color: onPressed == null
                      ? foreground.withValues(alpha: 0.5)
                      : foreground,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
