import 'dart:async';
import 'package:flutter/material.dart';
import '../core/app_colors.dart';
import '../core/launch_flow.dart';
import '../core/screen_theme.dart';
import '../services/storage_service.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  static const _splashDuration = Duration(seconds: 3);

  late AnimationController fadeController;
  late Animation<double> fadeAnimation;

  @override
  void initState() {
    super.initState();

    fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );

    fadeAnimation = CurvedAnimation(
      parent: fadeController,
      curve: Curves.easeIn,
    );

    fadeController.forward();
    init();
  }

  Future<void> init() async {
    final language = await StorageService.getLanguage();
    final route = await LaunchFlow.initialRoute();

    await Future.delayed(_splashDuration);

    if (!mounted) return;

    // Nobody has picked a language yet — that only happens on a fresh install,
    // and the language screen carries on into the app itself.
    if (language == null || language.isEmpty) {
      Navigator.pushReplacementNamed(context, '/language');
      return;
    }

    Navigator.pushReplacementNamed(context, route);
  }

  @override
  void dispose() {
    fadeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.screenSurface,
      body: FadeTransition(
        opacity: fadeAnimation,
        child: SafeArea(
          child: Column(
            children: [
              const Spacer(flex: 4),
              Image.asset(
                'assets/images/Icon.png',
                width: 160,
                height: 160,
                fit: BoxFit.contain,
              ),
              const Spacer(flex: 6),
              const Text(
                'Your ride, our priority.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppColors.brandPrimary,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Always on time.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppColors.brandAccent,
                ),
              ),
              const SizedBox(height: 20),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 100),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0.0, end: 1.0),
                    duration: _splashDuration,
                    curve: Curves.linear,
                    builder: (context, value, _) => LinearProgressIndicator(
                      value: value,
                      minHeight: 4,
                      backgroundColor: context.screenBorder,
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        AppColors.brandAccent,
                      ),
                    ),
                  ),
                ),
              ),
              const Spacer(flex: 3),
            ],
          ),
        ),
      ),
    );
  }
}
