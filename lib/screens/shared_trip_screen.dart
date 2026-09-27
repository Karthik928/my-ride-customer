import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api_exception.dart';
import '../core/app_colors.dart';
import '../core/route_geometry.dart';
import '../core/screen_theme.dart';
import '../core/support_contacts.dart';
import '../models/ride_status.dart';
import '../models/shared_trip_model.dart';
import '../services/route_follower.dart';
import '../services/share_trip_service.dart';
import '../widgets/map_card.dart';
import '../widgets/trip_widgets.dart';

/// Someone else's ride, followed live from a link they shared.
///
/// Opened from `myride://track-trip?rideId=…`. Works signed out — the
/// person following may not be a MyRide rider at all — so everything here
/// comes from the public trip endpoint.
class SharedTripScreen extends StatefulWidget {
  final SharedTripLink link;

  const SharedTripScreen({super.key, required this.link});

  static String routeName(String rideId) => '/shared-trip/$rideId';

  static Route<void> route(SharedTripLink link) => MaterialPageRoute(
        settings: RouteSettings(name: routeName(link.rideId)),
        builder: (_) => SharedTripScreen(link: link),
      );

  @override
  State<SharedTripScreen> createState() => _SharedTripScreenState();
}

class _SharedTripScreenState extends State<SharedTripScreen>
    with WidgetsBindingObserver {
  static const _pollInterval = Duration(seconds: 10);

  /// Beyond this the driver's phone has stopped reporting, and the map is
  /// showing where they were, not where they are.
  static const _staleAfter = Duration(minutes: 2);

  PublicTrip? _trip;
  String? _error;
  bool _loading = true;
  bool _fetching = false;
  Timer? _poll;

  // ── Map ─────────────────────────────────────────────────────────
  GoogleMapController? _map;
  bool _mapReady = false;
  final Set<Marker> _markers = {};
  final Set<Polyline> _polylines = {};
  BitmapDescriptor? _vehicleIcon;
  List<LatLng> _fitPoints = const [];

  // ── Route ───────────────────────────────────────────────────────
  /// Keeps the car on the road. Someone following a shared link can live with
  /// a route that is a minute old, so it is asked for less often than on the
  /// rider's own screen.
  final RouteFollower _follower = RouteFollower(
    maxAge: const Duration(seconds: 60),
    offRouteMeters: 50,
  );
  String _eta = '';
  double? _metersLeft;

  /// Within a few metres "1 min away" is wrong; the headline says so instead.
  bool get _arriving => _metersLeft != null && _metersLeft! < 50;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _startPolling();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _map?.dispose();
    super.dispose();
  }

  /// Nobody is watching a backgrounded map; pick up again on return.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_trip?.isOver == true) return;
      _startPolling();
      _load();
    } else if (state != AppLifecycleState.inactive) {
      _poll?.cancel();
    }
  }

  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(_pollInterval, (_) => _load());
  }

  // ══════════════════════════════════════════════════════════════
  // DATA
  // ══════════════════════════════════════════════════════════════

  Future<void> _load() async {
    if (_fetching) return;
    _fetching = true;

    try {
      final trip = await ShareTripService.fetchPublicTrip(widget.link.rideId);
      if (!mounted) return;

      setState(() {
        _trip = trip;
        _error = null;
        _loading = false;
      });

      if (trip.isOver) _poll?.cancel();
      await _ensureVehicleIcon(trip.driver);
      await _updateMap(trip);
    } on ShareTripException catch (e) {
      _fail(e.message);
    } on NoInternetException {
      _fail("You're offline. Check your connection and try again.");
    } on ApiException {
      _fail("Couldn't load this trip. Please try again.");
    } catch (e) {
      debugPrint('Shared trip error: $e');
      _fail("Couldn't load this trip. Please try again.");
    } finally {
      _fetching = false;
    }
  }

  /// A failed poll after a good one keeps the last good screen — a network
  /// blip is not the end of the trip. Only a first load that fails is shown.
  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (_trip == null) _error = message;
    });
  }

  Future<void> _retry() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    await _load();
  }

  // ══════════════════════════════════════════════════════════════
  // MAP
  // ══════════════════════════════════════════════════════════════

  static LatLng? _latLng(TripStop stop) =>
      stop.hasPosition ? LatLng(stop.lat!, stop.lng!) : null;

  Future<void> _updateMap(PublicTrip trip) async {
    final pickup = _latLng(trip.pickup);
    final drop = _latLng(trip.drop);
    final live = trip.driver.liveLocation;
    final raw = live == null ? null : LatLng(live.lat, live.lng);

    // Where the car is heading: the pickup until the rider is aboard, then the
    // drop. Nothing once the trip is over.
    final LatLng? destination = trip.isOver
        ? null
        : (trip.isUnderway ? drop : pickup);

    RouteProgress? progress;
    if (raw != null && destination != null) {
      progress = await _follower.update(raw, destination);
      if (!mounted) return;
    } else {
      _follower.reset();
    }

    final carAt = progress?.position ?? raw;
    _metersLeft = progress?.metersLeft;
    _eta = progress?.secondsLeft == null
        ? ''
        : formatDuration(progress!.secondsLeft!);

    final polylines = <Polyline>{
      if (progress?.ahead != null)
        Polyline(
          polylineId: const PolylineId('route'),
          points: progress!.ahead!,
          color: AppColors.brandPrimary,
          width: 5,
          jointType: JointType.round,
          startCap: Cap.roundCap,
          endCap: Cap.roundCap,
        )
      else if (progress != null && !progress.arriving)
        Polyline(
          polylineId: const PolylineId('fallback'),
          points: [progress.position, destination!],
          color: AppColors.brandPrimary,
          width: 4,
          patterns: [PatternItem.dash(20), PatternItem.gap(10)],
        ),
    };

    final markers = <Marker>{
      if (pickup != null && !trip.isUnderway && !trip.isOver)
        Marker(
          markerId: const MarkerId('pickup'),
          position: pickup,
          icon:
              BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
          infoWindow: InfoWindow(title: 'Pickup', snippet: trip.pickup.address),
        ),
      if (drop != null)
        Marker(
          markerId: const MarkerId('drop'),
          position: drop,
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
          infoWindow: InfoWindow(title: 'Drop', snippet: trip.drop.address),
        ),
      if (carAt != null && !trip.isOver)
        Marker(
          markerId: const MarkerId('vehicle'),
          position: carAt,
          anchor: const Offset(0.5, 0.5),
          zIndexInt: 3,
          icon: _vehicleIcon ??
              BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
          infoWindow: InfoWindow(title: trip.driver.name),
        ),
    };

    if (!mounted) return;
    setState(() {
      _markers
        ..clear()
        ..addAll(markers);
      _polylines
        ..clear()
        ..addAll(polylines);
      // The car and where it is heading; with no car, the whole trip.
      _fitPoints = [
        if (carAt != null) carAt,
        if (destination != null) destination,
        if (carAt == null) ...[
          if (pickup != null) pickup,
          if (drop != null) drop,
        ],
      ];
    });
    _fitCamera();
  }

  void _fitCamera() {
    final points = _fitPoints;
    final map = _map;
    if (!_mapReady || map == null || points.isEmpty) return;

    var minLat = points.first.latitude, maxLat = minLat;
    var minLng = points.first.longitude, maxLng = minLng;
    for (final p in points) {
      minLat = math.min(minLat, p.latitude);
      maxLat = math.max(maxLat, p.latitude);
      minLng = math.min(minLng, p.longitude);
      maxLng = math.max(maxLng, p.longitude);
    }

    // One point, or two on top of each other (the car at the pickup), would
    // fit to the map's maximum zoom. Hold a street-level view instead.
    final southwest = LatLng(minLat, minLng);
    final northeast = LatLng(maxLat, maxLng);
    if (RouteGeometry.distanceMeters(southwest, northeast) < 150) {
      map.animateCamera(CameraUpdate.newLatLngZoom(
        LatLng((minLat + maxLat) / 2, (minLng + maxLng) / 2),
        16,
      ));
      return;
    }

    map.animateCamera(CameraUpdate.newLatLngBounds(
      LatLngBounds(southwest: southwest, northeast: northeast),
      MapCard.fitPadding,
    ));
  }

  /// A round badge with the vehicle's icon, drawn once. The rider's own
  /// tracking screen shows vehicle artwork; someone following from a link
  /// gets a badge that reads at a glance whatever the zoom.
  Future<void> _ensureVehicleIcon(TripDriver driver) async {
    if (_vehicleIcon != null) return;
    try {
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
      const size = 40.0;
      final px = size * dpr;
      final icon = _vehicleGlyph(driver.vehicleModel);

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final centre = Offset(px / 2, px / 2);
      canvas.drawCircle(centre, px / 2, Paint()..color = AppColors.white);
      canvas.drawCircle(
        centre,
        px / 2 - 3 * dpr,
        Paint()..color = AppColors.brandPrimary,
      );
      final glyph = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(icon.codePoint),
          style: TextStyle(
            fontFamily: icon.fontFamily,
            package: icon.fontPackage,
            fontSize: 20 * dpr,
            color: AppColors.white,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      glyph.paint(
        canvas,
        centre - Offset(glyph.width / 2, glyph.height / 2),
      );

      final image =
          await recorder.endRecording().toImage(px.round(), px.round());
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null || !mounted) return;
      setState(() {
        _vehicleIcon = BitmapDescriptor.bytes(
          png.buffer.asUint8List(),
          width: size,
          height: size,
        );
      });
    } catch (e) {
      debugPrint('Vehicle badge failed, using default marker: $e');
    }
  }

  static IconData _vehicleGlyph(String model) {
    final m = model.toLowerCase();
    if (m.contains('auto') || m.contains('rick')) {
      return Icons.electric_rickshaw_rounded;
    }
    if (m.contains('bike') || m.contains('moto') || m.contains('scoot')) {
      return Icons.two_wheeler_rounded;
    }
    return Icons.local_taxi_rounded;
  }

  // ══════════════════════════════════════════════════════════════
  // ACTIONS
  // ══════════════════════════════════════════════════════════════

  Future<void> _dial(String number) async {
    final uri = SupportContacts.phoneUriFor(number);
    try {
      if (await launchUrl(uri)) return;
    } catch (e) {
      debugPrint('Dial failed: $e');
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text("Couldn't open the dialer."),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // BUILD
  // ══════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    final trip = _trip;
    final reference = trip?.customRideId.isNotEmpty == true
        ? trip!.customRideId
        : widget.link.customRideId;

    return Scaffold(
      backgroundColor: context.screenBackground,
      appBar: AppBar(
        backgroundColor: AppColors.brandPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 0,
        iconTheme: const IconThemeData(color: AppColors.white),
        systemOverlayStyle: SystemUiOverlayStyle.light,
        leading: IconButton(
          tooltip: 'Back',
          onPressed: () => Navigator.maybePop(context),
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Live Trip',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
                color: AppColors.white,
              ),
            ),
            if (reference.isNotEmpty)
              Text(
                '#$reference',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.white70,
                ),
              ),
          ],
        ),
      ),
      body: trip != null
          ? _tripView(trip)
          : _loading
              ? _loadingView()
              : _errorView(),
    );
  }

  Widget _loadingView() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(
            'Loading trip…',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: context.textMuted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _errorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: context.soft(AppColors.error, lightAlpha: .08),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.link_off_rounded,
                color: AppColors.error,
                size: 32,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              _error ?? "Couldn't load this trip.",
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                height: 1.4,
                fontWeight: FontWeight.w700,
                color: context.textPrimary,
              ),
            ),
            const SizedBox(height: 22),
            SizedBox(
              width: 200,
              height: 48,
              child: FilledButton.icon(
                onPressed: _retry,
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
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tripView(PublicTrip trip) {
    final headline = _headline(trip);

    return RefreshIndicator(
      onRefresh: _load,
      color: AppColors.brandPrimary,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          MapCard(
            height: MapCard.heightFor(context),
            map: _buildMap(trip),
            topLeft: MapStatusChip(
              label: TripStatusChip.label(trip.status),
              color: TripStatusChip.color(trip.status),
            ),
            bottomRight: _mapReady
                ? MapRoundButton(
                    icon: Icons.my_location_rounded,
                    tooltip: 'Recenter map',
                    onTap: _fitCamera,
                  )
                : null,
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: context.screenSurface,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: context.screenBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  headline.$1,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.3,
                    color: context.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  headline.$2,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.35,
                    fontWeight: FontWeight.w600,
                    color: context.textMuted,
                  ),
                ),
                if (!trip.isOver) ...[
                  const SizedBox(height: 12),
                  _freshness(trip),
                ],
                _divider(),
                _driverSection(trip),
                _divider(),
                TripRoute(
                  pickup: trip.pickup.address,
                  drop: trip.drop.address,
                  pickupLabel: trip.isUnderway || trip.isOver
                      ? 'PICKED UP FROM'
                      : 'PICKUP',
                ),
                if (!trip.isOver) ...[
                  const SizedBox(height: 16),
                  _emergencyBanner(trip),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMap(PublicTrip trip) {
    final start = _latLng(trip.pickup) ??
        (trip.driver.liveLocation == null
            ? const LatLng(17.3850, 78.4867)
            : LatLng(trip.driver.liveLocation!.lat,
                trip.driver.liveLocation!.lng));
    return GoogleMap(
      initialCameraPosition: CameraPosition(target: start, zoom: 14),
      myLocationButtonEnabled: false,
      myLocationEnabled: false,
      zoomControlsEnabled: false,
      mapToolbarEnabled: false,
      compassEnabled: false,
      markers: _markers,
      polylines: _polylines,
      gestureRecognizers: MapCard.gestures,
      padding: MapCard.mapPadding,
      onMapCreated: (controller) {
        _map = controller;
        if (!mounted) return;
        setState(() => _mapReady = true);
        _fitCamera();
      },
    );
  }

  /// Title and subtitle for where the trip stands.
  (String, String) _headline(PublicTrip trip) {
    final who = trip.passengerName.split(' ').first;
    final whose = who.isEmpty ? 'This' : "$who's";
    final drop = trip.drop.address.split(',').first.trim();

    return switch (trip.status) {
      RideStatus.ongoing => (
          _arriving
              ? 'Almost there'
              : _eta.isEmpty
                  ? 'On the way'
                  : 'Reaching in $_eta',
          drop.isEmpty ? '$whose ride is in progress' : 'Heading to $drop',
        ),
      RideStatus.driverArrived => (
          'Driver has arrived',
          'Waiting at the pickup point',
        ),
      RideStatus.driverAssigned => (
          _arriving
              ? 'Driver is arriving now'
              : _eta.isEmpty
                  ? 'Driver on the way'
                  : 'Driver arriving in $_eta',
          _arriving
              ? 'The driver is at the pickup point'
              : 'Heading to the pickup point',
        ),
      RideStatus.completed => (
          'Trip completed',
          who.isEmpty ? 'This ride has ended' : '$who has reached the drop',
        ),
      RideStatus.cancelled => ('Trip cancelled', 'This ride was cancelled'),
      _ => ('$whose trip', 'Following the ride live'),
    };
  }

  /// How fresh the car's position is — and a warning once it isn't.
  Widget _freshness(PublicTrip trip) {
    final updatedAt = trip.driver.liveLocation?.updatedAt;
    final age =
        updatedAt == null ? null : DateTime.now().difference(updatedAt.toLocal());
    final stale = age != null && age > _staleAfter;
    final color = stale ? AppColors.amber : AppColors.green;

    final String text;
    if (trip.driver.liveLocation == null) {
      text = "Waiting for the driver's location";
    } else if (age == null || age.inSeconds < 30) {
      text = 'Live location · updated just now';
    } else if (age.inMinutes < 1) {
      text = 'Live location · updated ${age.inSeconds}s ago';
    } else if (stale) {
      text = "Driver's location hasn't updated for ${age.inMinutes} min";
    } else {
      text = 'Live location · updated ${age.inMinutes} min ago';
    }

    return Row(
      children: [
        Icon(
          stale ? Icons.gps_off_rounded : Icons.sensors_rounded,
          size: 15,
          color: color,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: stale ? AppColors.amber : context.textSecondary,
            ),
          ),
        ),
      ],
    );
  }

  Widget _driverSection(PublicTrip trip) {
    final driver = trip.driver;
    if (driver.name.isEmpty) {
      return Text(
        'Driver details will appear once a driver is assigned.',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: context.textMuted,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DriverSummary(
          name: driver.name,
          rating: driver.rating,
          vehicle: driver.vehicleModel,
          plate: driver.vehicleNumber,
        ),
        if (driver.phone.isNotEmpty && !trip.isOver) ...[
          const SizedBox(height: 14),
          SizedBox(
            height: 46,
            child: FilledButton.tonalIcon(
              onPressed: () => _dial(driver.phone),
              style: FilledButton.styleFrom(
                backgroundColor: context.soft(AppColors.green, lightAlpha: .10),
                foregroundColor: AppColors.green,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: const Icon(Icons.call_rounded, size: 18),
              label: const Text(
                'Call driver',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _emergencyBanner(PublicTrip trip) {
    final who = trip.passengerName.split(' ').first;
    return Material(
      color: context.soft(AppColors.error, lightAlpha: .06, darkAlpha: .14),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: AppColors.error.withValues(alpha: .22)),
      ),
      child: InkWell(
        onTap: () => _dial(SupportContacts.emergencyServices),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 11, 8, 11),
          child: Row(
            children: [
              const Icon(
                Icons.local_police_rounded,
                color: AppColors.error,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  who.isEmpty
                      ? 'Worried? Call emergency services'
                      : 'Worried about $who? Call emergency services',
                  maxLines: 2,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: context.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                '112',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                  color: AppColors.error,
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: AppColors.error,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _divider() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Divider(height: 1, thickness: 1, color: context.screenBorder),
      );
}
