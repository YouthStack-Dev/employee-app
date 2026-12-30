import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'constants/app_theme.dart';
import 'constants/error_messages.dart';
import 'providers/auth_provider.dart';
import 'providers/booking_provider.dart';
import 'providers/announcement_provider.dart';
import 'providers/chat_provider.dart';
import 'providers/nodal_provider.dart';
import 'providers/notification_provider.dart';
import 'providers/time_format_provider.dart';
import 'screens/login_screen.dart';
import 'screens/schedules_screen.dart';
import 'screens/splash_screen.dart';
import 'screens/create_booking_screen.dart';
import 'services/connectivity_service.dart';
import 'services/notification_service.dart';
import 'services/session_events.dart';
import 'widgets/connectivity_widgets.dart';

import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize connectivity monitoring early
  ConnectivityService();

  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  } catch (e) {
    if (Firebase.apps.isNotEmpty) {
      // Already initialized, continue normally
    } else {
      runApp(
        MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.white,
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Firebase Error:\n$e',
                  style: const TextStyle(color: Colors.red, fontSize: 14),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
        ),
      );
      return;
    }
  }
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

class _MyAppState extends State<MyApp> {
  late final AuthProvider _authProvider;
  late final BookingProvider _bookingProvider;
  late final AnnouncementProvider _announcementProvider;
  late final ChatProvider _chatProvider;
  late final NodalProvider _nodalProvider;
  late final NotificationProvider _notificationProvider;
  bool _handlingExpiredSession = false;

  @override
  void initState() {
    super.initState();
    _authProvider = AuthProvider();
    _bookingProvider = BookingProvider();
    _announcementProvider = AnnouncementProvider();
    _chatProvider = ChatProvider();
    _nodalProvider = NodalProvider();
    _notificationProvider = NotificationProvider();
    SessionEvents.onSessionCleared = _clearInMemorySession;
    SessionEvents.onSessionExpired = _handleExpiredSession;
    _authProvider.addListener(_resetExpiryGuardAfterLogin);
    NotificationService().initialize(navigatorKey);
  }

  void _clearInMemorySession() {
    _authProvider.clearLocalSession();
    _clearTenantProviders();
  }

  void _clearTenantProviders() {
    _bookingProvider.clearSessionState();
    _announcementProvider.clearSessionState();
    _chatProvider.clearSessionState();
    _nodalProvider.clearSessionState();
    _notificationProvider.clearSessionState();
  }

  Future<void> _handleExpiredSession() async {
    if (_handlingExpiredSession) return;
    _handlingExpiredSession = true;
    _authProvider.clearLocalSession(
      sessionMessage: AppErrorMessages.sessionExpired,
    );
    _clearTenantProviders();

    // Remove every authenticated route (including booking/payment screens and
    // open dialogs) instead of leaving a signed-out dashboard behind.
    navigatorKey.currentState?.pushNamedAndRemoveUntil(
      '/login',
      (route) => false,
      arguments: AppErrorMessages.sessionExpired,
    );
  }

  void _resetExpiryGuardAfterLogin() {
    if (_authProvider.user != null) _handlingExpiredSession = false;
  }

  @override
  void dispose() {
    _authProvider.removeListener(_resetExpiryGuardAfterLogin);
    SessionEvents.onSessionCleared = null;
    SessionEvents.onSessionExpired = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: _authProvider),
        ChangeNotifierProvider.value(value: _bookingProvider),
        ChangeNotifierProvider.value(value: _announcementProvider),
        ChangeNotifierProvider.value(value: _chatProvider),
        ChangeNotifierProvider.value(value: _nodalProvider),
        ChangeNotifierProvider.value(value: _notificationProvider),
        ChangeNotifierProvider(create: (_) => TimeFormatProvider()..load()),
      ],
      child: MaterialApp(
        title: 'Employee App',
        navigatorKey: navigatorKey,
        theme: buildFxTheme(),
        scrollBehavior: const MaterialScrollBehavior().copyWith(
          physics: const BouncingScrollPhysics(),
        ),
        home: const SplashScreen(),
        routes: {
          '/login': (context) => const LoginScreen(),
          '/schedules': (context) => const SchedulesScreen(),
          '/create_booking': (context) => const CreateBookingScreen(),
        },
        builder: (context, child) {
          // Wrap entire app with connectivity banner
          return ConnectivityBanner(child: child ?? const SizedBox.shrink());
        },
      ),
    );
  }
}
