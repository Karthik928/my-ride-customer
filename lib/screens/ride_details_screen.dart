import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_colors.dart';
import '../core/money.dart';
import '../core/screen_theme.dart';
import '../core/support_contacts.dart';
import '../core/vehicle_art.dart';
import '../models/cancel_reason.dart';
import '../models/ride_details_model.dart';
import '../models/sos_alert_model.dart';
import '../services/api_service.dart';
import '../services/sos_service.dart';
import '../services/storage_service.dart';
import '../widgets/rate_ride_card.dart';
import '../widgets/sos_sheet.dart';
import 'help_support_screen.dart';

/// One ride, in full: where it went, who drove it, what it cost and how that
/// total was arrived at.
///
/// The fare is the point of this screen. Every component the backend sends is
/// itemised, zero-valued ones are left out so the column stays readable, and
/// the platform's booking & convenience fee is always shown even at zero —
/// that one is a charge riders should never have to go looking for.
class RideDetailsScreen extends StatefulWidget {
  final String rideId;

  const RideDetailsScreen({
    super.key,
    required this.rideId,
  });

  @override
  State<RideDetailsScreen> createState() => _RideDetailsScreenState();
}

class _RideDetailsScreenState extends State<RideDetailsScreen>
    with SingleTickerProviderStateMixin {
  RideDetails? _ride;

  /// A rating given on this screen. Shown straight away, and kept even if the
  /// refresh that follows comes back without it.
  int? _givenRating;

  bool _loading = true;
  String _errorMessage = '';

  late final AnimationController _animController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
  );
  late final Animation<double> _fadeAnim = CurvedAnimation(
    parent: _animController,
    curve: Curves.easeOut,
  );

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  /// [silent] keeps the ride on screen while refreshing, for pull-to-refresh.
  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _errorMessage = '';
      });
    }

    final token = await StorageService.getToken();
    if (!mounted) return;

    if (token == null || token.isEmpty) {
      setState(() {
        _loading = false;
        _errorMessage = 'Session expired. Please log in again.';
      });
      return;
    }

    try {
      final res = await ApiService.rideDetails(
        token: token,
        rideId: widget.rideId,
      );
      if (!mounted) return;

      // An empty response means the session expired: the handler has already
      // started a logout, so leave the screen quiet rather than stacking an
      // error behind the dialog.
      if (res.isEmpty) {
        setState(() => _loading = false);
        return;
      }

      final data = res['data'] is List && (res['data'] as List).isNotEmpty
          ? (res['data'] as List).first
          : res['data'];

      setState(() {
        _loading = false;
        if (res['success'] == true && data is Map) {
          _ride = RideDetails.fromJson(Map<String, dynamic>.from(data));
          _errorMessage = '';
        } else if (_ride == null) {
          _errorMessage = res['message']?.toString().isNotEmpty == true
              ? res['message'].toString()
              : "Couldn't load this ride. Please try again.";
        }
      });
    } catch (e) {
      // rideDetails throws on timeout, dead connection or an unparseable body.
      // Unhandled, that left this screen on its spinner for good.
      debugPrint('Ride details load failed: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (_ride == null) {
          _errorMessage = "Couldn't load this ride. Please try again.";
        }
      });
    }

    if (!mounted) return;
    _animController.forward();
  }

  // ─── Accents (semantic, read the same in both themes) ──────────────────────

  static const _green = AppColors.green;
  static const _red = AppColors.error;
  static const _blue = AppColors.brandPrimary;
  static const _purple = AppColors.purple;
  static const _indigo = AppColors.indigo;
  static const _amber = AppColors.amber;

  Color get _statusAccent {
    final ride = _ride;
    if (ride == null) return _blue;
    if (ride.isCompleted) return _green;
    if (ride.isCancelled) return _red;
    return AppColors.brandBlue;
  }

  Future<void> _callDriver(String phone) async {
    final uri = SupportContacts.phoneUriFor(phone);
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened) _showMsg('Unable to open the dialer');
    } catch (_) {
      _showMsg('Unable to open the dialer');
    }
  }

  Future<void> _copy(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    _showMsg('$label copied');
  }

  void _showMsg(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _openSupport() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const HelpSupportScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ride = _ride;

    if (_loading && ride == null) {
      return Scaffold(
        backgroundColor: context.screenBackground,
        body: Center(
          child: CircularProgressIndicator(
            color: context.textPrimary,
            strokeWidth: 2.5,
          ),
        ),
      );
    }

    if (ride == null) {
      return Scaffold(
        backgroundColor: context.screenBackground,
        appBar: AppBar(
          backgroundColor: context.screenBackground,
          elevation: 0,
          iconTheme: IconThemeData(color: context.textPrimary),
        ),
        body: _errorView(context),
      );
    }

    return Scaffold(
      backgroundColor: context.screenBackground,
      body: RefreshIndicator(
        onRefresh: () => _load(silent: true),
        color: AppColors.brandPrimary,
        child: FadeTransition(
          opacity: _fadeAnim,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              _header(context, ride),
              SliverToBoxAdapter(
                child: Padding(
                  // The page runs edge to edge, under the system navigation
                  // bar — its inset is added so the last card clears it.
                  padding: EdgeInsets.fromLTRB(
                    16,
                    16,
                    16,
                    28 + MediaQuery.viewPaddingOf(context).bottom,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (ride.tripTags.isNotEmpty) ...[
                        _tagRow(context, ride),
                        const SizedBox(height: 16),
                      ],
                      _routeCard(context, ride),
                      // Unrated, the ask sits near the top where it is seen;
                      // rated or reviewed, it drops to a summary further down
                      // and never asks again.
                      if (ride.isCompleted && !_isReviewed(ride)) ...[
                        const SizedBox(height: 14),
                        _rateCard(ride),
                      ],
                      if (ride.isCancelled &&
                          ride.cancellationReason.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        _cancellationCard(context, ride),
                      ],
                      if (!ride.driver.isEmpty || !ride.vehicle.isEmpty) ...[
                        const SizedBox(height: 14),
                        _driverCard(context, ride),
                      ],
                      const SizedBox(height: 14),
                      _fareCard(context, ride),
                      if (ride.isParcel) ...[
                        const SizedBox(height: 14),
                        _parcelCard(context, ride),
                      ],
                      const SizedBox(height: 14),
                      _timelineCard(context, ride),
                      if (_isReviewed(ride)) ...[
                        const SizedBox(height: 14),
                        _rateCard(ride),
                      ],
                      const SizedBox(height: 14),
                      _helpCard(context, ride),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─── Header ────────────────────────────────────────────────────────────────

  Widget _header(BuildContext context, RideDetails ride) {
    final accent = _statusAccent;
    final reference = ride.rideId.isNotEmpty ? ride.rideId : widget.rideId;

    final gradient = ride.isCancelled
        ? [AppColors.errorSurfaceDark, AppColors.error.withValues(alpha: 0.85)]
        : [AppColors.brandPrimaryDark, AppColors.brandPrimary];

    final when = ride.endedAt ?? ride.startedAt ?? ride.bookedAt;

    return SliverAppBar(
      expandedHeight: 262,
      pinned: true,
      stretch: true,
      backgroundColor: gradient.first,
      elevation: 0,
      systemOverlayStyle: SystemUiOverlayStyle.light,
      leading: IconButton(
        onPressed: () => Navigator.pop(context),
        icon: _glassIcon(Icons.arrow_back_ios_new_rounded),
        tooltip: 'Back',
      ),
      // SOS rides the pinned bar, so it stays in reach at any scroll.
      actions: [
        _sosButton(ride),
        IconButton(
          onPressed: _openSupport,
          icon: _glassIcon(Icons.support_agent_rounded),
          tooltip: 'Help & Support',
        ),
        const SizedBox(width: 4),
      ],
      flexibleSpace: FlexibleSpaceBar(
        collapseMode: CollapseMode.parallax,
        background: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: gradient,
            ),
          ),
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 56, 20, 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  _statusPill(ride.statusLabel, accent),
                  const SizedBox(height: 14),
                  Text(
                    money(ride.fare.total),
                    style: const TextStyle(
                      color: AppColors.white,
                      fontSize: 38,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -1.2,
                      height: 1,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    ride.fare.isEstimate
                        ? 'Estimated fare'
                        : (ride.payment.isPaid
                            ? 'Total paid · ${ride.payment.methodLabel}'
                            : 'Total fare · ${ride.payment.methodLabel}'),
                    style: const TextStyle(
                      color: AppColors.white70,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (when != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      DateFormat('d MMM yyyy · h:mm a').format(when),
                      style: TextStyle(
                        color: AppColors.white.withValues(alpha: 0.5),
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                  if (reference.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    _rideIdChip(reference),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The ride reference, copied with a tap — what support asks for first.
  Widget _rideIdChip(String reference) {
    return Semantics(
      button: true,
      label: 'Ride ID $reference. Copy',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: () => _copy(reference, 'Ride ID'),
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 5, 8, 5),
          decoration: BoxDecoration(
            color: AppColors.white.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.white.withValues(alpha: 0.14)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'ID  $reference',
                style: const TextStyle(
                  color: AppColors.white70,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.copy_rounded,
                size: 13,
                color: AppColors.white.withValues(alpha: 0.6),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─── SOS ───────────────────────────────────────────────────────────────────

  /// The same emergency sheet live tracking opens. On a ride that is still
  /// running it can raise an alert; on a finished one the backend refuses
  /// alerts, so the sheet offers the emergency numbers instead.
  void _openSos(RideDetails ride) {
    showSosSheet(
      context,
      SosTripInfo(
        // The Mongo id: what the SOS endpoint is keyed on.
        rideId: ride.id.isNotEmpty ? ride.id : widget.rideId,
        pickup: ride.pickupAddress,
        drop: ride.dropAddress,
        driverName: ride.driver.name,
        driverPlate: ride.vehicle.number,
        rideActive: ride.isActive,
      ),
    );
  }

  /// The alert raised on this ride, if one is live.
  bool _sosActiveFor(RideDetails ride, SosAlert? alert) =>
      alert != null &&
      (alert.rideId == ride.id || alert.rideId == widget.rideId);

  /// Red, and always in the pinned bar. Says so while an alert is live.
  Widget _sosButton(RideDetails ride) {
    return ValueListenableBuilder<SosAlert?>(
      valueListenable: SosService.active,
      builder: (context, alert, _) {
        final active = _sosActiveFor(ride, alert);
        return Center(
          child: Semantics(
            button: true,
            label: active
                ? 'SOS active. Open emergency options'
                : 'SOS. Open emergency options',
            excludeSemantics: true,
            child: Material(
              color: AppColors.error,
              shape: StadiumBorder(
                side: BorderSide(
                  color: AppColors.white.withValues(alpha: active ? 0.9 : 0.25),
                  width: active ? 1.5 : 1,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _openSos(ride),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Not Icons.sos — that glyph is the letters "SOS",
                      // which the label already says.
                      const Icon(Icons.shield_rounded,
                          color: AppColors.white, size: 15),
                      const SizedBox(width: 5),
                      Text(
                        active ? 'SOS ACTIVE' : 'SOS',
                        style: const TextStyle(
                          color: AppColors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _glassIcon(IconData icon) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: AppColors.white.withValues(alpha: 0.12),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, color: AppColors.white, size: 16),
    );
  }

  Widget _statusPill(String label, Color accent) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accent.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(shape: BoxShape.circle, color: accent),
          ),
          const SizedBox(width: 6),
          Text(
            label.toUpperCase(),
            style: TextStyle(
              color: accent,
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }

  // ─── Trip tags ─────────────────────────────────────────────────────────────

  Widget _tagRow(BuildContext context, RideDetails ride) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ...ride.tripTags.map((t) => _tag(context, t)),
        if (ride.isInsured)
          _tag(
            context,
            'Insured',
            icon: Icons.verified_user_rounded,
            color: _green,
          ),
      ],
    );
  }

  Widget _tag(BuildContext context, String label,
      {IconData? icon, Color? color}) {
    final accent = color ?? context.textSecondary;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: color == null ? context.screenSurface : context.soft(color),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: color == null
              ? context.screenBorder
              : color.withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: accent),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }

  // ─── Route ─────────────────────────────────────────────────────────────────

  Widget _routeCard(BuildContext context, RideDetails ride) {
    final facts = <Widget>[
      // One time, not two: how long the trip actually took. The booking-time
      // estimate stands in only for a trip that never ran — cancelled, or
      // not started yet.
      if (ride.elapsed != null)
        _factChip(context, Icons.timer_outlined, _formatDuration(ride.elapsed!),
            'trip time', _purple)
      else if (ride.estimatedMinutes > 0)
        _factChip(context, Icons.schedule_rounded,
            _formatMinutes(ride.estimatedMinutes), 'estimated', _blue),
      if (ride.distanceKm > 0)
        _factChip(context, Icons.route_rounded, _formatKm(ride.distanceKm),
            'distance', _indigo),
    ];

    return _surface(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _routeLeg(
            context,
            address: ride.pickupAddress.isEmpty ? '—' : ride.pickupAddress,
            label: 'Pickup',
            color: _green,
            isFirst: true,
            isLast: ride.stops.isEmpty && ride.dropAddress.isEmpty,
          ),
          ...ride.stops.map(
            (stop) => _routeLeg(
              context,
              address: stop,
              label: 'Stop',
              color: _amber,
            ),
          ),
          if (ride.dropAddress.isNotEmpty)
            _routeLeg(
              context,
              address: ride.dropAddress,
              label: 'Drop',
              color: _red,
              isLast: true,
            ),
          if (ride.scheduledPickupTime != null) ...[
            const SizedBox(height: 6),
            _noteRow(
              context,
              Icons.event_rounded,
              'Scheduled for '
              '${DateFormat('d MMM, h:mm a').format(ride.scheduledPickupTime!)}',
            ),
          ],
          if (ride.returnDate != null) ...[
            const SizedBox(height: 6),
            _noteRow(
              context,
              Icons.keyboard_return_rounded,
              'Return on ${DateFormat('d MMM, h:mm a').format(ride.returnDate!)}',
            ),
          ],
          if (facts.isNotEmpty) ...[
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: facts),
          ],
        ],
      ),
    );
  }

  /// One stop on the route, with the connector drawn to the next one.
  ///
  /// The rail is laid out per row rather than as one [IntrinsicHeight] column
  /// beside the addresses, which is what lets a trip carry any number of stops
  /// without the two sides drifting out of alignment.
  Widget _routeLeg(
    BuildContext context, {
    required String address,
    required String label,
    required Color color,
    bool isFirst = false,
    bool isLast = false,
  }) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 22,
            child: Column(
              children: [
                const SizedBox(height: 4),
                isLast
                    ? Icon(Icons.location_on_rounded, color: color, size: 17)
                    : Container(
                        width: 11,
                        height: 11,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: color, width: 2.5),
                        ),
                      ),
                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      color: context.screenBorder,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label.toUpperCase(),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.7,
                      color: context.textMuted,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    address,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                      color: context.textPrimary,
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─── Driver & vehicle ──────────────────────────────────────────────────────

  Widget _driverCard(BuildContext context, RideDetails ride) {
    final driver = ride.driver;
    final vehicle = ride.vehicle;

    return _surface(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardTitle(context, 'Driver & vehicle'),
          const SizedBox(height: 14),
          if (!driver.isEmpty)
            Row(
              children: [
                _avatar(Icons.person_rounded, _blue, context),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        driver.name.isEmpty ? 'Driver' : driver.name,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: context.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        [
                          if (driver.hasPhone) driver.phone,
                          if (driver.totalRides > 0)
                            '${driver.totalRides.toInt()} rides',
                        ].join(' · '),
                        style:
                            TextStyle(fontSize: 12, color: context.textMuted),
                      ),
                    ],
                  ),
                ),
                if (driver.rating > 0) ...[
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                      color: context.soft(AppColors.amberBright),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.star_rounded,
                            color: AppColors.amberBright, size: 14),
                        const SizedBox(width: 3),
                        Text(
                          driver.rating.toStringAsFixed(1),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: AppColors.amberBright,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                // Calling only makes sense while the ride is still running —
                // a finished trip routes through support instead.
                if (ride.isActive && driver.hasPhone) ...[
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: () => _callDriver(driver.phone),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: context.soft(_green),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.call_rounded,
                          color: _green, size: 17),
                    ),
                  ),
                ],
              ],
            ),
          if (!driver.isEmpty && !vehicle.isEmpty) ...[
            const SizedBox(height: 14),
            Divider(height: 1, color: context.screenBorder),
            const SizedBox(height: 14),
          ],
          if (!vehicle.isEmpty)
            Row(
              children: [
                // The booked vehicle's own illustration — mini for a mini,
                // bike for a bike — with the glyph for one we have no art for.
                Container(
                  width: 42,
                  height: 42,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: context.soft(_purple, lightAlpha: .08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: VehicleArt(
                    vehicleName: vehicle.categoryName.isNotEmpty
                        ? vehicle.categoryName
                        : vehicle.displayName,
                    fallbackIcon: Icons.directions_car_rounded,
                    iconColor: _purple,
                    size: 36,
                    iconSize: 19,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        vehicle.displayName,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: context.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (vehicle.subtitle.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          vehicle.subtitle,
                          style: TextStyle(
                              fontSize: 11.5, color: context.textMuted),
                        ),
                      ],
                    ],
                  ),
                ),
                if (vehicle.number.isNotEmpty)
                  GestureDetector(
                    onTap: () => _copy(vehicle.number, 'Vehicle number'),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: context.screenSurfaceAlt,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: context.screenBorder),
                      ),
                      child: Text(
                        vehicle.number,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                          color: context.textPrimary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  // ─── Fare breakup ──────────────────────────────────────────────────────────

  /// The itemised fare, then how it was settled.
  ///
  /// Zero-valued components are absent by construction (see
  /// [RideFareBreakup]) — the only ₹0 line that can appear here is the booking
  /// and convenience fee, which is deliberate.
  Widget _fareCard(BuildContext context, RideDetails ride) {
    final fare = ride.fare;
    final payment = ride.payment;
    final adjustment = fare.adjustmentLine;

    return _surface(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: _cardTitle(context, 'Fare breakup')),
              if (fare.isEstimate)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: context.soft(_amber),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'ESTIMATE',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                      color: _amber,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          ...fare.lines.map((line) => _fareRow(context, line)),
          if (adjustment != null) _fareRow(context, adjustment),
          const SizedBox(height: 10),
          Divider(height: 1, color: context.screenBorder),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  fare.isEstimate ? 'Estimated total' : 'Total',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: context.textPrimary,
                  ),
                ),
              ),
              Text(
                money(fare.total),
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.5,
                  color: context.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Divider(height: 1, color: context.screenBorder),
          const SizedBox(height: 14),
          _paymentRow(context, payment),
          if (payment.walletDeducted > 0) ...[
            const SizedBox(height: 10),
            _fareRow(
              context,
              RideFareLine(
                label: 'Paid from wallet',
                amount: -payment.walletDeducted,
                isDiscount: true,
              ),
            ),
          ],
          if (payment.hasAmountDue) ...[
            const SizedBox(height: 10),
            _fareRow(
              context,
              RideFareLine(label: 'Amount due', amount: payment.remaining),
              valueColor: AppColors.routeOrange,
            ),
          ],
        ],
      ),
    );
  }

  Widget _fareRow(
    BuildContext context,
    RideFareLine line, {
    Color? valueColor,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  line.label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: context.textSecondary,
                  ),
                ),
                if (line.note != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    line.note!,
                    style: TextStyle(fontSize: 11, color: context.textMuted),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            line.formattedAmount,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
              color: valueColor ??
                  (line.isDiscount ? _green : context.textPrimary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _paymentRow(BuildContext context, RidePayment payment) {
    final accent = payment.isPaid ? _green : AppColors.routeOrange;

    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: context.soft(accent),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(_paymentIcon(payment.method), color: accent, size: 18),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                payment.methodLabel,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: context.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                payment.statusLabel,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: accent,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  IconData _paymentIcon(String method) {
    switch (method.toUpperCase()) {
      case 'CASH':
        return Icons.payments_rounded;
      case 'WALLET':
        return Icons.account_balance_wallet_rounded;
      case 'UPI':
        return Icons.account_balance_rounded;
      default:
        return Icons.credit_card_rounded;
    }
  }

  // ─── Parcel ────────────────────────────────────────────────────────────────

  Widget _parcelCard(BuildContext context, RideDetails ride) {
    final parcel = ride.parcel;

    return _surface(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardTitle(context, 'Parcel'),
          const SizedBox(height: 14),
          Row(
            children: [
              _avatar(Icons.inventory_2_rounded, AppColors.routeOrange, context,
                  size: 38),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      [
                        parcel.typeLabel,
                        if (parcel.weightLabel.isNotEmpty) parcel.weightLabel,
                      ].join(' · '),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: context.textPrimary,
                      ),
                    ),
                    if (parcel.receiverName.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        'To ${parcel.receiverName}'
                        '${parcel.receiverPhone.isNotEmpty ? ' · ${parcel.receiverPhone}' : ''}',
                        style:
                            TextStyle(fontSize: 12, color: context.textMuted),
                      ),
                    ],
                  ],
                ),
              ),
              if (parcel.isFragile)
                _tag(context, 'Fragile',
                    icon: Icons.warning_amber_rounded, color: AppColors.amber),
            ],
          ),
          if (parcel.pickupInstructions.isNotEmpty) ...[
            const SizedBox(height: 12),
            _noteRow(
                context, Icons.arrow_upward_rounded, parcel.pickupInstructions),
          ],
          if (parcel.deliveryInstructions.isNotEmpty) ...[
            const SizedBox(height: 8),
            _noteRow(context, Icons.arrow_downward_rounded,
                parcel.deliveryInstructions),
          ],
        ],
      ),
    );
  }

  // ─── Timeline ──────────────────────────────────────────────────────────────

  Widget _timelineCard(BuildContext context, RideDetails ride) {
    final steps = <Widget>[
      if (ride.bookedAt != null)
        _timelineStep(context,
            icon: Icons.bookmark_added_rounded,
            color: _indigo,
            label: 'Booked',
            at: ride.bookedAt!),
      if (ride.startedAt != null)
        _timelineStep(context,
            icon: Icons.play_arrow_rounded,
            color: _blue,
            label: 'Trip started',
            at: ride.startedAt!),
      if (ride.endedAt != null)
        _timelineStep(context,
            icon: ride.isCancelled ? Icons.close_rounded : Icons.check_rounded,
            color: ride.isCancelled ? _red : _green,
            label: ride.isCancelled ? 'Cancelled' : 'Trip completed',
            at: ride.endedAt!,
            isLast: true),
    ];

    if (steps.isEmpty) return const SizedBox.shrink();

    return _surface(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardTitle(context, 'Timeline'),
          const SizedBox(height: 14),
          ...steps,
        ],
      ),
    );
  }

  Widget _timelineStep(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String label,
    required DateTime at,
    bool isLast = false,
  }) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: context.soft(color),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: color, size: 15),
              ),
              if (!isLast)
                Expanded(
                  child: Container(
                    width: 2,
                    margin: const EdgeInsets.symmetric(vertical: 3),
                    color: context.screenBorder,
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: 5, bottom: isLast ? 0 : 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: context.textPrimary,
                      ),
                    ),
                  ),
                  Text(
                    DateFormat('h:mm a').format(at),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: context.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─── Cancellation / rating / support ───────────────────────────────────────

  Widget _cancellationCard(BuildContext context, RideDetails ride) {
    final by = ride.cancelledBy.isEmpty ? '' : titleCase(ride.cancelledBy);

    return _surface(
      context,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _avatar(Icons.cancel_rounded, _red, context, size: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  by.isEmpty ? 'Ride cancelled' : 'Cancelled by $by',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: context.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  CancelReason.describe(ride.cancellationReason),
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: context.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The rating to show: the one just given here, else the one on record.
  int? _ratingOf(RideDetails ride) => _givenRating ?? ride.userRating?.round();

  /// Rated here just now, or reviewed on record — by any of the review flags
  /// or records the ride carries, even one without a score.
  bool _isReviewed(RideDetails ride) =>
      _givenRating != null || ride.hasReviewed;

  /// The same rating flow the ride-completed screen uses — the sheet, the
  /// stars, the thank-you — for a trip the rider skipped rating at the time.
  Widget _rateCard(RideDetails ride) {
    return RateRideCard(
      // The Mongo id: what the ratings endpoint is keyed on, not the
      // human-readable reference.
      rideId: ride.id.isNotEmpty ? ride.id : widget.rideId,
      driverName: ride.driver.name,
      // displayName falls back to the word "Vehicle", which says nothing.
      vehicle:
          ride.vehicle.displayName == 'Vehicle' ? '' : ride.vehicle.displayName,
      rating: _ratingOf(ride),
      reviewed: _isReviewed(ride),
      review: _givenRating == null ? ride.userReview : '',
      onRated: (stars) {
        setState(() => _givenRating = stars);
        // Pick up the review as the backend stored it.
        _load(silent: true);
      },
    );
  }

  /// Help and safety, together at the end of the ride: the emergency sheet
  /// and a support ticket, each one tap away.
  Widget _helpCard(BuildContext context, RideDetails ride) {
    return Container(
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: context.screenBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 4),
            child: _cardTitle(context, 'Help & safety'),
          ),
          _helpRow(
            context,
            icon: Icons.sos_rounded,
            color: _red,
            title: 'Emergency SOS',
            subtitle: ride.isActive
                ? 'Alert our safety team and your emergency contact'
                : 'Call emergency services or our safety line',
            onTap: () => _openSos(ride),
          ),
          Divider(height: 1, indent: 68, color: context.screenBorder),
          _helpRow(
            context,
            icon: Icons.support_agent_rounded,
            color: _blue,
            title: 'Need help with this ride?',
            subtitle: 'Raise a ticket about the fare, the driver or anything '
                'else',
            onTap: _openSupport,
          ),
        ],
      ),
    );
  }

  Widget _helpRow(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Material(
      color: AppColors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 14),
          child: Row(
            children: [
              _avatar(icon, color, context, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: context.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.35,
                        color: context.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right_rounded, color: context.textMuted),
            ],
          ),
        ),
      ),
    );
  }

  // ─── Error state ───────────────────────────────────────────────────────────

  Widget _errorView(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: context.soft(_red),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.wifi_off_rounded, size: 38, color: _red),
            ),
            const SizedBox(height: 20),
            Text(
              'Something went wrong',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: context.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _errorMessage,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: context.textMuted, fontSize: 13, height: 1.45),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => _load(),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.brandPrimary,
                  foregroundColor: AppColors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  elevation: 0,
                ),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text(
                  'Try again',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ─── Shared pieces ─────────────────────────────────────────────────────────

  Widget _surface(BuildContext context, {required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: context.screenBorder),
        // Lighter than the app-wide card shadow: this page stacks six or
        // seven cards, and the heavier one drew a grey band under each.
        boxShadow: [
          BoxShadow(
            color: AppColors.black.withValues(
              alpha: context.isDarkMode ? 0.18 : 0.035,
            ),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _cardTitle(BuildContext context, String text) {
    return Text(
      text.toUpperCase(),
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w800,
        letterSpacing: 0.8,
        color: context.textMuted,
      ),
    );
  }

  Widget _avatar(IconData icon, Color color, BuildContext context,
      {double size = 42}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: context.soft(color),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, color: color, size: size * 0.48),
    );
  }

  /// A fact about the trip — "21 min trip time" — as a compact tinted chip,
  /// so one fact or three sit naturally under the route.
  Widget _factChip(BuildContext context, IconData icon, String value,
      String label, Color color) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 7, 12, 7),
      decoration: BoxDecoration(
        color: context.soft(color, lightAlpha: .07, darkAlpha: .16),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 16),
          const SizedBox(width: 6),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: value,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: context.textPrimary,
                  ),
                ),
                TextSpan(
                  text: '  $label',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: context.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _noteRow(BuildContext context, IconData icon, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 14, color: context.textMuted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: context.textSecondary,
            ),
          ),
        ),
      ],
    );
  }

  // ─── Formatting ────────────────────────────────────────────────────────────

  String _formatKm(num km) {
    final v = km.toDouble();
    return v == v.roundToDouble()
        ? '${v.toStringAsFixed(0)} km'
        : '${v.toStringAsFixed(1)} km';
  }

  String _formatMinutes(num minutes) =>
      _formatDuration(Duration(minutes: minutes.round()));

  String _formatDuration(Duration d) {
    if (d.inMinutes < 1) return '${d.inSeconds}s';
    if (d.inMinutes < 60) return '${d.inMinutes} min';
    final hours = d.inHours;
    final mins = d.inMinutes % 60;
    return mins == 0 ? '${hours}h' : '${hours}h ${mins}m';
  }
}
