import 'package:employee_flutter/providers/time_format_provider.dart';
import 'package:employee_flutter/screens/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('settings load and persist reminder and snooze values', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'trip_reminder_enabled': true,
      'snooze_enabled': true,
      'trip_reminder_minutes': 10.0,
      'snooze_minutes': 4.0,
      'time_format_24h': true,
    });

    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => TimeFormatProvider()..load(),
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('10 mins'), findsOneWidget);
    expect(find.text('4 mins'), findsOneWidget);

    await tester.tap(find.text('Save Changes'));
    await tester.pump(const Duration(milliseconds: 1300));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('trip_reminder_enabled'), isTrue);
    expect(prefs.getBool('snooze_enabled'), isTrue);
    expect(prefs.getDouble('trip_reminder_minutes'), 10.0);
    expect(prefs.getDouble('snooze_minutes'), 4.0);
  });
}
