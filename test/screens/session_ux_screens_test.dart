import 'dart:async';

import 'package:employee_flutter/constants/error_messages.dart';
import 'package:employee_flutter/models/user_model.dart';
import 'package:employee_flutter/providers/auth_provider.dart';
import 'package:employee_flutter/screens/login_screen.dart';
import 'package:employee_flutter/screens/splash_screen.dart';
import 'package:employee_flutter/screens/tenant_switch_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _HangingAuthProvider extends AuthProvider {
  final Completer<bool> completer = Completer<bool>();
  final List<String?> clearedMessages = [];

  @override
  Future<bool> checkLoginStatus() => completer.future;

  @override
  void clearLocalSession({String? sessionMessage}) {
    clearedMessages.add(sessionMessage);
    super.clearLocalSession(sessionMessage: sessionMessage);
  }
}

class _TenantSwitchAuthProvider extends AuthProvider {
  _TenantSwitchAuthProvider({
    required this.tenants,
    required this.onSwitch,
    User? user,
    String? sessionMessage,
  }) : _testUser = user {
    if (sessionMessage != null) clearLocalSession(sessionMessage: sessionMessage);
  }

  final List<Map<String, dynamic>> tenants;
  final Future<bool> Function(String tenantId) onSwitch;
  final User? _testUser;
  String? _testError;

  @override
  User? get user => _testUser;

  @override
  String? get error => _testError;

  @override
  Future<List<Map<String, dynamic>>> getSwitchableTenants() async => tenants;

  @override
  Future<bool> switchTenant(String tenantId) async {
    final ok = await onSwitch(tenantId);
    _testError = ok ? null : 'Could not switch to $tenantId';
    notifyListeners();
    return ok;
  }
}

Widget _loginApp(AuthProvider auth) {
  return ChangeNotifierProvider<AuthProvider>.value(
    value: auth,
    child: const MaterialApp(home: LoginScreen()),
  );
}

Future<void> _openTenantSwitch(
  WidgetTester tester,
  _TenantSwitchAuthProvider auth,
  void Function(bool? result) onResult,
) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<AuthProvider>.value(
      value: auth,
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  final result = await Navigator.push<bool>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const TenantSwitchScreen(),
                    ),
                  );
                  onResult(result);
                },
                child: const Text('Open switch'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open switch'));
  await tester.pumpAndSettle();
}

void main() {
  group('SplashScreen session restoration', () {
    testWidgets('shows a fallback after 5 seconds and can continue to login',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final auth = _HangingAuthProvider();

      await tester.pumpWidget(
        ChangeNotifierProvider<AuthProvider>.value(
          value: auth,
          child: const MaterialApp(home: SplashScreen()),
        ),
      );

      expect(find.text('Initializing Secure Session'), findsOneWidget);
      expect(find.byKey(const Key('splash_continue_to_login')), findsNothing);

      await tester.pump(const Duration(seconds: 5));
      expect(find.text('Still trying to restore your session'), findsOneWidget);
      expect(
        find.byKey(const Key('splash_continue_to_login')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('splash_continue_to_login')));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);

      // Drain the auth-check timeout so no timer is left pending.
      await tester.pump(const Duration(seconds: 12));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
    });

    testWidgets(
        'times out an unresponsive auth check with unverified session copy',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final auth = _HangingAuthProvider();

      await tester.pumpWidget(
        ChangeNotifierProvider<AuthProvider>.value(
          value: auth,
          child: const MaterialApp(home: SplashScreen()),
        ),
      );

      await tester.pump(const Duration(seconds: 12));
      await tester.pumpAndSettle();

      expect(auth.clearedMessages, [AppErrorMessages.sessionUnverified]);
      expect(auth.sessionMessage, AppErrorMessages.sessionUnverified);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.text(AppErrorMessages.sessionUnverified), findsOneWidget);
      expect(find.text(AppErrorMessages.sessionExpired), findsNothing);
    });
  });

  group('LoginScreen defaults and notices', () {
    testWidgets('defaults to password login with remembered fields',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'last_login_method': 'password',
        'last_tenant_id': 'HS001',
        'last_username': 'alice@example.com',
      });

      await tester.pumpWidget(_loginApp(AuthProvider()));
      await tester.pumpAndSettle();

      expect(find.text('Welcome back'), findsOneWidget);
      expect(find.text('HS001'), findsOneWidget);
      expect(find.text('alice@example.com'), findsOneWidget);
      expect(find.text('Log in with email OTP'), findsOneWidget);
      expect(find.text('Log in with phone OTP'), findsOneWidget);
    });

    testWidgets('restores the remembered email OTP method', (tester) async {
      SharedPreferences.setMockInitialValues({
        'last_login_method': 'email_otp',
        'last_tenant_id': 'HS001',
        'last_username': 'alice@example.com',
      });

      await tester.pumpWidget(_loginApp(AuthProvider()));
      await tester.pumpAndSettle();

      expect(find.text('Email OTP login'), findsOneWidget);
      expect(find.text('Welcome back'), findsNothing);
      expect(find.text('alice@example.com'), findsOneWidget);
    });

    testWidgets('shows the session notice from AuthProvider', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final auth = AuthProvider()
        ..clearLocalSession(sessionMessage: AppErrorMessages.sessionExpired);

      await tester.pumpWidget(_loginApp(auth));
      await tester.pumpAndSettle();

      expect(find.text(AppErrorMessages.sessionExpired), findsOneWidget);
      expect(find.text('Welcome back'), findsOneWidget);
    });

    testWidgets('empty password submission shows inline validation errors',
        (tester) async {
      SharedPreferences.setMockInitialValues({});

      await tester.pumpWidget(_loginApp(AuthProvider()));
      await tester.pumpAndSettle();

      final loginButton = find.text('Log in');
      await tester.ensureVisible(loginButton);
      await tester.pumpAndSettle();
      await tester.tap(loginButton);
      await tester.pumpAndSettle();

      expect(find.text('Enter your organization ID'), findsOneWidget);
      expect(find.text('Enter your email or username'), findsOneWidget);
      // The password hint and the validation error share this copy.
      expect(find.text('Enter your password'), findsNWidgets(2));
    });
  });

  group('TenantSwitchScreen', () {
    User currentUser() =>
        User(employeeId: 1, tenantId: 'T1', tenantName: 'Org One');

    const tenants = [
      {'tenant_id': 'T2', 'name': 'Org Two'},
      {'tenant_id': 'T3', 'name': 'Org Three'},
    ];

    testWidgets('retry re-attempts the tenant that failed, not the first',
        (tester) async {
      final calls = <String>[];
      bool? result;
      final auth = _TenantSwitchAuthProvider(
        tenants: tenants,
        user: currentUser(),
        onSwitch: (tenantId) async {
          calls.add(tenantId);
          return calls.length >= 2;
        },
      );

      await _openTenantSwitch(tester, auth, (value) => result = value);

      expect(find.text('Org Two'), findsOneWidget);
      expect(find.text('Org Three'), findsOneWidget);

      await tester.tap(find.text('Org Three'));
      await tester.pumpAndSettle();

      expect(calls, ['T3']);
      expect(find.text('Could not switch to T3'), findsOneWidget);

      final retry = find.text('Try again');
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      await tester.tap(retry);
      await tester.pumpAndSettle();

      expect(calls, ['T3', 'T3']);
      expect(result, isTrue);
      expect(find.byType(TenantSwitchScreen), findsNothing);
    });

    testWidgets('locks tenant choices while a switch is in flight',
        (tester) async {
      final gate = Completer<bool>();
      final calls = <String>[];
      bool? result;
      final auth = _TenantSwitchAuthProvider(
        tenants: tenants,
        user: currentUser(),
        onSwitch: (tenantId) async {
          calls.add(tenantId);
          return gate.future;
        },
      );

      await _openTenantSwitch(tester, auth, (value) => result = value);

      await tester.tap(find.text('Org Two'));
      await tester.pump();

      expect(calls, ['T2']);
      expect(find.text('Switching to Org Two'), findsOneWidget);

      // The blocking overlay and disabled tiles must prevent a second switch.
      await tester.tap(find.text('Org Three'), warnIfMissed: false);
      await tester.pump();
      expect(calls, ['T2']);

      gate.complete(true);
      await tester.pumpAndSettle();

      expect(result, isTrue);
      expect(find.byType(TenantSwitchScreen), findsNothing);
    });

    testWidgets('signed-out state offers a login recovery action',
        (tester) async {
      bool? result;
      final auth = _TenantSwitchAuthProvider(
        tenants: const [],
        user: null,
        sessionMessage: AppErrorMessages.sessionExpired,
        onSwitch: (_) async => false,
      );

      await _openTenantSwitch(tester, auth, (value) => result = value);

      expect(find.text(AppErrorMessages.sessionExpired), findsOneWidget);
      expect(find.text('Log in again'), findsOneWidget);
      expect(result, isNull);
    });
  });
}
