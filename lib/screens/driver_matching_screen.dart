// ignore_for_file: use_build_context_synchronously
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import '../core/app_colors.dart';
import 'package:myride/core/env.dart';
import '../core/ride_background_binding.dart';
import '../models/ride_status.dart';
import '../models/ride_stop.dart';
import '../services/api_service.dart';
import '../services/ride_background_service.dart';
import '../services/storage_service.dart';
import '../widgets/cancel_ride_sheet.dart';
// Only the tip amounts used this — switched off; see BOOST.
// import '../services/vehicle_catalog.dart';

// ══════════════════════════════════════════════════════════════════════════════
//  DESIGN TOKENS
// ══════════════════════════════════════════════════════════════════════════════

abstract final class _T {
  // ── Neutrals ──────────────────────────────────────────────────────────────
  static bool _dark = false;

  static void configure(BuildContext context) {
    _dark = Theme.of(context).brightness == Brightness.dark;
  }

  static Color get white => _dark ? AppColors.darkSurface : AppColors.white;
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
  static Color get overlay => AppColors.black;

  // ── Brand / Semantic — sourced from AppColors, the single global palette ──
  static const Color blue = AppColors.brandPrimary; // accent = brand navy
  // A translucent wash of `blue`, not a solid color — safe to use as a
  // background behind navy icons/text (unlike brandPrimaryLight, which is
  // itself a dark navy shade and produces near-invisible navy-on-navy).
  static Color get blueSoft => blue.withAlpha(_dark ? 46 : 24);

  static const Color green = AppColors.green;
  static const Color greenSoft = AppColors.greenSoft;
  static const Color amber = AppColors.amber;
  static const Color amberSoft = AppColors.amberSoft;
  static const Color red = AppColors.error;
  static const Color redSoft = AppColors.errorSoft;
  static const Color purple = AppColors.purple;
  static const Color purpleSoft = AppColors.purpleSoft;

  // ── Radii ─────────────────────────────────────────────────────────────────
  static const double r8 = 8;
  static const double r12 = 12;
  static const double r14 = 14;
  static const double r16 = 16;
  static const double r20 = 20;

  // ── Shadows ───────────────────────────────────────────────────────────────
  static List<BoxShadow> get shadowXs => [
        BoxShadow(
          color: overlay.withAlpha(10),
          blurRadius: 6,
          offset: const Offset(0, 1),
        ),
      ];

  static List<BoxShadow> get shadowSm => [
        BoxShadow(
          color: overlay.withAlpha(14),
          blurRadius: 10,
          offset: const Offset(0, 2),
        ),
      ];

  static List<BoxShadow> get shadowMd => [
        BoxShadow(
          color: overlay.withAlpha(18),
          blurRadius: 20,
          offset: const Offset(0, 4),
        ),
      ];

  static List<BoxShadow> get shadowBlue => [
        BoxShadow(
          color: blue.withAlpha(65),
          blurRadius: 20,
          spreadRadius: -2,
          offset: const Offset(0, 6),
        ),
      ];

  static List<BoxShadow> get shadowRed => [
        BoxShadow(
          color: red.withAlpha(55),
          blurRadius: 16,
          offset: const Offset(0, 4),
        ),
      ];
}

// ══════════════════════════════════════════════════════════════════════════════
//  DRIVER MATCHING SCREEN
// ══════════════════════════════════════════════════════════════════════════════

class DriverMatchingScreen extends StatefulWidget {
  const DriverMatchingScreen({super.key});

  @override
  State<DriverMatchingScreen> createState() => _DriverMatchingScreenState();
}

class _DriverMatchingScreenState extends State<DriverMatchingScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  // ── Route args ────────────────────────────────────────────────────────────
  String _rideId = '';
  int _amount = 0;
  String _vehicleName = '';
  String _pickup = '';
  String _drop = '';
  double _pickupLat = 0, _pickupLng = 0;
  double _dropLat = 0, _dropLng = 0;

  /// Pickups after the first, in the order the driver collects them — from
  /// the `pickupPoints` argument. Empty for a single-pickup ride.
  List<RideStop> _extraPickups = const [];

  // ── Tip — switched off; see BOOST below ──────────────────────────────────
  // /// Seat count of the booked vehicle — decides which tip amounts are offered.
  // /// 0 means unknown (the catalogue had no match), which falls back to the
  // /// standard set.
  // int _capacity = 0;
  //
  // /// Tip on the ride so far, as last reported by the backend.
  // int _tipAmount = 0;
  //
  // /// Fare before the tip, from the add-tip response — lets the card show the
  // /// "₹100 ride + ₹20 tip" split without recomputing it locally.
  // int _rideFare = 0;
  //
  // /// The chip currently in flight, so only that one shows a spinner.
  // int? _pendingTip;
  //
  // /// The boost card stays out of the way while the search still looks healthy,
  // /// and slides in once it is clearly taking a while. A one-way latch: once
  // /// shown it stays, so adding an amount (which resets the wait) can't make it
  // /// vanish under the rider's finger.
  // bool _boostVisible = false;
  // Timer? _boostTimer;
  // late AnimationController _boostCtrl;
  // late Animation<double> _boostFade;
  // late Animation<Offset> _boostSlide;

  // ── Map ───────────────────────────────────────────────────────────────────
  /// Completer for the GoogleMapController — resolved once the map is ready.
  final Completer<GoogleMapController> _mapCtrl = Completer();

  /// All markers shown on the map (pickup green pin + drop red pin).
  final Set<Marker> _markers = {};

  /// The dashed route polyline between pickup and drop.
  final Set<Polyline> _polylines = {};

  // ── State ─────────────────────────────────────────────────────────────────
  bool _initialized = false;
  bool _cancelling = false;

  /// The single owner of poll scheduling. Non-null means polling is running —
  /// see [_polling], [_startPolling] and [_stopPolling].
  Timer? _pollTimer;

  /// A poll is mid-flight. `Timer.periodic` does not wait for its callback, so
  /// without this a request slower than [_pollInterval] would have the next tick
  /// land on top of it. The old self-rescheduling chain could not overlap because
  /// it only scheduled the next run after the previous one finished; this
  /// preserves that property. Mirrors live tracking's `_fetchingRide`.
  bool _pollInFlight = false;

  int _waitSeconds = 0;
  Timer? _waitTimer;

  /// Clock time the 5-minute search window ends by — shown to the rider as
  /// an absolute ETA-style time (e.g. "Matched by 7:35 PM"), Uber-style,
  /// instead of a ticking "X min left" countdown. Moves forward whenever a tip
  /// restarts the window.
  late DateTime _searchDeadline;
  Timer? _timeoutTimer;
  bool _timedOut = false;

  // ── Guard flag — prevents the cancel dialog opening twice simultaneously ──
  bool _cancelDialogOpen = false;

  /// The ride's status as polling last saw it — what the cancel sheet picks
  /// its reasons from. Searching until a poll says otherwise: while no driver
  /// is assigned the active list can come back empty, which carries no status
  /// at all.
  RideStatus _rideStatus = RideStatus.searching;

  /// The 5-minute timeout fell due while the rider was in the cancel sheet and
  /// was held back for it — see [_handleTimeout].
  bool _timeoutDeferred = false;

  /// True only once the backend has *confirmed* the timeout cancellation.
  /// Back gestures/buttons behave normally (plain pop) in this state, so it
  /// must never be set on an unconfirmed request — the ride would still be
  /// live and a driver could still accept it.
  bool _autoCancelled = false;

  /// The 5-minute auto-cancel was attempted and did not go through, so the ride
  /// is still live on the backend. The rider has to be told and given a way to
  /// cancel it by hand rather than being allowed to walk away.
  bool _autoCancelFailed = false;

  // ── Animations ────────────────────────────────────────────────────────────

  late AnimationController _entranceCtrl;
  late Animation<double> _entranceFade;
  late Animation<Offset> _entranceSlide;

  late AnimationController _radarCtrl;

  late AnimationController _breatheCtrl;
  late Animation<double> _breatheScale;

  late AnimationController _dotCtrl;

  late AnimationController _progressCtrl;

  late AnimationController _stepCtrl;

  // Rotating search steps
  static const _searchSteps = [
    'Scanning nearby drivers',
    'Matching your vehicle type',
    'Verifying driver ratings',
    'Confirming availability',
  ];
  int _stepIndex = 0;
  late Timer _stepTimer;

  static const _pollInterval = Duration(seconds: 3);
  static const _searchTimeout = Duration(minutes: 5);

  /// Keeps the search alive while the app is backgrounded.
  ///
  /// Worth more here than on the tracking screen: a driver accepting while the
  /// rider is in another app is exactly the moment they want to be told, and
  /// this screen's own poll is stopped by then.
  late final RideBackgroundBinding _background = RideBackgroundBinding(
    // Read synchronously at the moment of backgrounding, so: fields only. A
    // timed-out search whose auto-cancel failed is still live on the backend —
    // a driver can still accept it — so it stays worth watching.
    isRideLive: () =>
        _rideId.isNotEmpty &&
        !_cancelling &&
        !_autoCancelled &&
        (!_timedOut || _autoCancelFailed),
    onEvent: _onBackgroundRideEvent,
  );

  /// Set when the background service saw a driver take the ride. The navigation
  /// itself waits for resume — see [_onBackgroundRideEvent].
  bool _driverFoundInBackground = false;

  // Tip — switched off; see BOOST below.
  // /// How long a search runs before the boost card is offered.
  // static const _boostAfter = Duration(seconds: 45);

  // ──────────────────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _background.attach();

    // ── Entrance
    _entranceCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 540));
    _entranceFade =
        CurvedAnimation(parent: _entranceCtrl, curve: Curves.easeOut);
    _entranceSlide = Tween<Offset>(
      begin: const Offset(0, 0.04),
      end: Offset.zero,
    ).animate(
        CurvedAnimation(parent: _entranceCtrl, curve: Curves.easeOutCubic));

    // ── Radar rings
    _radarCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 2000))
      ..repeat();

    // ── Breathe
    _breatheCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1600))
      ..repeat(reverse: true);
    _breatheScale = Tween<double>(begin: 0.94, end: 1.06).animate(
        CurvedAnimation(parent: _breatheCtrl, curve: Curves.easeInOut));

    // ── Dots
    _dotCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..repeat();

    // ── Progress
    _progressCtrl =
        AnimationController(vsync: this, duration: const Duration(seconds: 8))
          ..repeat();

    // ── Step cycle
    _stepCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 400));
    _stepTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted) return;
      _stepCtrl.forward(from: 0).then((_) {
        if (!mounted) return;
        setState(() => _stepIndex = (_stepIndex + 1) % _searchSteps.length);
        _stepCtrl.reverse();
      });
    });

    // ── Wait counter
    _waitTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _waitSeconds++);
    });

    // ── Boost card reveal — switched off with the rest of tips; see BOOST
    // _boostCtrl = AnimationController(
    //     vsync: this, duration: const Duration(milliseconds: 420));
    // _boostFade = CurvedAnimation(parent: _boostCtrl, curve: Curves.easeOut);
    // _boostSlide = Tween<Offset>(
    //   begin: const Offset(0, 0.10),
    //   end: Offset.zero,
    // ).animate(CurvedAnimation(parent: _boostCtrl, curve: Curves.easeOutCubic));
    // _boostTimer = Timer(_boostAfter, _revealBoost);

    // ── Timeout timer (5 minutes)
    _searchDeadline = DateTime.now().add(_searchTimeout);
    _timeoutTimer = Timer(_searchTimeout, _handleTimeout);

    Future.delayed(const Duration(milliseconds: 80), () {
      if (mounted) _entranceCtrl.forward();
    });
  }

  // ──────────────────────────────────────────────────────────────────────────

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;

    final args = (ModalRoute.of(context)?.settings.arguments as Map?) ?? {};
    _rideId = args['rideId']?.toString() ?? '';
    _amount = (args['amount'] as num?)?.toInt() ?? 0;
    _vehicleName = args['vehicleName']?.toString() ?? 'Ride';
    _pickup = args['pickup']?.toString() ?? '';
    _drop = args['drop']?.toString() ?? '';
    _pickupLat = (args['pickupLat'] as num?)?.toDouble() ?? 0.0;
    _pickupLng = (args['pickupLng'] as num?)?.toDouble() ?? 0.0;
    _dropLat = (args['dropLat'] as num?)?.toDouble() ?? 0.0;
    _dropLng = (args['dropLng'] as num?)?.toDouble() ?? 0.0;
    // Every pickup in the backend's own shape; the first is the pickup above.
    _extraPickups = RideStop.listFrom(args['pickupPoints']).skip(1).toList();

    // Tip — switched off; see BOOST below.
    // // Seat count decides the tip amounts. The booking screens pass it
    // // directly; anything that doesn't (a resumed ride opened from home) is
    // // matched against the cached vehicle catalogue instead.
    // _capacity = (args['capacity'] as num?)?.toInt() ?? 0;
    // if (_capacity <= 0) {
    //   _capacity = VehicleCatalog.capacityFor(
    //     vehicleId: args['vehicleId']?.toString(),
    //     vehicleName: _vehicleName,
    //   );
    // }
    // _tipAmount = (args['tipAmount'] as num?)?.toInt() ?? 0;
    // // A ride that already carries an added amount (resumed from home) shows
    // // the card straight away — the rider has clearly seen it before.
    // if (_tipAmount > 0) {
    //   _boostVisible = true;
    //   _boostCtrl.value = 1;
    //   _boostTimer?.cancel();
    // }

    // Build markers + polyline now that coordinates are available
    _buildMapOverlays();

    if (_rideId.isNotEmpty) {
      _startPolling();
      // Arm the background service here, in the foreground, as soon as the ride
      // id is known. Arming reads the auth token asynchronously; doing that at
      // backgrounding time instead is what gets an Android 12+ foreground start
      // refused.
      unawaited(_background.armFor(_rideId));
    }
  }

  // ── Map overlays ──────────────────────────────────────────────────────────

  /// Creates pickup marker, drop marker, and the dashed polyline.
  /// Called once after args are parsed. Safe to call even if coords are 0 —
  /// the map will show a sensible fallback.
  /// Adds pickup + drop markers immediately, then fetches the real road route
  /// from the Directions API and replaces the straight-line polyline.
  void _buildMapOverlays() {
    if (_pickupLat == 0 && _pickupLng == 0) return;

    final pickupLatLng = LatLng(_pickupLat, _pickupLng);
    final dropLatLng = LatLng(_dropLat, _dropLng);
    final waypoints = [for (final p in _extraPickups) LatLng(p.lat, p.lng)];
    final multiPickup = _extraPickups.isNotEmpty;

    // 1. Place markers immediately so the map isn't blank while the route loads.
    setState(() {
      _markers
        ..clear()
        ..addAll([
          Marker(
            markerId: const MarkerId('pickup'),
            position: pickupLatLng,
            infoWindow: InfoWindow(
              title: multiPickup ? 'Pickup 1' : 'Pickup',
              snippet: _pickup,
            ),
            icon: BitmapDescriptor.defaultMarkerWithHue(
              BitmapDescriptor.hueGreen,
            ),
          ),
          for (var i = 0; i < _extraPickups.length; i++)
            Marker(
              markerId: MarkerId('pickup${i + 2}'),
              position: waypoints[i],
              infoWindow: InfoWindow(
                title: 'Pickup ${i + 2}',
                snippet: _extraPickups[i].address,
              ),
              icon: BitmapDescriptor.defaultMarkerWithHue(
                BitmapDescriptor.hueGreen,
              ),
            ),
          Marker(
            markerId: const MarkerId('drop'),
            position: dropLatLng,
            infoWindow: InfoWindow(title: 'Drop-off', snippet: _drop),
            icon: BitmapDescriptor.defaultMarkerWithHue(
              BitmapDescriptor.hueRed,
            ),
          ),
        ]);

      // Temporary straight-line fallback shown while the API responds.
      _polylines
        ..clear()
        ..add(
          Polyline(
            polylineId: const PolylineId('route'),
            points: [pickupLatLng, ...waypoints, dropLatLng],
            color: _T.blue.withAlpha(100),
            width: 3,
            patterns: [PatternItem.dash(10), PatternItem.gap(6)],
            startCap: Cap.roundCap,
            endCap: Cap.roundCap,
          ),
        );
    });

    // 2. Fetch the real route and update the polyline.
    _fetchAndDrawRoute(pickupLatLng, dropLatLng, waypoints: waypoints);
  }

  /// Calls the Google Maps Directions API and draws the actual road polyline.
  /// [waypoints] are the further pickups, driven through in order.
  Future<void> _fetchAndDrawRoute(
    LatLng origin,
    LatLng destination, {
    List<LatLng> waypoints = const [],
  }) async {
    try {
      final uri = Uri.https(
        'maps.googleapis.com',
        '/maps/api/directions/json',
        {
          'origin': '${origin.latitude},${origin.longitude}',
          'destination': '${destination.latitude},${destination.longitude}',
          if (waypoints.isNotEmpty)
            'waypoints': waypoints
                .map((w) => '${w.latitude},${w.longitude}')
                .join('|'),
          'mode': 'driving',
          'key': Env.googleMapsKey,
        },
      );

      final response = await http.get(uri);
      if (!mounted) return;

      if (response.statusCode != 200) return;

      final data = json.decode(response.body) as Map<String, dynamic>;
      final status = data['status']?.toString();
      if (status != 'OK') {
        debugPrint('Directions API status: $status');
        return;
      }

      final routes = data['routes'] as List?;
      if (routes == null || routes.isEmpty) return;

      final overviewPolyline =
          routes.first['overview_polyline']?['points']?.toString();
      if (overviewPolyline == null || overviewPolyline.isEmpty) return;

      final routePoints = _PolylineDecoder.decode(overviewPolyline);
      if (!mounted) return;

      setState(() {
        _polylines
          ..clear()
          ..add(
            Polyline(
              polylineId: const PolylineId('route'),
              points: routePoints,
              color: _T.blue,
              width: 5,
              startCap: Cap.roundCap,
              endCap: Cap.roundCap,
              jointType: JointType.round,
            ),
          );
      });
    } catch (e) {
      debugPrint('_fetchAndDrawRoute error: $e');
      // Keep the straight-line fallback already on screen — no crash.
    }
  }

  /// Called once the GoogleMapController is ready — animates the camera to
  /// show every pickup and the drop with comfortable padding.
  Future<void> _fitBounds(GoogleMapController ctrl) async {
    if (_pickupLat == 0 && _pickupLng == 0) return;

    // A small delay lets the map tiles load first
    await Future.delayed(const Duration(milliseconds: 400));
    if (!mounted) return;

    final lats = [_pickupLat, _dropLat, for (final p in _extraPickups) p.lat];
    final lngs = [_pickupLng, _dropLng, for (final p in _extraPickups) p.lng];
    final bounds = LatLngBounds(
      southwest: LatLng(lats.reduce(math.min), lngs.reduce(math.min)),
      northeast: LatLng(lats.reduce(math.max), lngs.reduce(math.max)),
    );

    try {
      await ctrl.animateCamera(
        CameraUpdate.newLatLngBounds(bounds, 60), // 60-px padding
      );
    } catch (e) {
      // The platform view can go away mid-animation (the rider navigated on,
      // or the map was recreated). Nothing to recover — just don't let it
      // escape as an unhandled error from this fire-and-forget call.
      debugPrint('_fitBounds error: $e');
    }
  }

  void _onMapCreated(GoogleMapController ctrl) {
    if (!_mapCtrl.isCompleted) _mapCtrl.complete(ctrl);
    _fitBounds(ctrl);
  }

  // ── Polling ───────────────────────────────────────────────────────────────

  /// Starts — or restarts — the active-ride poll.
  ///
  /// Cancel-then-create is the whole safety property: whatever the state of a
  /// previous run, this leaves exactly one scheduler behind. The old shape was a
  /// self-rescheduling chain (`await Future.delayed(...); _pollOnce();`) guarded
  /// only by a bool, and that could run two chains at once. On pause the bool
  /// went false while an in-flight chain sat parked inside its delay; a resume
  /// inside that window passed the `if (_polling) return` guard, started a second
  /// chain, and then the first woke, saw the bool true again, and carried on.
  /// Every pause/resume inside the window added another. The two recovery paths
  /// that restart polling after stopping it — [_onAutoCancelFailed] and the
  /// failed-cancel branch of [_handleCancelIntent] — had the same shape.
  ///
  /// Matches the mechanism live tracking already uses (see its `_startPolling`).
  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(_pollInterval, (_) => _pollOnce());
    // Immediately, not on the first tick: the resume path and
    // [_onAutoCancelFailed] both rely on a poll happening now rather than in
    // three seconds — that first poll is what carries a rider whose driver was
    // found while the app was away straight through to live tracking.
    _pollOnce();
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  /// Whether polling is meant to be running. Derived from the timer rather than
  /// tracked separately, so the two can never disagree — an in-flight
  /// [_pollOnce] reads this after each await to bail out when polling has since
  /// been stopped.
  bool get _polling => _pollTimer != null;

  /// Same treatment as live tracking: stop hitting the network every 3s for a
  /// radar nobody is watching, and pick straight back up on return so a driver
  /// assigned while the app was away is noticed immediately rather than a tick
  /// later.
  ///
  /// `inactive` is not treated as backgrounded — it fires transiently.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // First, and with nothing asynchronous in front of it: a suspension here
    // would push the service start outside the window where Android still
    // counts the app as foregrounded, and it would be refused.
    _background.handleLifecycle(state);

    if (state == AppLifecycleState.resumed) {
      if (_cancelling || _autoCancelled || _rideId.isEmpty) return;
      // A timed-out search stays stopped — unless its auto-cancel failed, in
      // which case the ride is still live and polling is what carries the
      // rider into tracking if a driver accepts after all.
      //
      // _driverFoundInBackground is the third way past this guard: the service
      // watched a driver take the ride while the app was away, so whatever the
      // local 5-minute clock thinks, this search ended in a match and the rider
      // belongs on live tracking. _startPolling polls immediately, so the next
      // tick is what takes them there.
      if (_timedOut && !_autoCancelFailed && !_driverFoundInBackground) return;
      _startPolling();
    } else if (state != AppLifecycleState.inactive) {
      _stopPolling();
    }
  }

  /// A ride update observed by the background service while the app was away.
  ///
  /// This does not navigate. Pushing a route onto a Navigator belonging to a
  /// backgrounded app builds the destination — a full live-tracking screen with
  /// a GoogleMap on it — against no visible surface, and this screen already
  /// has to defer its own navigation once (for an open cancel sheet). Instead
  /// it records what was seen; the `resumed` branch above restarts polling, and
  /// the first tick lands the rider on live tracking through the one path that
  /// already handles the stack correctly.
  void _onBackgroundRideEvent(RideBackgroundEvent event) {
    if (!mounted) return;

    switch (event.type) {
      case RideBackgroundEventType.update:
      case RideBackgroundEventType.unknown:
        if (event.status.hasDriver) {
          _driverFoundInBackground = true;
          // The search is over, so the 5-minute auto-cancel must not fire on a
          // ride a driver has already taken. This is the one thing that cannot
          // wait for resume: the Dart timer is still armed and would cancel a
          // live, accepted ride out from under the rider.
          _timeoutTimer?.cancel();
          _timeoutTimer = null;
        }

      case RideBackgroundEventType.ended:
        // Cancelled or completed while away — either way this screen has
        // nothing left to search for. Resume runs a poll that resolves it.
        unawaited(_background.end());

      case RideBackgroundEventType.error:
        debugPrint('[DriverMatching] background service stopped');
    }
  }

  /// One poll. Scheduling is [_startPolling]'s job — this never reschedules
  /// itself, which is what stopped two chains being able to exist at once.
  Future<void> _pollOnce() async {
    if (!mounted || !_polling || _pollInFlight) return;
    _pollInFlight = true;

    try {
      final token = await StorageService.getToken();
      if (token == null || token.isEmpty || !mounted || !_polling) return;

      // Shorter than the default 20s so a stalled request cannot outlive
      // several poll intervals and pile attempts up behind it.
      final res = await ApiService.activeRide(
        token,
        timeout: const Duration(seconds: 10),
      );
      if (!mounted || !_polling) return;

      // activeRide answers with a list — empty while no ride is assigned yet.
      final rides = res['data'];
      final first = rides is List && rides.isNotEmpty ? rides.first : rides;
      final data = first is Map<String, dynamic> ? first : null;
      final status = data?['status']?.toString() ?? '';

      // Anything past the search means a driver is on the job — assigned,
      // waiting at pickup, or already driving (the rider may have been picked
      // up while this screen was open). Any of those must not leave the rider
      // stuck on the radar.
      final rideStatus = RideStatus.parse(status);
      if (rideStatus.hasDriver) {
        // Recorded before the sheet check below: navigation waits for an open
        // cancel sheet, and a sheet reopened in that gap must offer the
        // reasons for a ride that has a driver.
        _rideStatus = rideStatus;

        // Replacing the route under an open sheet leaves the navigator in a
        // broken state, so this tick does nothing and the next one — three
        // seconds later, by which time the sheet is closed — carries the rider
        // through. Previously this awaited and called itself, which is a second
        // place two chains could diverge from.
        if (_cancelDialogOpen) return;

        _stopPolling();
        // The ride is not over, it just changes hands — live tracking arms for
        // the same id. Without this, dispose() on the way out would disarm and
        // leave a gap that the next screen can only close after a round trip.
        _background.handOff();
        HapticFeedback.mediumImpact();
        // The ride is committed, so the whole booking flow comes off the stack:
        // search, fare-estimate and this screen. A plain pushReplacement only
        // replaced *this* screen and left fare-estimate underneath, where a
        // back gesture out of live tracking landed the rider on a live "Confirm
        // Ride" button and let them book a second concurrent ride.
        //
        // Keeps everything up to and including '/home', so back from live
        // tracking goes home. Not `route.isFirst`: after a fresh login the
        // first route is '/login', not '/home'.
        //
        // Live tracking reads the active ride from the API and takes no
        // arguments, so nothing is stranded by dropping these routes.
        Navigator.pushNamedAndRemoveUntil(
          context,
          '/live-tracking',
          ModalRoute.withName('/home'),
        );
        return;
      }
    } catch (e) {
      // A timeout or a dropped connection must not end the search: the ride is
      // live on the backend either way, so log it and try again next tick.
      // Without this the exception escapes as an unhandled async error and
      // polling stops for good, stranding the rider on the radar.
      debugPrint('Driver matching poll failed: $e');
    } finally {
      // Cleared on every exit, including the early returns above, or one bailed
      // poll would block every tick after it.
      _pollInFlight = false;
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  CANCEL  — single entry-point used by EVERY back gesture + button
  // ══════════════════════════════════════════════════════════════════════════

  /// Shows the cancel sheet and, once it reports the ride cancelled, tears the
  /// search down and navigates home. Returns `true` if navigation occurred
  /// (caller can use this to decide whether to pop on its own).
  ///
  /// The request itself — reason, spinner, errors, retry — lives in the sheet,
  /// which only reports a cancellation the backend confirmed. Polling carries
  /// on while it is open: [_cancelDialogOpen] already holds any navigation
  /// back, and a refused cancel leaves the search exactly as it was.
  Future<bool> _handleCancelIntent() async {
    if (_cancelDialogOpen || _cancelling) return false;
    _cancelDialogOpen = true;

    HapticFeedback.lightImpact();

    final cancelled = await showCancelRideSheet(
      context,
      rideId: _rideId,
      status: _rideStatus,
    );

    _cancelDialogOpen = false;

    if (!mounted) return false;

    if (!cancelled) {
      if (_timeoutDeferred) {
        _timeoutDeferred = false;
        _handleTimeout();
      }
      return false;
    }

    setState(() => _cancelling = true);

    _stopPolling();
    _waitTimer?.cancel();
    _timeoutTimer?.cancel();
    unawaited(_background.end());

    HapticFeedback.mediumImpact();

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Ride cancelled successfully'),
        behavior: SnackBarBehavior.floating,
      ),
    );

    Navigator.pushNamedAndRemoveUntil(
      context,
      '/home',
      (route) => false,
    );

    return true;
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  BOOST  — extra on top of the fare, to get picked up sooner
  // ══════════════════════════════════════════════════════════════════════════
  //
  // Tips are switched off. Everything tip-related in this file is commented
  // out rather than deleted — leave it commented until tips are explicitly
  // asked back.

  // /// Amounts offered for the booked vehicle. Bigger cabs (5–6 seaters) carry
  // /// bigger fares, so they start at ₹20 and go up to ₹100 instead.
  // List<int> get _tipOptions =>
      // _capacity >= 5 ? const [20, 30, 50, 100] : const [10, 20, 30, 50];

  // /// Adding more only makes sense while a driver is still being looked for.
  // bool get _canTip =>
      // !_timedOut && !_cancelling && !_autoCancelled && _rideId.isNotEmpty;

  // /// Brings the card in once the search has run long enough to be worth
  // /// nudging. Silent no-op if the ride is already over.
  // void _revealBoost() {
    // if (!mounted || _boostVisible || !_canTip) return;
    // setState(() => _boostVisible = true);
    // _boostCtrl.forward();
    // // The card can land just below the fold — a light tick tells the rider
    // // something new arrived without yanking the scroll position around.
    // HapticFeedback.selectionClick();
  // }

  // Future<void> _addTip(int amount) async {
    // if (_pendingTip != null || !_canTip) return;

    // HapticFeedback.mediumImpact();
    // setState(() => _pendingTip = amount);

    // try {
      // final token = await StorageService.getToken();
      // if (token == null || token.isEmpty) {
        // if (mounted) {
          // _snack('Session expired. Please log in again.', isError: true);
        // }
        // return;
      // }

      // final res = await ApiService.addTip(
        // token: token,
        // rideId: _rideId,
        // tipAmount: amount,
      // );
      // if (!mounted) return;

      // if (res['success'] == true) {
        // final d = res['data'] as Map<String, dynamic>?;
        // setState(() {
          // // The backend is the authority on the running total — a second tip
          // // adds to the first, and only it knows the resulting figures.
          // _tipAmount =
              // (d?['tipAmount'] as num?)?.toInt() ?? _tipAmount + amount;
          // _amount = (d?['estimatedFare'] as num?)?.toInt() ?? _amount + amount;
          // _rideFare = (d?['rideFare'] as num?)?.toInt() ?? _amount - _tipAmount;
        // });
        // _restartSearchWindow();
        // HapticFeedback.mediumImpact();
        // _snack('₹$amount added — searching for another 5 minutes');
      // } else {
        // final msg = res['message']?.toString();
        // _snack(
          // msg != null && msg.isNotEmpty ? msg : 'Could not add ₹$amount.',
          // isError: true,
        // );
      // }
    // } catch (_) {
      // if (mounted) {
        // _snack('Could not add ₹$amount. Please try again.', isError: true);
      // }
    // } finally {
      // if (mounted) setState(() => _pendingTip = null);
    // }
  // }

  // /// Gives the search a fresh 5 minutes after money is added, so a sweetened
  // /// ride isn't cancelled moments later by the original deadline.
  // void _restartSearchWindow() {
    // if (!mounted || !_canTip) return;
    // _timeoutTimer?.cancel();
    // _timeoutTimer = Timer(_searchTimeout, _handleTimeout);
    // _waitTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      // if (mounted) setState(() => _waitSeconds++);
    // });
    // setState(() {
      // _searchDeadline = DateTime.now().add(_searchTimeout);
      // _waitSeconds = 0;
    // });
  // }

  void _snack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppColors.error : _T.green,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  TIMEOUT HANDLER
  // ══════════════════════════════════════════════════════════════════════════

  void _handleTimeout() {
    if (!mounted || _timedOut || _cancelling) return;

    // The rider is in the cancel sheet, possibly with their own cancellation
    // already on its way. Auto-cancelling underneath would race it and drop
    // the reason they gave; if they keep the ride instead, the sheet closing
    // runs this again.
    if (_cancelDialogOpen) {
      _timeoutDeferred = true;
      return;
    }

    // Stop ALL timers immediately so the header wait-label and map
    // wait-time badge both freeze at the 5-minute mark.
    _waitTimer?.cancel();
    _waitTimer = null;
    _stepTimer.cancel();
    _radarCtrl.stop();
    _dotCtrl.stop();
    _breatheCtrl.stop();
    _progressCtrl.stop();

    setState(() => _timedOut = true);
    _stopPolling();

    HapticFeedback.mediumImpact();

    // Auto-cancel the ride on backend
    _cancelRideOnTimeout();
  }

  Future<void> _cancelRideOnTimeout() async {
    final token = await StorageService.getToken();
    if (token == null || !mounted) {
      _onAutoCancelFailed();
      return;
    }

    try {
      final result = await ApiService.cancelRide(
        token: token,
        rideId: _rideId,
        reason: 'No driver found within 5 minutes',
      );
      if (!mounted) return;

      // "Request sent" is not "cancel confirmed". A refusal — most likely a
      // driver having accepted in the gap between polling stopping and this
      // landing — comes back without throwing, and treating that as cancelled
      // let the rider walk away from a ride that was still running.
      if (!ApiService.ok(result)) {
        _onAutoCancelFailed(result['message']?.toString());
        return;
      }

      setState(() => _autoCancelled = true);
      // Confirmed cancelled, so there is nothing left to watch. Only on this
      // branch: _onAutoCancelFailed leaves the ride live on the backend, and a
      // driver can still accept it, so that path keeps the service armed.
      unawaited(_background.end());
    } catch (e) {
      // A genuine network blip lands here. The request may or may not have
      // reached the backend, so the ride is treated as still live.
      debugPrint('Timeout auto-cancel failed: $e');
      if (mounted) _onAutoCancelFailed();
    }
  }

  /// The ride was not confirmed cancelled, so it is still live. Keep the rider
  /// on this screen with a working manual cancel, and resume polling — if a
  /// driver did accept, this is what still carries them into live tracking
  /// instead of leaving them on a dead radar.
  void _onAutoCancelFailed([String? backendMessage]) {
    if (!mounted) return;

    setState(() {
      _autoCancelFailed = true;
      _autoCancelled = false;
    });

    final detail = backendMessage?.trim();
    _snack(
      detail != null && detail.isNotEmpty
          ? detail
          : "Couldn't cancel your ride automatically — it may still be active. "
              'Please cancel it manually.',
      isError: true,
    );

    _startPolling();
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  /// Formats a [DateTime] as a 12-hour clock string, e.g. "7:35 PM".
  String _fmtClock(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final m = t.minute.toString().padLeft(2, '0');
    final ampm = t.hour >= 12 ? 'PM' : 'AM';
    return '$h:$m $ampm';
  }

  // Returns the midpoint of pickup and drop for the initial camera target.
  LatLng get _midpoint {
    if (_pickupLat == 0 && _pickupLng == 0) {
      return const LatLng(17.3850, 78.4867); // Hyderabad fallback
    }
    return LatLng(
      (_pickupLat + _dropLat) / 2,
      (_pickupLng + _dropLng) / 2,
    );
  }

  // ── Dispose ───────────────────────────────────────────────────────────────

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _background.dispose();
    _stopPolling();
    _entranceCtrl.dispose();
    _radarCtrl.dispose();
    _breatheCtrl.dispose();
    _dotCtrl.dispose();
    _progressCtrl.dispose();
    _stepCtrl.dispose();
    // _boostCtrl.dispose(); // tip — switched off; see BOOST
    _stepTimer.cancel();
    _waitTimer?.cancel();
    _timeoutTimer?.cancel();
    // _boostTimer?.cancel(); // tip — switched off; see BOOST
    // The native map view leaks without this — every visit to this screen
    // would otherwise leave a live GoogleMap behind it.
    if (_mapCtrl.isCompleted) {
      _mapCtrl.future.then((c) => c.dispose()).catchError((_) {});
    }
    super.dispose();
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  BUILD ROOT
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    _T.configure(context);

    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: AppColors.transparent,
      statusBarIconBrightness: Brightness.light,
    ));

    // ── PopScope intercepts EVERY back gesture (swipe, hardware button).
    //    canPop: false + onPopInvokedWithResult is the Flutter 3.12+ pattern
    //    that correctly works with Android 14 predictive back.
    return PopScope<Object?>(
      // Allow normal pop once the ride is auto-cancelled — no confirmation needed.
      canPop: _autoCancelled,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        // didPop is true when _autoCancelled is true — Flutter handled it.
        if (!didPop) _handleCancelIntent();
      },
      child: Scaffold(
        backgroundColor: _T.bg,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(),
            Expanded(
              child: SafeArea(
                top: false,
                bottom: false,
                child: FadeTransition(
                  opacity: _entranceFade,
                  child: SlideTransition(
                    position: _entranceSlide,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildMapCard(),
                        Expanded(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _timedOut
                                    ? _buildTimeoutCard()
                                    : _buildSearchingCard(),
                                // Tip — switched off; see BOOST.
                                // // Held back until the search has run a while
                                // // (and never on a timed-out ride, which is
                                // // already cancelled), so the screen opens on
                                // // the search itself rather than an upsell.
                                // if (!_timedOut && _boostVisible) ...[
                                //   const SizedBox(height: 12),
                                //   FadeTransition(
                                //     opacity: _boostFade,
                                //     child: SlideTransition(
                                //       position: _boostSlide,
                                //       child: _buildBoostCard(),
                                //     ),
                                //   ),
                                // ],
                                const SizedBox(height: 12),
                                _buildRouteCard(),
                                const SizedBox(height: 12),
                                _buildTrustRow(),
                                const SizedBox(height: 20),
                                _timedOut
                                    ? _buildRetryButton()
                                    : _buildCancelButton(),
                                SizedBox(
                                  height:
                                      MediaQuery.of(context).padding.bottom +
                                          24,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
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

  // ══════════════════════════════════════════════════════════════════════════
  //  HEADER
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildHeader() {
    return Container(
      width: double.infinity,
      color: AppColors.brandPrimary,
      padding: EdgeInsets.fromLTRB(
        8,
        MediaQuery.of(context).padding.top + 6,
        8,
        14,
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          // ── Back button — triggers the same cancel flow
          Align(
            alignment: Alignment.centerLeft,
            child: Semantics(
              label: 'Go back',
              button: true,
              child: GestureDetector(
                // After auto-cancel: plain pop. Otherwise: cancel confirmation.
                onTap: _autoCancelled
                    ? () => Navigator.pop(context)
                    : _handleCancelIntent,
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppColors.white.withAlpha(28),
                    borderRadius: BorderRadius.circular(_T.r12),
                    border: Border.all(color: AppColors.white.withAlpha(50)),
                  ),
                  child: const Icon(
                    Icons.arrow_back_rounded,
                    color: AppColors.white,
                    size: 18,
                  ),
                ),
              ),
            ),
          ),
          // ── Title + live dot, centered
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Finding Your Driver',
                style: TextStyle(
                  color: AppColors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                  height: 1.1,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _AnimatedDot(controller: _dotCtrl),
                  const SizedBox(width: 6),
                  Text(
                    'Searching',
                    style: TextStyle(
                      color: AppColors.white.withAlpha(190),
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  MAP CARD  — real Google Map with pickup + drop markers + polyline
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildMapCard() {
    // Initial camera: midpoint of route, zoom 13 so both pins are visible
    // before fitBounds animates (avoids a jarring first frame at 0,0)
    final initialCamera = CameraPosition(
      target: _midpoint,
      zoom: _pickupLat == 0 ? 11.0 : 13.0,
    );

    return Container(
      height: 210,
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      decoration: BoxDecoration(
        color: _T.surface,
        borderRadius: BorderRadius.circular(_T.r20),
        border: Border.all(color: _T.border),
        boxShadow: _T.shadowMd,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(_T.r20),
        child: Stack(
          children: [
            // ── Real Google Map
            GoogleMap(
              onMapCreated: _onMapCreated,
              initialCameraPosition: initialCamera,
              markers: _markers,
              polylines: _polylines,
              myLocationEnabled: false,
              myLocationButtonEnabled: false,
              zoomControlsEnabled: false,
              compassEnabled: false,
              mapToolbarEnabled: false,
              buildingsEnabled: true,
              trafficEnabled: false,
              mapType: MapType.normal,
              // Disable all gestures so the card just shows the route;
              // users interact with the map on the live-tracking screen.
              scrollGesturesEnabled: false,
              zoomGesturesEnabled: false,
              rotateGesturesEnabled: false,
              tiltGesturesEnabled: false,
              liteModeEnabled: false,
            ),

            // ── Radar rings overlay (centred on the map card)
            Center(
              child: AnimatedBuilder(
                animation: _radarCtrl,
                builder: (_, __) => Stack(
                  alignment: Alignment.center,
                  children: [
                    _buildRadarRing(0.0),
                    _buildRadarRing(0.33),
                    _buildRadarRing(0.66),
                  ],
                ),
              ),
            ),

            // ── Top gradient — improves readability of badges
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 60,
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        _T.white.withAlpha(160),
                        _T.white.withAlpha(0),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // ── LIVE badge (top-left)
            Positioned(
              top: 12,
              left: 12,
              child: _LiveBadge(dotController: _dotCtrl),
            ),

            // ── "Re-fit" button (bottom-right) — lets user restore the
            //    fitted-bounds view if they accidentally scrolled the map.
            Positioned(
              bottom: 10,
              right: 10,
              child: GestureDetector(
                onTap: () async {
                  HapticFeedback.lightImpact();
                  if (_mapCtrl.isCompleted) {
                    final ctrl = await _mapCtrl.future;
                    _fitBounds(ctrl);
                  }
                },
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: _T.surface,
                    shape: BoxShape.circle,
                    boxShadow: _T.shadowSm,
                    border: Border.all(color: _T.border),
                  ),
                  child: const Icon(
                    Icons.fit_screen_rounded,
                    size: 16,
                    color: _T.blue,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRadarRing(double offset) {
    final t = (_radarCtrl.value + offset) % 1.0;
    final eased = math.sin(t * math.pi);
    final size = 20.0 + eased * 130.0;
    final alpha = ((1.0 - t) * 0.18 * 255).round().clamp(0, 255);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: _T.blue.withAlpha(alpha),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  SEARCHING CARD
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildSearchingCard() {
    return _CardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Breathing icon
          Center(
            child: ScaleTransition(
              scale: _breatheScale,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    width: 90,
                    height: 90,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _T.blue.withAlpha(14),
                    ),
                  ),
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _T.blue.withAlpha(22),
                    ),
                  ),
                  Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      color: _T.blueSoft,
                      shape: BoxShape.circle,
                      boxShadow: _T.shadowBlue,
                    ),
                    child: const Icon(
                      Icons.local_taxi_rounded,
                      color: _T.blue,
                      size: 28,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          // ── Title
          Text(
            'Finding a Driver',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _T.textPri,
              fontSize: 21,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.5,
              height: 1.1,
            ),
          ),
          const SizedBox(height: 6),
          // ── Animated step text
          AnimatedBuilder(
            animation: _stepCtrl,
            builder: (_, __) => Opacity(
              opacity: (1.0 - _stepCtrl.value).clamp(0.0, 1.0),
              child: Text(
                _searchSteps[_stepIndex],
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _T.textSec,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  height: 1.5,
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          // ── Progress bar + hint
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: LinearProgressIndicator(
                  minHeight: 5,
                  color: _T.blue,
                  backgroundColor: _T.blueSoft,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      'This usually takes 2–5 mins',
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _T.textHint,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '• Matched by ${_fmtClock(_searchDeadline)}',
                    style: TextStyle(
                      color: _waitSeconds >= 240 ? _T.red : _T.textSec,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 18),
          // ── Info chips
          Row(
            children: [
              Expanded(
                child: _InfoChip(
                  icon: Icons.currency_rupee_rounded,
                  value: '₹$_amount',
                  label: 'Fare',
                  iconColor: _T.green,
                  bg: _T.greenSoft,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _InfoChip(
                  icon: Icons.local_taxi_rounded,
                  value: _vehicleName,
                  label: 'Vehicle',
                  iconColor: _T.blue,
                  bg: _T.blueSoft,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _InfoChip(
                  icon: Icons.verified_rounded,
                  value: 'Verified',
                  label: 'Driver',
                  iconColor: _T.purple,
                  bg: _T.purpleSoft,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  BOOST CARD  — switched off with the rest of tips; see BOOST above
  // ══════════════════════════════════════════════════════════════════════════

  // Widget _buildBoostCard() {
    // final added = _tipAmount > 0;
    // final busy = _pendingTip != null;
    // // Falls back to the running total minus what was added when the response
    // // didn't carry rideFare, so the split always reconciles with the fare.
    // final rideFare =
        // math.max(0, _rideFare > 0 ? _rideFare : _amount - _tipAmount);

    // return _CardShell(
      // child: Column(
        // crossAxisAlignment: CrossAxisAlignment.stretch,
        // children: [
          // Row(
            // crossAxisAlignment: CrossAxisAlignment.start,
            // children: [
              // Container(
                // width: 36,
                // height: 36,
                // decoration: BoxDecoration(
                  // color: added ? _T.green : _T.amberSoft,
                  // borderRadius: BorderRadius.circular(_T.r10),
                // ),
                // child: Icon(
                  // added ? Icons.check_rounded : Icons.bolt_rounded,
                  // size: 19,
                  // color: added ? AppColors.white : _T.amber,
                // ),
              // ),
              // const SizedBox(width: 11),
              // Expanded(
                // child: Column(
                  // crossAxisAlignment: CrossAxisAlignment.start,
                  // children: [
                    // Text(
                      // added
                          // ? '₹$_tipAmount added to your fare'
                          // : 'Add more to get picked faster',
                      // style: TextStyle(
                        // color: _T.textPri,
                        // fontSize: 15,
                        // fontWeight: FontWeight.w800,
                        // letterSpacing: -0.3,
                        // height: 1.25,
                      // ),
                    // ),
                    // const SizedBox(height: 3),
                    // Text(
                      // added
                          // ? 'We\'re searching again for 5 minutes'
                          // : 'Drivers nearby take a higher fare first',
                      // style: TextStyle(
                        // color: _T.textSec,
                        // fontSize: 12,
                        // fontWeight: FontWeight.w500,
                        // height: 1.35,
                      // ),
                    // ),
                  // ],
                // ),
              // ),
            // ],
          // ),

          // // What it did to the fare — shown only once something was added, so
          // // the rider can always reconcile the new total.
          // if (added) ...[
            // const SizedBox(height: 13),
            // Container(
              // padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              // decoration: BoxDecoration(
                // color: _T.bg,
                // borderRadius: BorderRadius.circular(_T.r10),
                // border: Border.all(color: _T.border),
              // ),
              // child: Row(
                // children: [
                  // Expanded(
                    // child: Text(
                      // '₹$rideFare fare  +  ₹$_tipAmount extra',
                      // style: TextStyle(
                        // color: _T.textSec,
                        // fontSize: 12.5,
                        // fontWeight: FontWeight.w600,
                      // ),
                    // ),
                  // ),
                  // Text(
                    // '₹$_amount',
                    // style: TextStyle(
                      // color: _T.textPri,
                      // fontSize: 14.5,
                      // fontWeight: FontWeight.w900,
                      // letterSpacing: -0.2,
                    // ),
                  // ),
                // ],
              // ),
            // ),
          // ],

          // const SizedBox(height: 14),
          // if (added) ...[
            // Text(
              // 'ADD MORE',
              // style: TextStyle(
                // color: _T.textHint,
                // fontSize: 10.5,
                // fontWeight: FontWeight.w800,
                // letterSpacing: 0.8,
              // ),
            // ),
            // const SizedBox(height: 9),
          // ],

          // // Each tap adds that amount on top of whatever was added before.
          // Row(
            // children: [
              // for (final amount in _tipOptions) ...[
                // Expanded(
                  // child: _TipChip(
                    // amount: amount,
                    // showPlus: added,
                    // loading: _pendingTip == amount,
                    // disabled: busy || !_canTip,
                    // onTap: () => _addTip(amount),
                  // ),
                // ),
                // if (amount != _tipOptions.last) const SizedBox(width: 8),
              // ],
            // ],
          // ),

          // const SizedBox(height: 12),
          // // The promise that makes the extra feel worth paying.
          // Container(
            // padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            // decoration: BoxDecoration(
              // color: _T.greenSoft,
              // borderRadius: BorderRadius.circular(_T.r10),
              // border: Border.all(color: _T.green.withAlpha(45)),
            // ),
            // child: const Row(
              // children: [
                // Icon(Icons.verified_rounded, size: 14, color: _T.green),
                // SizedBox(width: 8),
                // Expanded(
                  // child: Text(
                    // '100% of it goes to your driver',
                    // style: TextStyle(
                      // color: _T.green,
                      // fontSize: 11.5,
                      // fontWeight: FontWeight.w700,
                    // ),
                  // ),
                // ),
              // ],
            // ),
          // ),
        // ],
      // ),
    // );
  // }

  // ══════════════════════════════════════════════════════════════════════════
  //  TIMEOUT CARD
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildTimeoutCard() {
    return _CardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Timeout icon
          Center(
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: 90,
                  height: 90,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _T.red.withAlpha(14),
                  ),
                ),
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _T.red.withAlpha(22),
                  ),
                ),
                Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    color: _T.redSoft,
                    shape: BoxShape.circle,
                    boxShadow: _T.shadowRed,
                  ),
                  child: const Icon(
                    Icons.schedule_rounded,
                    color: _T.red,
                    size: 28,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          // ── Title
          Text(
            'Could Not Find Driver',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _T.textPri,
              fontSize: 21,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.5,
              height: 1.1,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'No drivers available in your area right now.\nPlease try again in a few minutes.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _T.textSec,
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 18),
          // ── Timeout info pill
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: _T.amberSoft,
              borderRadius: BorderRadius.circular(_T.r12),
              border: Border.all(color: _T.amber.withAlpha(50)),
            ),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: _T.white,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: _T.amber,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Search timed out after 5 minutes',
                        style: TextStyle(
                          color: _T.amber,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'High demand or low availability in your area',
                        style: TextStyle(
                          color: _T.textSec,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          // ── Suggestions
          _buildSuggestionItem(
            Icons.access_time_rounded,
            'Try again during peak hours',
          ),
          const SizedBox(height: 8),
          _buildSuggestionItem(
            Icons.location_on_rounded,
            'Move to a busier pickup location',
          ),
          const SizedBox(height: 8),
          _buildSuggestionItem(
            Icons.phone_rounded,
            'Contact support for assistance',
          ),
        ],
      ),
    );
  }

  Widget _buildSuggestionItem(IconData icon, String text) {
    return Row(
      children: [
        Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: _T.blueSoft,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(icon, size: 12, color: _T.blue),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: _T.textSec,
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  ROUTE CARD
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildRouteCard() {
    final multiPickup = _extraPickups.isNotEmpty;
    final stops = <({String label, String value, Color color})>[
      (
        label: multiPickup ? 'PICKUP 1' : 'PICKUP',
        value: _pickup.isNotEmpty ? _pickup : 'Pickup location',
        color: _T.green,
      ),
      for (var i = 0; i < _extraPickups.length; i++)
        (
          label: 'PICKUP ${i + 2}',
          value: _extraPickups[i].address.isNotEmpty
              ? _extraPickups[i].address
              : 'Pickup location',
          color: _T.green,
        ),
      (
        label: 'DROP-OFF',
        value: _drop.isNotEmpty ? _drop : 'Drop location',
        color: _T.red,
      ),
    ];

    return _CardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Section header
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: _T.blueSoft,
                  borderRadius: BorderRadius.circular(_T.r8),
                ),
                child:
                    const Icon(Icons.route_rounded, color: _T.blue, size: 16),
              ),
              const SizedBox(width: 10),
              Text(
                'Your Trip',
                style: TextStyle(
                  color: _T.textPri,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // ── Route visualisation — every pickup in order, then the drop
          for (var i = 0; i < stops.length; i++)
            _buildRouteStop(stops[i], isLast: i == stops.length - 1),
        ],
      ),
    );
  }

  /// One stop of the route card: its dot, the dashed line on to the next stop,
  /// and the address beside them.
  Widget _buildRouteStop(
    ({String label, String value, Color color}) stop, {
    required bool isLast,
  }) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Left: dot + dashed line down to the next stop
          Column(
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: stop.color,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: stop.color.withAlpha(70),
                      blurRadius: 8,
                      spreadRadius: 1,
                    ),
                  ],
                ),
              ),
              if (!isLast)
                Expanded(
                  child: CustomPaint(
                    painter: _DashedLinePainter(color: _T.border),
                    child: const SizedBox(width: 1),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 14),
          // Right: text block
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 14),
              child: _RouteTextBlock(
                label: stop.label,
                value: stop.value,
                color: stop.color,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  TRUST ROW
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildTrustRow() {
    final items = [
      const _TrustItem(
          icon: Icons.shield_rounded,
          label: 'Safe ride',
          color: _T.green,
          bg: _T.greenSoft),
      const _TrustItem(
          icon: Icons.star_rounded,
          label: 'Rated driver',
          color: _T.amber,
          bg: _T.amberSoft),
      _TrustItem(
          icon: Icons.support_agent_rounded,
          label: '24/7 support',
          color: _T.blue,
          bg: _T.blueSoft),
    ];

    return Row(
      children: items.asMap().entries.map((e) {
        final i = e.key;
        final item = e.value;
        return Expanded(
          child: Container(
            margin: EdgeInsets.only(
              left: i == 0 ? 0 : 6,
              right: i == items.length - 1 ? 0 : 6,
            ),
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
            decoration: BoxDecoration(
              color: item.bg,
              borderRadius: BorderRadius.circular(_T.r12),
              border: Border.all(color: item.color.withAlpha(35)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(item.icon, size: 18, color: item.color),
                const SizedBox(height: 5),
                Text(
                  item.label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: item.color,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  CANCEL BUTTON
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildCancelButton() {
    return Semantics(
      label: 'Cancel ride',
      button: true,
      child: GestureDetector(
        // ── Uses the same unified _handleCancelIntent() entry-point
        onTap: _cancelling ? null : _handleCancelIntent,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 56,
          decoration: BoxDecoration(
            color: _cancelling ? _T.redSoft : _T.surface,
            borderRadius: BorderRadius.circular(_T.r16),
            border: Border.all(
              color: _cancelling ? _T.red.withAlpha(80) : _T.border,
              width: 1.5,
            ),
            boxShadow: _cancelling ? _T.shadowRed : _T.shadowXs,
          ),
          child: Center(
            child: _cancelling
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: _T.red,
                    ),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: _T.redSoft,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.close_rounded,
                          color: _T.red,
                          size: 14,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Text(
                        'Cancel Ride',
                        style: TextStyle(
                          color: _T.red,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  RETRY / GO HOME BUTTONS
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildRetryButton() {
    return Column(
      children: [
        // Go Home Button — but when the auto-cancel did not go through the
        // ride is still live, so this routes into the manual cancel
        // confirmation instead of letting the rider walk away from it.
        Semantics(
          label: _autoCancelFailed ? 'Cancel ride' : 'Go to home',
          button: true,
          child: GestureDetector(
            onTap: () {
              HapticFeedback.lightImpact();
              if (_autoCancelFailed) {
                _handleCancelIntent();
                return;
              }
              Navigator.popUntil(context, ModalRoute.withName('/home'));
            },
            child: Container(
              height: 56,
              decoration: BoxDecoration(
                color: _T.blue,
                borderRadius: BorderRadius.circular(_T.r16),
                boxShadow: _T.shadowBlue,
              ),
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _autoCancelFailed
                          ? Icons.cancel_outlined
                          : Icons.home_rounded,
                      color: AppColors.white,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      _autoCancelFailed ? 'Cancel Ride' : 'Go to Home',
                      style: const TextStyle(
                        color: AppColors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        // Support Button
        Semantics(
          label: 'Contact support',
          button: true,
          child: GestureDetector(
            onTap: () {
              HapticFeedback.lightImpact();
              // Add your support contact logic here
            },
            child: Container(
              height: 52,
              decoration: BoxDecoration(
                color: _T.surface,
                borderRadius: BorderRadius.circular(_T.r14),
                border: Border.all(color: _T.border, width: 1.5),
                boxShadow: _T.shadowXs,
              ),
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: _T.blueSoft,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.support_agent_rounded,
                        color: _T.blue,
                        size: 14,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Contact Support',
                      style: TextStyle(
                        color: _T.textPri,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  REUSABLE WIDGETS
// ══════════════════════════════════════════════════════════════════════════════

class _CardShell extends StatelessWidget {
  final Widget child;
  const _CardShell({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _T.surface,
        borderRadius: BorderRadius.circular(_T.r20),
        border: Border.all(color: _T.border),
        boxShadow: _T.shadowSm,
      ),
      child: child,
    );
  }
}

class _AnimatedDot extends StatelessWidget {
  final AnimationController controller;
  const _AnimatedDot({required this.controller});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (_, __) {
        final t = (math.sin(controller.value * math.pi * 2) + 1) / 2;
        final alpha = (100 + t * 155).round();
        return Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _T.green.withAlpha(alpha),
            boxShadow: [
              BoxShadow(
                color: _T.green.withAlpha((alpha * 0.5).round()),
                blurRadius: 6,
                spreadRadius: 1,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _LiveBadge extends StatelessWidget {
  final AnimationController dotController;
  const _LiveBadge({required this.dotController});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: dotController,
      builder: (_, __) {
        final t = (math.sin(dotController.value * math.pi * 2) + 1) / 2;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: _T.surface,
            borderRadius: BorderRadius.circular(20),
            boxShadow: _T.shadowSm,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: _T.green.withAlpha((130 + t * 125).round()),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                'LIVE',
                style: TextStyle(
                  color: _T.textPri,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.0,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// /// One boost amount. Tapping adds it on top of whatever has already been
// /// added, so the label gains a "+" once there is something to add to.
// class _TipChip extends StatelessWidget {
  // final int amount;
  // final bool showPlus, loading, disabled;
  // final VoidCallback onTap;

  // const _TipChip({
    // required this.amount,
    // required this.showPlus,
    // required this.loading,
    // required this.disabled,
    // required this.onTap,
  // });

  // @override
  // Widget build(BuildContext context) {
    // // A chip that isn't the one loading dims while another request is in
    // // flight, so the tapped amount stays the visible focus.
    // final dimmed = disabled && !loading;

    // return Semantics(
      // label: 'Add ₹$amount to the fare',
      // button: true,
      // child: GestureDetector(
        // onTap: disabled ? null : onTap,
        // child: AnimatedContainer(
          // duration: const Duration(milliseconds: 140),
          // height: 46,
          // decoration: BoxDecoration(
            // color: loading ? _T.green : _T.surface,
            // borderRadius: BorderRadius.circular(_T.r12),
            // border: Border.all(
              // color: loading ? _T.green : _T.border,
              // width: 1.5,
            // ),
            // boxShadow: loading ? null : _T.shadowXs,
          // ),
          // child: Center(
            // child: loading
                // ? const SizedBox(
                    // width: 17,
                    // height: 17,
                    // child: CircularProgressIndicator(
                      // strokeWidth: 2,
                      // color: AppColors.white,
                    // ),
                  // )
                // : Text(
                    // '${showPlus ? '+' : ''}₹$amount',
                    // style: TextStyle(
                      // color: dimmed ? _T.textHint : _T.textPri,
                      // fontSize: 14.5,
                      // fontWeight: FontWeight.w800,
                      // letterSpacing: -0.2,
                    // ),
                  // ),
          // ),
        // ),
      // ),
    // );
  // }
// }

class _InfoChip extends StatelessWidget {
  final IconData icon;
  final String value;
  final String label;
  final Color iconColor;
  final Color bg;

  const _InfoChip({
    required this.icon,
    required this.value,
    required this.label,
    required this.iconColor,
    required this.bg,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(_T.r12),
        border: Border.all(color: iconColor.withAlpha(35)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: _T.white,
              shape: BoxShape.circle,
              boxShadow: _T.shadowXs,
            ),
            child: Icon(icon, size: 14, color: iconColor),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: iconColor,
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.1,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              color: _T.textHint,
              fontSize: 10,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _RouteTextBlock extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _RouteTextBlock({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: color,
            fontSize: 9.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.2,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: _T.textPri,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            height: 1.35,
            letterSpacing: -0.1,
          ),
        ),
      ],
    );
  }
}

class _TrustItem {
  final IconData icon;
  final String label;
  final Color color;
  final Color bg;

  const _TrustItem({
    required this.icon,
    required this.label,
    required this.color,
    required this.bg,
  });
}

/// Decodes a Google Maps encoded polyline string into a list of [LatLng].
class _PolylineDecoder {
  static List<LatLng> decode(String encoded) {
    final List<LatLng> points = [];
    int index = 0;
    final int len = encoded.length;
    int lat = 0, lng = 0;

    while (index < len) {
      int shift = 0, result = 0, b;
      do {
        b = encoded.codeUnitAt(index++) - 63;
        result |= (b & 0x1F) << shift;
        shift += 5;
      } while (b >= 0x20);
      final int dlat = ((result & 1) != 0 ? ~(result >> 1) : (result >> 1));
      lat += dlat;

      shift = 0;
      result = 0;
      do {
        b = encoded.codeUnitAt(index++) - 63;
        result |= (b & 0x1F) << shift;
        shift += 5;
      } while (b >= 0x20);
      final int dlng = ((result & 1) != 0 ? ~(result >> 1) : (result >> 1));
      lng += dlng;

      points.add(LatLng(lat / 1e5, lng / 1e5));
    }
    return points;
  }
}

class _DashedLinePainter extends CustomPainter {
  final Color color;
  const _DashedLinePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    const dashH = 4.0;
    const gap = 3.0;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    double y = 0;
    while (y < size.height) {
      canvas.drawLine(
        Offset(size.width / 2, y),
        Offset(size.width / 2, y + dashH),
        paint,
      );
      y += dashH + gap;
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
