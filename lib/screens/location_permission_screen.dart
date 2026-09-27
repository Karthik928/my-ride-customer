import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import '../core/app_colors.dart';
import '../core/screen_theme.dart';
import '../widgets/primary_button.dart';

class LocationPermissionScreen extends StatefulWidget {
  const LocationPermissionScreen({super.key});

  @override
  State<LocationPermissionScreen> createState() =>
      _LocationPermissionScreenState();
}

class _LocationPermissionScreenState extends State<LocationPermissionScreen> {
  bool _requesting = false;

  void _goHome() {
    if (!mounted) return;
    Navigator.pushReplacementNamed(context, '/home');
  }

  void _showMsg(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _requestPermission() async {
    if (_requesting) return;
    setState(() => _requesting = true);

    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (!mounted) return;
        _showMsg('Please enable location services to continue.');
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (!mounted) return;

      if (permission == LocationPermission.deniedForever) {
        _showMsg('Location permission blocked. Enable it from Settings.');
        _goHome();
        return;
      }

      if (permission == LocationPermission.denied) {
        _showMsg('Location permission is needed to find nearby drivers.');
        return;
      }

      _goHome();
    } catch (e) {
      if (mounted) _showMsg('Something went wrong. Please try again.');
    } finally {
      if (mounted) setState(() => _requesting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.screenBackground,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(22),
          children: [
            const SizedBox(height: 12),
            Image.asset(
              'assets/images/logo.png',
              width: 72,
              height: 72,
              fit: BoxFit.contain,
            ),
            const SizedBox(height: 10),
            Text(
              "Fast . Safe . Premium Rides",
              textAlign: TextAlign.center,
              style: TextStyle(
                color: context.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 48),
            Center(
              child: Container(
                width: 135,
                height: 135,
                decoration: BoxDecoration(
                  color: context.screenSurface,
                  borderRadius: BorderRadius.circular(34),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.brandPrimary.withValues(alpha: .18),
                      blurRadius: 28,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: Center(
                  child: Container(
                    width: 82,
                    height: 82,
                    decoration: BoxDecoration(
                      color: AppColors.brandPrimary.withValues(alpha: .10),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.location_on_rounded,
                      color: AppColors.brandPrimary,
                      size: 50,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 30),
            Text(
              "Enable Location",
              textAlign: TextAlign.center,
              style: TextStyle(
                color: context.textPrimary,
                fontSize: 28,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              "Allow location access to find nearby drivers, calculate accurate fares, and show live tracking.",
              textAlign: TextAlign.center,
              style: TextStyle(
                color: context.textMuted,
                height: 1.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 22),
            _featureRow(
              context: context,
              icon: Icons.local_taxi_rounded,
              title: "Nearby Drivers",
              subtitle: "Find available drivers around you faster.",
            ),
            const SizedBox(height: 12),
            _featureRow(
              context: context,
              icon: Icons.route_rounded,
              title: "Accurate Fare",
              subtitle: "Calculate distance, duration and fare clearly.",
            ),
            const SizedBox(height: 28),
            PrimaryButton(
              title: _requesting ? "Requesting..." : "Allow Location Access",
              onTap: () {
                if (!_requesting) _requestPermission();
              },
            ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: _requesting ? null : _goHome,
              child: Text(
                "Maybe Later",
                style: TextStyle(
                  color: context.textMuted,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _featureRow({
    required BuildContext context,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: context.screenBorder),
        boxShadow: context.screenShadow,
      ),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: context.soft(AppColors.brandPrimary),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, color: AppColors.brandPrimary),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: context.textPrimary,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: context.textMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
