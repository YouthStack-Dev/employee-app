import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../constants/app_theme.dart';
import '../constants/error_messages.dart';
import '../providers/auth_provider.dart';
import 'login_screen.dart';
import 'schedules_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  Timer? _fallbackTimer;
  bool _showFallback = false;
  bool _navigated = false;
  int _checkGeneration = 0;

  @override
  void initState() {
    super.initState();
    _startFallbackTimer();
    _checkAuth();
  }

  @override
  void dispose() {
    _fallbackTimer?.cancel();
    _checkGeneration++;
    super.dispose();
  }

  void _startFallbackTimer() {
    _fallbackTimer?.cancel();
    _fallbackTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && !_navigated) setState(() => _showFallback = true);
    });
  }

  Future<void> _checkAuth() async {
    if (!mounted) return;
    final generation = ++_checkGeneration;
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    var isLoggedIn = false;
    try {
      isLoggedIn = await authProvider.checkLoginStatus().timeout(
        const Duration(seconds: 12),
        onTimeout: () {
          authProvider.clearLocalSession(
            sessionMessage: AppErrorMessages.sessionUnverified,
          );
          return false;
        },
      );
    } catch (e) {
      debugPrint('Auth check error: $e');
      authProvider.clearLocalSession(
        sessionMessage: AppErrorMessages.sessionUnverified,
      );
    }

    if (!mounted || generation != _checkGeneration || _navigated) return;
    _navigate(isLoggedIn);
  }

  void _navigate(bool isLoggedIn) {
    if (!mounted || _navigated) return;
    _navigated = true;
    _fallbackTimer?.cancel();
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        pageBuilder: (_, _, _) =>
            isLoggedIn ? const SchedulesScreen() : const LoginScreen(),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
        transitionDuration: const Duration(milliseconds: 150),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: FxColors.surfaceContainerLowest,
      body: Stack(
        children: [
          Positioned(
            top: -100,
            right: -100,
            child: _BlurredGradient(
              size: 320,
              color: FxColors.primary.withValues(alpha: 0.06),
            ),
          ),
          Positioned(
            bottom: -100,
            left: -100,
            child: _BlurredGradient(
              size: 280,
              color: FxColors.secondary.withValues(alpha: 0.05),
            ),
          ),
          SafeArea(
            child: SizedBox(
              width: double.infinity,
              child: Column(
                children: [
                  const Spacer(),
                  Text('MLT Technologies', style: FxText.displayLg()),
                  const Spacer(),
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: Stack(
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: FxColors.surfaceContainerHigh,
                              width: 3,
                            ),
                          ),
                        ),
                        const CircularProgressIndicator(
                          strokeWidth: 3,
                          valueColor: AlwaysStoppedAnimation(FxColors.primary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    _showFallback
                        ? 'Still trying to restore your session'
                        : 'Initializing Secure Session',
                    textAlign: TextAlign.center,
                    style: FxText.labelSm(),
                  ),
                  if (_showFallback) ...[
                    const SizedBox(height: 8),
                    Text(
                      'You can continue to login instead of waiting.',
                      textAlign: TextAlign.center,
                      style: FxText.bodySm(),
                    ),
                    TextButton(
                      key: const Key('splash_continue_to_login'),
                      onPressed: () => _navigate(false),
                      child: const Text('Continue to login'),
                    ),
                  ],
                  const SizedBox(height: 64),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BlurredGradient extends StatelessWidget {
  final double size;
  final Color color;
  const _BlurredGradient({required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color, Colors.transparent],
            stops: const [0.0, 1.0],
          ),
        ),
      ),
    );
  }
}
