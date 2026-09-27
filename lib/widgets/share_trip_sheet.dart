import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api_exception.dart';
import '../core/app_colors.dart';
import '../core/screen_theme.dart';
import '../core/support_contacts.dart';
import '../models/shared_trip_model.dart';
import '../services/share_trip_service.dart';
import '../services/storage_service.dart';
import 'trip_widgets.dart';

/// Lets the rider send a live link to their ride.
///
/// The sheet fetches the link itself, so it can be opened from anywhere that
/// knows the ride — the tracking screen and the SOS sheet both do.
Future<void> showShareTripSheet(BuildContext context, {required String rideId}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.transparent,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ShareTripSheet(rideId: rideId),
  );
}

class _ShareTripSheet extends StatefulWidget {
  final String rideId;

  const _ShareTripSheet({required this.rideId});

  @override
  State<_ShareTripSheet> createState() => _ShareTripSheetState();
}

class _ShareTripSheetState extends State<_ShareTripSheet> {
  ShareTripDetails? _details;
  String? _error;
  bool _loading = true;

  bool _copied = false;
  Timer? _copiedTimer;

  /// Said in the sheet: a snackbar would open underneath it.
  String? _notice;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    String? error;
    ShareTripDetails? details;
    try {
      final token = await StorageService.getToken();
      if (token == null || token.isEmpty) {
        error = 'Please log in again to share your trip.';
      } else if (widget.rideId.isEmpty) {
        error = "This ride can't be shared right now.";
      } else {
        details = await ShareTripService.fetchShareDetails(
          token: token,
          rideId: widget.rideId,
        );
      }
    } on ShareTripException catch (e) {
      error = e.message;
    } on NoInternetException {
      error = "You're offline. Check your connection and try again.";
    } on RequestTimeoutException {
      error = 'The connection is slow. Please try again.';
    } catch (e) {
      debugPrint('Share trip error: $e');
      error = "Couldn't get a share link. Please try again.";
    }

    if (!mounted) return;
    setState(() {
      _loading = false;
      _details = details;
      _error = error;
    });
  }

  // ── Actions ─────────────────────────────────────────────────────

  Future<void> _copyLink() async {
    final details = _details;
    if (details == null) return;
    await Clipboard.setData(ClipboardData(text: details.shareUrl));
    HapticFeedback.selectionClick();
    if (!mounted) return;
    _copiedTimer?.cancel();
    setState(() => _copied = true);
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _shareOnWhatsApp() => _open(
        Uri.parse(
          'https://wa.me/?text=${Uri.encodeComponent(_details!.text)}',
        ),
        failure: "Couldn't open WhatsApp.",
      );

  Future<void> _shareBySms() => _open(
        SupportContacts.smsUriFor('', body: _details!.text),
        failure: "Couldn't open Messages.",
      );

  /// The system share sheet — every other app the rider has.
  Future<void> _shareElsewhere(BuildContext buttonContext) async {
    final details = _details;
    if (details == null) return;

    // iPad anchors the share popover to the button that opened it.
    final box = buttonContext.findRenderObject() as RenderBox?;
    final origin =
        box == null ? null : box.localToGlobal(Offset.zero) & box.size;

    try {
      await SharePlus.instance.share(
        ShareParams(
          text: details.text,
          subject: 'Track my MyRide trip',
          sharePositionOrigin: origin,
        ),
      );
    } catch (e) {
      debugPrint('Share sheet error: $e');
      _say("Couldn't open sharing options.");
    }
  }

  Future<void> _open(Uri uri, {required String failure}) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (e) {
      debugPrint('Share launch error: $e');
    }
    _say(failure);
  }

  void _say(String message) {
    if (!mounted) return;
    setState(() => _notice = message);
  }

  // ── Build ───────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;

    return Container(
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 10, 20, bottom + 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: context.screenBorder,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            _header(),
            const SizedBox(height: 18),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: _loading
                    ? _loadingView()
                    : _details != null
                        ? _content(_details!)
                        : _errorView(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    final ink = brandInk(context);
    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: context.soft(ink, lightAlpha: .10),
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.share_location_rounded, color: ink, size: 23),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Share your trip',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: context.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Loved ones can follow your ride live.',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: context.textMuted,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Close',
          onPressed: () => Navigator.maybePop(context),
          icon: Icon(Icons.close_rounded, color: context.textMuted),
        ),
      ],
    );
  }

  Widget _content(ShareTripDetails details) {
    return Column(
      key: const ValueKey('content'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _preview(details.ride),
        const SizedBox(height: 14),
        _linkRow(details.shareUrl),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: _ShareTarget(
                icon: Icons.chat_rounded,
                label: 'WhatsApp',
                color: AppColors.whatsApp,
                onTap: (_) => _shareOnWhatsApp(),
              ),
            ),
            Expanded(
              child: _ShareTarget(
                icon: Icons.sms_rounded,
                label: 'Messages',
                color: AppColors.brandBlueDark,
                onTap: (_) => _shareBySms(),
              ),
            ),
            Expanded(
              child: _ShareTarget(
                icon: Icons.more_horiz_rounded,
                label: 'More',
                color: context.textSecondary,
                onTap: _shareElsewhere,
              ),
            ),
          ],
        ),
        if (_notice != null) ...[
          const SizedBox(height: 12),
          Text(
            _notice!,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: AppColors.error,
            ),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.lock_outline_rounded, size: 13, color: context.textMuted),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                'Anyone with this link can see your live location.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: context.textMuted,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _preview(SharedTripSummary ride) {
    final driver = ride.driver;
    final vehicle =
        driver.vehicleModel.isNotEmpty ? driver.vehicleModel : ride.vehicleName;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.screenBackground,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (ride.customRideId.isNotEmpty)
                Text(
                  '#${ride.customRideId}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                    color: context.textMuted,
                  ),
                ),
              const Spacer(),
              TripStatusChip(ride.status),
            ],
          ),
          if (driver.name.isNotEmpty) ...[
            const SizedBox(height: 12),
            DriverSummary(
              name: driver.name,
              rating: driver.rating,
              vehicle: vehicle,
              plate: driver.vehicleNumber,
              avatarRadius: 21,
            ),
          ],
          if (ride.pickupAddress.isNotEmpty || ride.dropAddress.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Divider(height: 1, color: context.screenBorder),
            ),
            TripRoute(
              pickup: ride.pickupAddress,
              drop: ride.dropAddress,
              maxLines: 1,
            ),
          ],
        ],
      ),
    );
  }

  Widget _linkRow(String url) {
    final display = url.replaceFirst(RegExp(r'^https?://'), '');
    final accent = _copied ? AppColors.green : brandInk(context);

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.screenBorder),
      ),
      child: Row(
        children: [
          Icon(Icons.link_rounded, size: 19, color: context.textMuted),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              display,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: context.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          TextButton.icon(
            onPressed: _copyLink,
            style: TextButton.styleFrom(
              foregroundColor: accent,
              backgroundColor: context.soft(accent, lightAlpha: .08),
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            icon: Icon(
              _copied ? Icons.check_rounded : Icons.copy_rounded,
              size: 16,
            ),
            label: Text(
              _copied ? 'Copied' : 'Copy',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }

  Widget _loadingView() {
    Widget bar(double width, {double height = 12}) => Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: context.screenBorder,
            borderRadius: BorderRadius.circular(6),
          ),
        );

    return Column(
      key: const ValueKey('loading'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.screenBackground,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 21,
                    backgroundColor: context.screenBorder,
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      bar(120),
                      const SizedBox(height: 8),
                      bar(80),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),
              bar(double.infinity),
              const SizedBox(height: 10),
              bar(180),
            ],
          ),
        ),
        const SizedBox(height: 14),
        bar(double.infinity, height: 50),
        const SizedBox(height: 22),
        const Center(
          child: SizedBox.square(
            dimension: 22,
            child: CircularProgressIndicator(strokeWidth: 2.4),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Creating your live link…',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: context.textMuted,
          ),
        ),
      ],
    );
  }

  Widget _errorView() {
    return Column(
      key: const ValueKey('error'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Center(
          child: Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: context.soft(AppColors.error, lightAlpha: .08),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.link_off_rounded,
              color: AppColors.error,
              size: 26,
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          _error ?? "Couldn't get a share link.",
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            height: 1.4,
            fontWeight: FontWeight.w700,
            color: context.textPrimary,
          ),
        ),
        const SizedBox(height: 18),
        SizedBox(
          height: 50,
          child: FilledButton.icon(
            onPressed: _load,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.brandPrimary,
              foregroundColor: AppColors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: const Icon(Icons.refresh_rounded, size: 20),
            label: const Text(
              'Try again',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
            ),
          ),
        ),
      ],
    );
  }
}

/// One way to share: a tinted circle with the app's icon, and its name.
class _ShareTarget extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;

  /// Handed the target's own context, for anchoring the iPad share popover.
  final void Function(BuildContext) onTap;

  const _ShareTarget({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Share via $label',
      excludeSemantics: true,
      child: InkWell(
        onTap: () => onTap(context),
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: context.soft(color, lightAlpha: .12, darkAlpha: .22),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: color, size: 26),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: context.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
