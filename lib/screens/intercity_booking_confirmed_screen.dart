import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_colors.dart';
import '../models/intercity_models.dart';

// ══════════════════════════════════════════════════════════════════════════════
//  DESIGN TOKENS — mirrors _T in intercity_rides_screen.dart
// ══════════════════════════════════════════════════════════════════════════════

abstract final class _T {
  static bool _dark = false;

  static void configure(BuildContext context) {
    _dark = Theme.of(context).brightness == Brightness.dark;
  }

  static Color get bg =>
      _dark ? AppColors.darkScaffoldBg : AppColors.lightScaffoldBg;
  static Color get surface =>
      _dark ? AppColors.darkSurface : AppColors.lightSurface;
  static Color get border =>
      _dark ? AppColors.darkBorder : AppColors.lightBorder;
  static Color get textPri =>
      _dark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
  static Color get textSec =>
      _dark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
  static Color get textHint =>
      _dark ? AppColors.darkTextMuted : AppColors.lightTextMuted;

  static const Color green = AppColors.green;
  static const Color drop = AppColors.routeOrange;

  static const double r14 = 14;
  static const double r18 = 18;

  static List<BoxShadow> get shadowXs => [
        BoxShadow(
          color: AppColors.black.withAlpha(10),
          blurRadius: 6,
          offset: const Offset(0, 1),
        ),
      ];
}

// ══════════════════════════════════════════════════════════════════════════════
//  INTERCITY BOOKING CONFIRMED — a reserved trip has no driver yet
// ══════════════════════════════════════════════════════════════════════════════

class IntercityBookingConfirmedScreen extends StatelessWidget {
  final IntercityTrip trip;
  final String vehicleName;
  final int fare;
  final String paymentMethod;
  final String bookingId;

  const IntercityBookingConfirmedScreen({
    super.key,
    required this.trip,
    required this.vehicleName,
    required this.fare,
    required this.paymentMethod,
    required this.bookingId,
  });

  /// Last 8 characters — enough for a rider to quote to support, short enough
  /// to read out. Empty when the backend did not return an id.
  String get _shortId {
    if (bookingId.isEmpty) return '';
    return bookingId.length <= 8
        ? bookingId.toUpperCase()
        : bookingId.substring(bookingId.length - 8).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    _T.configure(context);

    return Scaffold(
      backgroundColor: _T.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 24, 18, 24),
          children: [
            _buildHero(context),
            const SizedBox(height: 26),
            _buildRouteCard(),
            const SizedBox(height: 14),
            _buildDetailsCard(),
            const SizedBox(height: 14),
            _buildNextStepsCard(),
          ],
        ),
      ),
      bottomNavigationBar: _buildFooter(context),
    );
  }

  Widget _buildHero(BuildContext context) {
    final departure = trip.schedule.isNow
        ? 'as soon as possible'
        : intercityDateTimeLabel(trip.schedule.dateTime!);

    return Column(
      children: [
        Container(
          width: 96,
          height: 96,
          decoration: BoxDecoration(
            color: _T.green.withAlpha(30),
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.check_circle_rounded,
            color: _T.green,
            size: 62,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'Trip reserved',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: _T.textPri,
            fontSize: 25,
            fontWeight: FontWeight.w900,
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'We will assign a verified driver for your '
          '${trip.pickup.shortLabel} → ${trip.drop.shortLabel} trip and '
          'notify you before you leave $departure.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: _T.textSec,
            fontSize: 13.5,
            height: 1.45,
          ),
        ),
        if (_shortId.isNotEmpty) ...[
          const SizedBox(height: 14),
          GestureDetector(
            onTap: () async {
              HapticFeedback.selectionClick();
              await Clipboard.setData(ClipboardData(text: bookingId));
              if (!context.mounted) return;
              ScaffoldMessenger.of(context)
                ..clearSnackBars()
                ..showSnackBar(
                  const SnackBar(
                    content: Text('Booking ID copied'),
                    behavior: SnackBarBehavior.floating,
                    margin: EdgeInsets.fromLTRB(16, 0, 16, 12),
                    duration: Duration(seconds: 2),
                  ),
                );
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: _T.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: _T.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Booking #$_shortId',
                    style: TextStyle(
                      color: _T.textSec,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(Icons.copy_rounded, size: 13, color: _T.textHint),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _card({required Widget child}) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _T.surface,
          borderRadius: BorderRadius.circular(_T.r18),
          border: Border.all(color: _T.border),
          boxShadow: _T.shadowXs,
        ),
        child: child,
      );

  Widget _buildRouteCard() {
    return _card(
      child: Column(
        children: [
          _routeRow(
            color: _T.green,
            label: 'PICKUP',
            address: trip.pickup.address,
          ),
          _divider(),
          _routeRow(
            color: _T.drop,
            label: 'DROP',
            address: trip.drop.address,
          ),
        ],
      ),
    );
  }

  Widget _routeRow({
    required Color color,
    required String label,
    required String address,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 10,
          height: 10,
          margin: const EdgeInsets.only(top: 5),
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: _T.textHint,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.8,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                address,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _T.textPri,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDetailsCard() {
    return _card(
      child: Column(
        children: [
          _detailRow('Trip type', trip.tripType.label),
          _divider(),
          _detailRow(
            'Departure',
            trip.schedule.isNow
                ? 'As soon as possible'
                : intercityDateTimeLabel(trip.schedule.dateTime!),
          ),
          if (trip.returnAt != null) ...[
            _divider(),
            _detailRow('Return', intercityDateTimeLabel(trip.returnAt!)),
          ],
          _divider(),
          _detailRow('Vehicle', vehicleName),
          _divider(),
          _detailRow(
            'Payment',
            paymentMethod == 'ONLINE' ? 'Online' : 'Cash',
          ),
          _divider(),
          _detailRow(
            trip.isRoundTrip ? 'Total (both legs)' : 'Estimated fare',
            '₹$fare',
            emphasise: true,
          ),
        ],
      ),
    );
  }

  Widget _divider() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Divider(height: 1, color: _T.border),
      );

  Widget _detailRow(String label, String value, {bool emphasise = false}) {
    return Row(
      children: [
        Text(
          label,
          style: TextStyle(color: _T.textSec, fontSize: 13),
        ),
        const Spacer(),
        Flexible(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: TextStyle(
              color: _T.textPri,
              fontSize: emphasise ? 16 : 13.5,
              fontWeight: emphasise ? FontWeight.w900 : FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildNextStepsCard() {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'What happens next',
            style: TextStyle(
              color: _T.textPri,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 12),
          _step(
            Icons.person_search_rounded,
            'We assign a driver for your route and share their details with '
            'you before departure.',
          ),
          const SizedBox(height: 10),
          _step(
            Icons.notifications_active_rounded,
            'You get a notification when the driver is on the way.',
          ),
          const SizedBox(height: 10),
          _step(
            Icons.receipt_long_rounded,
            'The final fare can change with tolls, permits and waiting time on '
            'the route.',
          ),
        ],
      ),
    );
  }

  Widget _step(IconData icon, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 17, color: _T.textHint),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: _T.textSec,
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFooter(BuildContext context) {
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        decoration: BoxDecoration(
          color: _T.surface,
          border: Border(top: BorderSide(color: _T.border)),
        ),
        child: Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 52,
                child: OutlinedButton(
                  onPressed: () => Navigator.pushNamed(context, '/history'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _T.textPri,
                    side: BorderSide(color: _T.border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(_T.r14),
                    ),
                  ),
                  child: const Text(
                    'My trips',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                height: 52,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(context),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.brandPrimary,
                    foregroundColor: AppColors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(_T.r14),
                    ),
                  ),
                  child: const Text(
                    'Done',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
