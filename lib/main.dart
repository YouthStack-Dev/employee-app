import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'constants/app_theme.dart';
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
      runApp(MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.white,
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'Unable to initialize the app. Please restart or reinstall.',
                style: const TextStyle(color: Colors.red, fontSize: 14),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ));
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
final GlobalKey<ScaffoldMessengerState> scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

class _MyAppState extends State<MyApp> {

  @override
  void initState() {
    super.initState();
    NotificationService().initialize(navigatorKey);
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()),
        ChangeNotifierProvider(create: (_) => BookingProvider()),
        ChangeNotifierProvider(create: (_) => AnnouncementProvider()),
        ChangeNotifierProvider(create: (_) => ChatProvider()),
        ChangeNotifierProvider(create: (_) => NodalProvider()),
        ChangeNotifierProvider(create: (_) => NotificationProvider()),
        ChangeNotifierProvider(
          create: (_) => TimeFormatProvider()..load(),
        ),
      ],
      child: MaterialApp(
        title: 'Employee App',
        navigatorKey: navigatorKey,
        scaffoldMessengerKey: scaffoldMessengerKey,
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
