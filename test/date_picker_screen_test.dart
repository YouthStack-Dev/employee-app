import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:employee_flutter/constants/app_theme.dart';
import 'package:employee_flutter/screens/date_picker_screen.dart';
import 'package:employee_flutter/widgets/calendar_widget.dart';

Widget _host(Widget screen) {
  return MaterialApp(theme: buildFxTheme(), home: screen);
}

void _phoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2200);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
}

Future<void> _pumpPicker(WidgetTester tester, {String mode = 'range'}) async {
  SharedPreferences.setMockInitialValues({});
  await tester.pumpWidget(_host(DatePickerScreen(initialMode: mode)));
  await tester.pumpAndSettle(const Duration(seconds: 3));
  expect(tester.takeException(), isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('initial state: weekoff failure shows error + Retry, calendar usable',
      (tester) async {
    _phoneViewport(tester);
    await _pumpPicker(tester);

    expect(find.textContaining('Employee ID not found'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.byType(CalendarWidget), findsOneWidget,
        reason: 'calendar must remain usable when weekoff config fails');

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
    expect(find.text('Retry'), findsOneWidget,
        reason: 'retry must keep failing gracefully with no employee session');
  });

  testWidgets('range mode: first date only never crashes (was null _endDate)',
      (tester) async {
    _phoneViewport(tester);
    await _pumpPicker(tester);

    await tester.tap(find.byIcon(Icons.arrow_forward_ios));
    await tester.pumpAndSettle();

    await tester.tap(find.text('15'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('now pick an end date'), findsOneWidget);

    final continueBtn = tester.widget<ElevatedButton>(find.byType(ElevatedButton));
    expect(continueBtn.onPressed, isNull,
        reason: 'Continue must stay disabled until end date is chosen');
  });

  testWidgets('range mode: same-day range counts as 1 day', (tester) async {
    _phoneViewport(tester);
    await _pumpPicker(tester);

    await tester.tap(find.byIcon(Icons.arrow_forward_ios));
    await tester.pumpAndSettle();

    await tester.tap(find.text('15'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(find.textContaining('1 day'), findsOneWidget);
    final continueBtn = tester.widget<ElevatedButton>(find.byType(ElevatedButton));
    expect(continueBtn.onPressed, isNotNull);
  });

  testWidgets('range mode: cross-month range works', (tester) async {
    _phoneViewport(tester);
    await _pumpPicker(tester);

    await tester.tap(find.byIcon(Icons.arrow_forward_ios));
    await tester.pumpAndSettle();
    await tester.tap(find.text('10'));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.arrow_forward_ios));
    await tester.pumpAndSettle();
    await tester.tap(find.text('5'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(find.textContaining('–'), findsOneWidget);
    final continueBtn = tester.widget<ElevatedButton>(find.byType(ElevatedButton));
    expect(continueBtn.onPressed, isNotNull);
  });

  testWidgets('single mode: rapid taps stay consistent and crash-free',
      (tester) async {
    _phoneViewport(tester);
    await _pumpPicker(tester, mode: 'single');

    await tester.tap(find.byIcon(Icons.arrow_forward_ios));
    await tester.pumpAndSettle();

    for (final day in ['3', '5', '7', '9', '11', '9']) {
      await tester.tap(find.text(day), warnIfMissed: false);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('4 days'), findsOneWidget);
  });

  testWidgets('back button cancels without a result', (tester) async {
    _phoneViewport(tester);
    SharedPreferences.setMockInitialValues({});

    DateSelection? received;
    bool popped = false;

    await tester.pumpWidget(_host(Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: ElevatedButton(
            child: const Text('open'),
            onPressed: () async {
              final r = await Navigator.push<DateSelection>(
                context,
                MaterialPageRoute(
                    builder: (_) => const DatePickerScreen(initialMode: 'range')),
              );
              received = r;
              popped = true;
            },
          ),
        ),
      ),
    )));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle(const Duration(seconds: 3));
    expect(find.byType(DatePickerScreen), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();

    expect(popped, isTrue);
    expect(received, isNull, reason: 'back must discard the selection');
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('calendar cannot navigate before current month', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(_host(Scaffold(
      body: SingleChildScrollView(
        child: CalendarWidget(
          selectionMode: 'single',
          weekoffDays: const [],
          onSelectionChanged: (single, start, end) {},
        ),
      ),
    )));
    await tester.pump();

    final back = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.arrow_back_ios));
    expect(back.onPressed, isNull,
        reason: 'back arrow must be disabled on the current month');

    final forward = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.arrow_forward_ios));
    expect(forward.onPressed, isNotNull);
  });
}
