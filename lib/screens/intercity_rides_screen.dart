import '../core/api_exception.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/active_ride_guard.dart';
import '../core/app_colors.dart';
import '../core/vehicle_art.dart';
import '../models/intercity_models.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../widgets/shimmer.dart';
import 'intercity_booking_confirmed_screen.dart';

// ══════════════════════════════════════════════════════════════════════════════
//  DESIGN TOKENS — mirrors _T in parcel_details_screen.dart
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

  static Color get orangeSoft =>
      _dark ? AppColors.routeOrangeSurfaceDark : AppColors.routeOrangeSoft;

  static const Color green = AppColors.green;
  static const Color drop = AppColors.routeOrange;
  static const Color red = AppColors.error;
  static const Color amber = AppColors.amber;

  static const double r12 = 12;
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
//  INTERCITY RIDES SCREEN — fares for the planned trip, then book it
// ══════════════════════════════════════════════════════════════════════════════

class IntercityRidesScreen extends StatefulWidget {
  final IntercityTrip trip;

  const IntercityRidesScreen({super.key, required this.trip});

  @override
  State<IntercityRidesScreen> createState() => _IntercityRidesScreenState();
}

class _IntercityRidesScreenState extends State<IntercityRidesScreen> {
  // ── Fare ──────────────────────────────────────────────────────────────────
  List<IntercityVehicle> _vehicles = [];
  int _selected = 0;
  double _distance = 0;
  double _duration = 0;
  bool _loading = true;
  String? _error;

  /// Serviced city of the pickup. Seeded from the planner's reverse-geocode
  /// lookup, and filled in from the fare estimate when that came back empty.
  String _cityId = '';

  // ── Booking ───────────────────────────────────────────────────────────────
  // Intercity trips are reserved rather than hailed, so online is the default
  // — cash is still offered for riders who prefer to pay the driver.
  String _paymentMethod = 'ONLINE';
  bool _booking = false;

  IntercityTrip get _trip => widget.trip;

  @override
  void initState() {
    super.initState();
    _cityId = _trip.pickup.cityId;
    _fetchEstimate();
  }

  // ── Fare estimate ─────────────────────────────────────────────────────────

  Future<void> _fetchEstimate() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final token = await StorageService.getToken();
    if (token == null || token.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Session expired. Please log in again.';
      });
      return;
    }

    try {
      final res = await ApiService.estimateFare(
        token: token,
        category: 'INTERCITY',
        pickupLat: _trip.pickup.lat,
        pickupLng: _trip.pickup.lng,
        dropLat: _trip.drop.lat,
        dropLng: _trip.drop.lng,
      );
      if (!mounted) return;

      if (res['success'] != true) {
        final raw = res['message']?.toString() ?? '';
        setState(() {
          _loading = false;
          _error = raw.isNotEmpty
              ? raw[0].toUpperCase() + raw.substring(1)
              : 'Could not fetch fares for this route.';
        });
        return;
      }

      final data = res['data'];
      final vehicles = (data is List ? data : const [])
          .whereType<Map<String, dynamic>>()
          .map(IntercityVehicle.fromJson)
          .where((v) => v.vehicleId.isNotEmpty)
          .toList()
        ..sort((a, b) {
          final byCapacity = a.capacity.compareTo(b.capacity);
          if (byCapacity != 0) return byCapacity;
          return a.estimatedFare.compareTo(b.estimatedFare);
        });

      setState(() {
        _vehicles = vehicles;
        _selected = 0;
        if (_cityId.isEmpty) _cityId = _extractCityId(res['city']);
        _distance = (res['distance'] as num?)?.toDouble() ?? 0;
        _duration = (res['duration'] as num?)?.toDouble() ?? 0;
        _loading = false;
        if (vehicles.isEmpty) {
          _error = 'No intercity vehicles available on this route yet.';
        }
      });
    } catch (e) {
      debugPrint('Intercity fare load failed: $e');
      if (!mounted) return;
      // ApiException.toString() is already user-facing ("No internet
      // connection.", "Connection timed out."). Anything else this bare catch
      // picks up is a runtime error whose text is not fit to show a rider.
      setState(() {
        _loading = false;
        _error = e is ApiException
            ? e.message
            : 'Could not load fares. Please try again.';
      });
    }
  }

  /// Backend rejected this as an INTERCITY-category fare because the trip
  /// stays within the city boundary — the rider needs the normal ride flow
  /// instead, not a retry (a retry on the same route fails the same way
  /// every time).
  bool get _needsNormalRide {
    final e = _error?.toLowerCase() ?? '';
    return e.contains('normal city') || e.contains('normal ride');
  }

  void _switchToNormalRide() {
    HapticFeedback.mediumImpact();
    // Keeps everything up to and including '/home'. Not `route.isFirst`: only a
    // rider already signed in at launch has '/home' as the first route — after
    // a fresh login the stack is ['/login', '/home'], so isFirst is the login
    // screen, and backing out of the fare estimate landed them there.
    Navigator.pushNamedAndRemoveUntil(
      context,
      '/fare-estimate',
      ModalRoute.withName('/home'),
      arguments: {
        'pickup': _trip.pickup.address,
        'drop': _trip.drop.address,
        'pickupLat': _trip.pickup.lat,
        'pickupLng': _trip.pickup.lng,
        'dropLat': _trip.drop.lat,
        'dropLng': _trip.drop.lng,
      },
    );
  }

  /// `city` comes back either as an object or as a bare id string.
  String _extractCityId(dynamic city) {
    if (city is String) return city;
    if (city is Map) {
      return (city['_id'] ?? city['cityId'] ?? city['id'] ?? '').toString();
    }
    return '';
  }

  // ── Booking ───────────────────────────────────────────────────────────────

  IntercityVehicle? get _vehicle =>
      _vehicles.isEmpty ? null : _vehicles[_selected];

  int get _total => _vehicle?.fareFor(_trip.tripType) ?? 0;

  /// Total distance across every leg of the trip, from the backend's own
  /// estimate. Zero when it did not report one.
  double get _totalKm =>
      _trip.isRoundTrip ? _distance * kRoundTripLegs : _distance;

  /// The planner gates on the Directions distance; this re-checks against the
  /// backend's, which is what the fare was actually priced on.
  String? get _distanceIssue {
    if (_distance <= 0) return null;
    final limit = intercityMaxKmFor(_trip.tripType);
    if (_totalKm <= limit) return null;
    return _trip.isRoundTrip
        ? 'This round trip covers ${_totalKm.round()} km. We run intercity '
            'round trips up to ${limit.round()} km — about '
            '${kIntercityMaxOneWayKm.round()} km each way.'
        : 'This trip covers ${_totalKm.round()} km. We run intercity trips up '
            'to ${limit.round()} km one way.';
  }

  bool get _canBook =>
      !_booking && !_loading && _vehicle != null && _distanceIssue == null;

  Future<void> _book() async {
    if (!_canBook) return;
    HapticFeedback.mediumImpact();

    final vehicle = _vehicle!;
    setState(() => _booking = true);

    final token = await StorageService.getToken();
    if (token == null || token.isEmpty) {
      if (!mounted) return;
      setState(() => _booking = false);
      _snack('Session expired. Please log in again.', isError: true);
      return;
    }

    if (!mounted) return;

    // Never a second trip on top of one already under way.
    if (!await ActiveRideGuard.confirmCanBook(context, token: token)) {
      if (mounted) setState(() => _booking = false);
      return;
    }
    if (!mounted) return;

    try {
      // A "leave now" one way dispatches immediately through the shared ride
      // endpoint; everything scheduled — and every round trip — is reserved
      // through the intercity endpoint, which is the only one that carries a
      // pickup time and a return leg.
      final res = _trip.isInstant
          ? await ApiService.createRide(
              token: token,
              category: 'INTERCITY',
              tripType: _trip.tripType.value,
              cityId: _cityId.isEmpty ? null : _cityId,
              vehicleId: vehicle.vehicleId,
              paymentMethod: _paymentMethod,
              pickupLat: _trip.pickup.lat,
              pickupLng: _trip.pickup.lng,
              dropLat: _trip.drop.lat,
              dropLng: _trip.drop.lng,
              pickupPoints: [
                {
                  'lat': _trip.pickup.lat,
                  'lng': _trip.pickup.lng,
                  'address': _trip.pickup.address,
                }
              ],
              dropPoints: [
                {
                  'lat': _trip.drop.lat,
                  'lng': _trip.drop.lng,
                  'address': _trip.drop.address,
                }
              ],
            )
          : await ApiService.bookIntercityRide(
              token: token,
              pickupCity: _trip.pickup.cityName,
              dropCity: _trip.drop.cityName,
              pickupAddress: _trip.pickup.address,
              dropAddress: _trip.drop.address,
              pickupLat: _trip.pickup.lat,
              pickupLng: _trip.pickup.lng,
              dropLat: _trip.drop.lat,
              dropLng: _trip.drop.lng,
              tripType: _trip.tripType.value,
              scheduledPickupTime: _trip.schedule.resolve(),
              returnDate: _trip.returnAt,
              vehicleId: vehicle.vehicleId,
              estimatedFare: _total,
              paymentMethod: _paymentMethod,
            );
      if (!mounted) return;

      if (res['success'] != true) {
        setState(() => _booking = false);
        _snack(
          res['message']?.toString().isNotEmpty == true
              ? res['message'].toString()
              : 'Could not book this trip. Please try again.',
          isError: true,
        );
        return;
      }

      final d = res['data'] as Map<String, dynamic>?;
      final rideId =
          (d?['rideId'] ?? d?['bookingId'] ?? d?['_id'] ?? '').toString();
      final bookedFare = (d?['estimatedFare'] as num?)?.toInt() ?? _total;

      if (_trip.isInstant) {
        // Straight into driver matching, exactly like a city ride — and, like a
        // city ride, this screen comes off the stack with it. Its Book button is
        // still live and its fares are now stale, and once the 5-minute search
        // auto-cancels, driver matching's PopScope lets a back gesture through
        // as a plain pop, which landed the rider right back on that button.
        //
        // Same mechanism as the scheduled branch below and as the matching →
        // tracking hop: keep everything up to and including '/home'. Not
        // `route.isFirst` — after a fresh login the first route is '/login'.
        //
        // _booking is deliberately left set: the screen is being removed, and
        // clearing it would re-enable Book for the frames that takes.
        Navigator.pushNamedAndRemoveUntil(
            context, '/driver-matching', ModalRoute.withName('/home'),
            arguments: {
          'rideId': rideId,
          'otp': d?['otp']?.toString() ?? '',
          'amount': bookedFare,
          'vehicleName': vehicle.displayName,
          'pickup': _trip.pickup.address,
          'drop': _trip.drop.address,
          'pickupLat': _trip.pickup.lat,
          'pickupLng': _trip.pickup.lng,
          'dropLat': _trip.drop.lat,
          'dropLng': _trip.drop.lng,
        });
        return;
      }

      // A reservation has no driver yet — confirm it and drop the planner from
      // the stack so Back goes home rather than into a half-finished booking.
      //
      // Keeps everything up to and including '/home'. Not `route.isFirst`:
      // only a rider who was already signed in at launch has '/home' as the
      // first route. After a fresh login the stack is ['/login', '/home'], so
      // isFirst is the login screen — backing out of a confirmed booking would
      // have landed them there.
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(
          builder: (_) => IntercityBookingConfirmedScreen(
            trip: _trip,
            vehicleName: vehicle.displayName,
            fare: bookedFare,
            paymentMethod: _paymentMethod,
            bookingId: rideId,
          ),
        ),
        ModalRoute.withName('/home'),
      );
    } catch (e) {
      debugPrint('Intercity booking failed: $e');
      if (!mounted) return;
      setState(() => _booking = false);
      _snack(
        e is ApiException
            ? e.message
            : 'Could not book this trip. Please try again.',
        isError: true,
      );
    }
  }

  void _snack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: isError ? _T.red : null,
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        ),
      );
  }

  // ── Formatting ────────────────────────────────────────────────────────────

  String get _distanceLabel {
    if (_distance <= 0) return '—';
    return _distance < 1
        ? '${(_distance * 1000).round()} m'
        : '${_distance.toStringAsFixed(1)} km';
  }

  String get _durationLabel {
    if (_duration <= 0) return '—';
    if (_duration < 60) return '${_duration.round()} min';
    final h = (_duration / 60).floor();
    final m = (_duration % 60).round();
    return m > 0 ? '${h}h ${m}m' : '${h}h';
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    _T.configure(context);

    return Scaffold(
      backgroundColor: _T.bg,
      appBar: AppBar(
        backgroundColor: _T.surface,
        surfaceTintColor: AppColors.transparent,
        elevation: 0,
        title: Text(
          'Choose your ride',
          style: TextStyle(
            color: _T.textPri,
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
        iconTheme: IconThemeData(color: _T.textPri),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
        children: [
          _buildRouteCard(),
          if (_distanceIssue != null) ...[
            const SizedBox(height: 12),
            _buildDistanceBanner(_distanceIssue!),
          ],
          const SizedBox(height: 16),
          _sectionTitle('WHEN'),
          _buildScheduleCard(),
          const SizedBox(height: 16),
          _sectionTitle('CHOOSE A VEHICLE'),
          _buildVehicles(),
          if (_trip.isRoundTrip && _vehicles.isNotEmpty) ...[
            const SizedBox(height: 8),
            _buildRoundTripNote(),
          ],
          const SizedBox(height: 16),
          _sectionTitle('PAYMENT'),
          _buildPayment(),
        ],
      ),
      bottomNavigationBar: _buildBookBar(),
    );
  }

  Widget _sectionTitle(String text) => Padding(
        padding: const EdgeInsets.only(left: 2, bottom: 8),
        child: Text(
          text,
          style: TextStyle(
            color: _T.textHint,
            fontSize: 9.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.4,
          ),
        ),
      );

  Widget _card({required Widget child, EdgeInsets? padding}) => Container(
        width: double.infinity,
        padding: padding ?? const EdgeInsets.all(14),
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
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${_trip.pickup.shortLabel}  →  ${_trip.drop.shortLabel}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _T.textPri,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _Chip(
                label: _trip.tripType.label,
                color: AppColors.brandPrimary,
              ),
            ],
          ),
          const SizedBox(height: 12),
          _routeRow(
            color: _T.green,
            label: 'PICKUP',
            address: _trip.pickup.address,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Divider(height: 1, color: _T.border),
          ),
          _routeRow(
            color: _T.drop,
            label: 'DROP',
            address: _trip.drop.address,
          ),
          if (_distance > 0 || _duration > 0) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(Icons.route_rounded, size: 15, color: _T.textHint),
                const SizedBox(width: 6),
                Text(
                  '$_distanceLabel · $_durationLabel one way',
                  style: TextStyle(color: _T.textSec, fontSize: 12.5),
                ),
              ],
            ),
          ],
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

  Widget _buildScheduleCard() {
    return _card(
      child: Column(
        children: [
          _scheduleRow(
            icon: _trip.schedule.isNow
                ? Icons.bolt_rounded
                : Icons.event_available_rounded,
            label: 'Departure',
            value: _trip.schedule.isNow
                ? 'Leave now'
                : intercityDateTimeLabel(_trip.schedule.dateTime!),
          ),
          if (_trip.returnAt != null) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Divider(height: 1, color: _T.border),
            ),
            _scheduleRow(
              icon: Icons.keyboard_return_rounded,
              label: 'Return',
              value: intercityDateTimeLabel(_trip.returnAt!),
            ),
          ],
        ],
      ),
    );
  }

  Widget _scheduleRow({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Row(
      children: [
        Icon(icon, size: 18, color: _T.textSec),
        const SizedBox(width: 12),
        Text(
          label,
          style: TextStyle(
            color: _T.textSec,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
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
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDistanceBanner(String message) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _T.red.withAlpha(22),
        borderRadius: BorderRadius.circular(_T.r12),
        border: Border.all(color: _T.red.withAlpha(70)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 17, color: _T.red),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: _T.textPri,
                fontSize: 12,
                height: 1.35,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRoundTripNote() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _T.orangeSoft,
        borderRadius: BorderRadius.circular(_T.r12),
        border: Border.all(color: _T.drop.withAlpha(60)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 17, color: _T.drop),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Round-trip fares cover both legs — your driver waits at '
              '${_trip.drop.shortLabel} and brings you back.',
              style: TextStyle(
                color: _T.textPri,
                fontSize: 12,
                height: 1.35,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVehicles() {
    if (_loading) {
      return _card(
        padding: const EdgeInsets.symmetric(vertical: 4),
        // Intercity rows carry a seats line under the name.
        child: const VehicleListSkeleton(withSubtitle: true),
      );
    }

    if (_error != null) {
      final needsNormal = _needsNormalRide;
      return _card(
        child: Column(
          children: [
            Icon(
              needsNormal
                  ? Icons.location_city_rounded
                  : Icons.error_outline_rounded,
              color: needsNormal ? AppColors.brandPrimary : _T.red,
              size: 26,
            ),
            const SizedBox(height: 8),
            Text(
              needsNormal ? 'Trip Within City Limits' : 'Something Went Wrong',
              style: TextStyle(
                color: _T.textPri,
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: TextStyle(color: _T.textSec, fontSize: 13.5, height: 1.4),
            ),
            const SizedBox(height: 14),
            if (needsNormal)
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _switchToNormalRide,
                  icon: const Icon(Icons.directions_car_rounded, size: 18),
                  label: const Text('Switch to Normal Ride'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.brandPrimary,
                    foregroundColor: AppColors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(_T.r12),
                    ),
                  ),
                ),
              )
            else
              OutlinedButton(
                onPressed: _fetchEstimate,
                child: const Text('Retry'),
              ),
          ],
        ),
      );
    }

    return _card(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: List.generate(_vehicles.length, (i) {
          final v = _vehicles[i];
          final selected = i == _selected;
          return InkWell(
            onTap: () {
              if (i == _selected) return;
              HapticFeedback.selectionClick();
              setState(() => _selected = i);
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              color: selected
                  ? AppColors.brandPrimary.withAlpha(12)
                  : AppColors.transparent,
              child: Row(
                children: [
                  VehicleArt(
                    vehicleName: v.vehicleName,
                    fallbackIcon: v.icon,
                    iconColor: _T.textPri,
                    size: 38,
                    iconSize: 24,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                v.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: _T.textPri,
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            if (v.isSurge) ...[
                              const SizedBox(width: 6),
                              _Chip(label: 'Surge', color: _T.amber),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _trip.isRoundTrip
                              ? '${v.capacity} seats · ₹${v.estimatedFare} × '
                                  '$kRoundTripLegs legs'
                              : '${v.capacity} seats',
                          style: TextStyle(color: _T.textSec, fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '₹${v.fareFor(_trip.tripType)}',
                    style: TextStyle(
                      color: _T.textPri,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 20,
                    color: selected ? AppColors.brandPrimary : _T.textHint,
                  ),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildPayment() {
    const methods = [
      ('ONLINE', 'Online', Icons.qr_code_2_rounded),
      ('CASH', 'Cash', Icons.payments_rounded),
    ];
    return Row(
      children: methods.map((m) {
        final selected = _paymentMethod == m.$1;
        return Expanded(
          child: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _paymentMethod = m.$1);
              },
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  color: _T.surface,
                  borderRadius: BorderRadius.circular(_T.r14),
                  border: Border.all(
                    color: selected ? AppColors.brandPrimary : _T.border,
                    width: selected ? 1.6 : 1,
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(m.$3, size: 18, color: _T.textPri),
                    const SizedBox(width: 8),
                    Text(
                      m.$2,
                      style: TextStyle(
                        color: _T.textPri,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildBookBar() {
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        decoration: BoxDecoration(
          color: _T.surface,
          border: Border(top: BorderSide(color: _T.border)),
        ),
        child: Row(
          children: [
            if (_vehicle != null) ...[
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _trip.isRoundTrip ? 'Total (both legs)' : 'Estimated',
                    style: TextStyle(color: _T.textHint, fontSize: 11),
                  ),
                  Text(
                    '₹$_total',
                    style: TextStyle(
                      color: _T.textPri,
                      fontSize: 19,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 16),
            ],
            Expanded(
              child: SizedBox(
                height: 52,
                child: ElevatedButton(
                  onPressed: _canBook ? _book : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.brandAccent,
                    disabledBackgroundColor: AppColors.brandAccentMid,
                    foregroundColor: AppColors.lightTextPrimary,
                    disabledForegroundColor: AppColors.lightTextSecondary,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(_T.r14),
                    ),
                  ),
                  child: _booking
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: AppColors.lightTextPrimary,
                          ),
                        )
                      : Text(
                          _trip.isInstant ? 'Book now' : 'Reserve trip',
                          style: const TextStyle(
                            fontSize: 16,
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

// ══════════════════════════════════════════════════════════════════════════════
//  SHARED BITS
// ══════════════════════════════════════════════════════════════════════════════

class _Chip extends StatelessWidget {
  final String label;
  final Color color;

  const _Chip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withAlpha(26),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withAlpha(70)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}
