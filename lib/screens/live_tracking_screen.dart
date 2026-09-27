import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:myride/core/app_colors.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/auth_service.dart';
import '../core/env.dart';
import '../core/money.dart';
import '../core/ride_background_binding.dart';
import '../core/route_geometry.dart';
import '../core/screen_theme.dart';
import '../core/stop_progress.dart';
import '../models/cancel_reason.dart';
import '../models/ride_details_model.dart' show RideDetails;
import '../models/ride_stop.dart';
import '../models/sos_alert_model.dart';
import '../services/api_service.dart';
import '../services/route_follower.dart';
import '../models/ride_status.dart';
import '../services/ride_background_service.dart';
import '../services/sos_service.dart';
import '../services/storage_service.dart';
import '../services/vehicle_catalog.dart';
import '../widgets/cancel_ride_sheet.dart';
import '../widgets/map_card.dart';
import '../widgets/share_trip_sheet.dart';
import '../widgets/sos_sheet.dart';
import '../widgets/trip_widgets.dart';
import 'dart:ui' as ui;

// ══════════════════════════════════════════════════════════════
// DATA MODELS  (unchanged)
// ══════════════════════════════════════════════════════════════

class _DriverInfo {
  final String name;
  final String vehicle;
  final String plate;
  final String phone;
  final double lat;
  final double lng;
  final double bearing;

  /// 0 when the ride payload carries none — and then none is shown.
  final double rating;

  const _DriverInfo({
    required this.name,
    required this.vehicle,
    required this.plate,
    this.phone = '',
    required this.lat,
    required this.lng,
    this.bearing = 0,
    this.rating = 0,
  });

  factory _DriverInfo.fromActiveRide(Map<String, dynamic> ride) {
    final driver = _asMap(ride['driverId']);
    final vehicle = _asMap(ride['vehicleId']);
    final currentLocation = _asMap(ride['currentDriverLocation']);
    final driverLocation = _asMap(driver?['location']);
    final driverCoords = driverLocation?['coordinates'];

    double fallbackCoord(int i) {
      if (driverCoords is List && driverCoords.length > i) {
        return _dbl(driverCoords[i]);
      }
      return 0.0;
    }

    return _DriverInfo(
      name: driver?['name']?.toString() ?? 'Driver',
      vehicle: vehicle?['name']?.toString() ?? '',
      plate: driver?['vehicleNumber']?.toString() ?? '',
      phone: driver?['phone']?.toString() ?? '',
      lat: _dbl(currentLocation?['lat'], fallback: fallbackCoord(1)),
      lng: _dbl(currentLocation?['lng'], fallback: fallbackCoord(0)),
      bearing: _dbl(ride['bearing']),
      rating: _dbl(driver?['rating']),
    );
  }

  bool get hasLocation => lat != 0 || lng != 0;
  LatLng get latLng => LatLng(lat, lng);
}

// ── enums, parsers, helpers — all unchanged ──────────────────

// Ride status now comes from the shared RideStatus in models/ride_status.dart —
// the local five-value copy that used to live here disagreed with home_screen
// and driver_matching_screen and dropped ACCEPTED / IN_PROGRESS / STARTED /
// DRIVER_ARRIVED into `unknown`.

enum _PickupStatus {
  onTheWay,
  arrivedAtPickup,
  pickedUp,
  unknown,
}

_PickupStatus _parsePickupStatus(String? s) {
  switch (s?.toUpperCase()) {
    case 'ON_THE_WAY':
      return _PickupStatus.onTheWay;
    case 'ARRIVED_AT_PICKUP':
      return _PickupStatus.arrivedAtPickup;
    case 'PICKED_UP':
      return _PickupStatus.pickedUp;
    default:
      return _PickupStatus.unknown;
  }
}

Map<String, dynamic>? _asMap(dynamic v) {
  if (v is Map<String, dynamic>) return v;
  if (v is Map) return Map<String, dynamic>.from(v);
  return null;
}

double _dbl(dynamic v, {double fallback = 0}) {
  if (v is num) return v.toDouble();
  return double.tryParse(v?.toString() ?? '') ?? fallback;
}

LatLng? _placeToLatLng(Map<String, dynamic>? place) {
  final loc = _asMap(place?['location']);
  final coords = loc?['coordinates'];
  if (coords is List && coords.length >= 2) {
    return LatLng(_dbl(coords[1]), _dbl(coords[0]));
  }
  return null;
}

// ══════════════════════════════════════════════════════════════
// VEHICLE ARTWORK
// ══════════════════════════════════════════════════════════════

/// The marker artworks in assets/icons, keyed by what the rider booked.
enum _VehicleKind { bike, scooty, auto, car, carBig }

const Map<_VehicleKind, String> _kVehicleAsset = {
  _VehicleKind.bike: 'assets/icons/bike.png',
  _VehicleKind.scooty: 'assets/icons/scooty.png',
  _VehicleKind.auto: 'assets/icons/auto.png',
  _VehicleKind.car: 'assets/icons/car.png',
  _VehicleKind.carBig: 'assets/icons/car_big.png',
};

/// Every artwork is a top-down view drawn nose-down, so a marker at rotation 0
/// points south. Adding this offset makes marker rotation read as a compass
/// bearing. Set it to 0 if the artwork is ever redrawn pointing north.
const double _kIconHeadingOffset = 180;

/// Longest side of the driver marker, in logical pixels. A marker keeps its
/// size at every zoom while roads shrink, so at city zoom anything much bigger
/// — this was 96 — spills over the buildings either side of the road it is
/// centred on.
const double _kIconMaxSide = 44;

String _vehicleRefId(dynamic v) {
  if (v is Map) return v['_id']?.toString() ?? '';
  return v?.toString() ?? '';
}

String _normalisedType(String? raw) =>
    (raw ?? '').toUpperCase().replaceAll(RegExp(r'[^A-Z]'), '');

/// Picks the artwork for the booked vehicle. Prefers the type/capacity the ride
/// payload carries, falls back to the cached home catalogue when `vehicleId`
/// came back unpopulated, and finally to the vehicle name.
bool _isScooty(String name) => name.toLowerCase().contains('scoot');

_VehicleKind _resolveVehicleKind({
  required String vehicleId,
  required String name,
  required String type,
  required int capacity,
}) {
  var t = _normalisedType(type);
  var seats = capacity;

  if (t.isEmpty || seats <= 0) {
    final catalog =
        VehicleCatalog.byId(vehicleId) ?? VehicleCatalog.byName(name);
    if (catalog != null) {
      if (t.isEmpty) t = _normalisedType(catalog.vehicleType);
      if (seats <= 0) seats = catalog.capacity;
    }
  }

  switch (t) {
    case 'TWOWHEELER':
      // Bike and Scooty both report as TWOWHEELER server-side —
      // only the vehicle name distinguishes them.
      return _isScooty(name) ? _VehicleKind.scooty : _VehicleKind.bike;
    case 'THREEWHEELER':
      return _VehicleKind.auto;
    case 'FOURWHEELER':
      return seats >= 5 ? _VehicleKind.carBig : _VehicleKind.car;
  }

  final n = name.toLowerCase();
  if (_isScooty(n)) return _VehicleKind.scooty;
  if (n.contains('bike') || n.contains('moto')) {
    return _VehicleKind.bike;
  }
  if (n.contains('auto') || n.contains('rick')) return _VehicleKind.auto;
  if (seats >= 5 ||
      n.contains('suv') ||
      n.contains('xl') ||
      n.contains('innova') ||
      n.contains('ertiga')) {
    return _VehicleKind.carBig;
  }
  return _VehicleKind.car;
}

// ══════════════════════════════════════════════════════════════
// SCREEN
// ══════════════════════════════════════════════════════════════

class LiveTrackingScreen extends StatefulWidget {
  const LiveTrackingScreen({super.key});

  @override
  State<LiveTrackingScreen> createState() => _LiveTrackingScreenState();
}

class _LiveTrackingScreenState extends State<LiveTrackingScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  // ── Ride data ──────────────────────────────────────────────
  String _rideId = '';
  String _otp = '';
  String _amount = '0';
  String _vehicleName = '';
  String _paymentMethod = '';

  // ── Status ─────────────────────────────────────────────────
  RideStatus _rideStatus = RideStatus.unknown;
  _PickupStatus _pickupStatus = _PickupStatus.unknown;

  // ── Locations ──────────────────────────────────────────────
  LatLng? _pickupLatLng;
  LatLng? _dropLatLng;
  String _pickupAddress = '';
  String _dropAddress = '';

  /// Pickups after the first, in the order the driver collects them. Empty
  /// for a single-pickup ride, which then runs exactly as it always has.
  List<RideStop> _extraPickups = const [];

  /// How many of [_extraPickups] the driver has already reached. The backend
  /// does not record this, so it is read off the driver's position — see
  /// [StopProgress] — and kept per ride so a restart resumes on the right leg.
  int _pickupsReached = 0;

  /// The ride [_pickupsReached] was restored for.
  String _stopsRideId = '';

  // ── Pickup wait ────────────────────────────────────────────
  /// When the driver reached the pickup — what the wait timer counts from.
  /// Null until the ride is first seen in the arrived phase.
  DateTime? _arrivedAt;

  /// The ride [_arrivedAt] belongs to.
  String _arrivedRideId = '';

  // ── Driver ─────────────────────────────────────────────────
  _DriverInfo? _driver;

  // ── Map ────────────────────────────────────────────────────
  GoogleMapController? _mapController;
  final Set<Marker> _markers = {};
  final Set<Polyline> _polylines = {};
  bool _mapReady = false;

  // ── Driver marker artwork ──────────────────────────────────
  BitmapDescriptor? _driverIcon;
  _VehicleKind? _iconKind; // kind _driverIcon was rasterised for

  // ── Route ──────────────────────────────────────────────────
  /// What is left to drive right now — driver to pickup, then driver to drop.
  /// '--' only until the first measurement comes back.
  String _eta = '--';
  String _distance = '--';

  /// The same, as a number: what "arriving now" is decided on.
  double? _metersLeft;

  /// The trip as booked, pickup to drop. Kept for the receipt, and never shown
  /// as the live ETA: writing it there on every poll is what made the header
  /// flash the whole trip's time before the driver's own came back.
  String _tripDistance = '--';
  String _tripDuration = '--';

  LatLng? _lastRawDriverPoint;
  double _driverHeading = 0;

  // ── State ──────────────────────────────────────────────────
  bool _loadingRide = true;
  bool _fetchingRide = false;
  String? _rideError;
  String? _cancelReason;

  // ── Close-out ──────────────────────────────────────────────
  bool _closingRide = false; // resolving how the ride ended
  bool _finishingRide = false; // shows the wrap-up screen while we do
  bool _navigatedAway = false; // guards against a double push to the receipt

  // ── Cancel flow ────────────────────────────────────────────
  /// The cancel sheet is up. Stops a double tap opening two of them.
  bool _cancelSheetOpen = false;

  // ── Polling ────────────────────────────────────────────────
  Timer? _pollTimer;
  static const _pollInterval = Duration(seconds: 5);

  /// Keeps the ride moving while the app is backgrounded. This screen stops its
  /// own timer on background (see [didChangeAppLifecycleState]); the Android
  /// foreground service takes the same poll over until the app is back.
  late final RideBackgroundBinding _background = RideBackgroundBinding(
    // Read synchronously at the moment of backgrounding, so: fields only.
    isRideLive: () =>
        _rideId.isNotEmpty &&
        !_rideStatus.isTerminal &&
        !_closingRide &&
        !_finishingRide,
    onEvent: _onBackgroundRideEvent,
  );

  /// When the last poll actually came back with a ride. Everything on this
  /// screen — driver marker, ETA, distance — is only as fresh as this.
  DateTime? _lastFetchOk;

  /// How stale the data has to get before the rider is told. Two poll
  /// intervals plus a margin, so a single dropped tick stays silent.
  static const _staleAfter = Duration(seconds: 12);

  Duration? get _staleness {
    final last = _lastFetchOk;
    if (last == null) return null;
    final gap = DateTime.now().difference(last);
    return gap >= _staleAfter ? gap : null;
  }

  // ── Animations ─────────────────────────────────────────────
  late AnimationController _pulseCtrl;
  late AnimationController _slideCtrl;
  late Animation<Offset> _slideAnim;

  // ══════════════════════════════════════════════════════════
  // LIFECYCLE
  // ══════════════════════════════════════════════════════════

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _background.attach();

    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
    _slideCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    // The details card rises a little as it fades in once the ride loads.
    _slideAnim = Tween<Offset>(
      begin: const Offset(0, 0.06),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _slideCtrl, curve: Curves.easeOutCubic));

    _initAsync();
  }

  // ══════════════════════════════════════════════════════════
  // DRIVER MARKER ARTWORK
  // ══════════════════════════════════════════════════════════

  /// Rasterises the artwork for [kind] at marker size, keeping its aspect ratio
  /// so tall source images aren't squashed into a square. Does nothing when the
  /// icon for that kind is already loaded, so polling never re-decodes.
  Future<void> _ensureVehicleIcon(_VehicleKind kind) async {
    if (_iconKind == kind) return;

    // Rasterise at device resolution so the marker stays sharp, then hand the
    // plugin the logical size it should occupy on screen.
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;

    BitmapDescriptor? icon;
    try {
      final ByteData data = await rootBundle.load(_kVehicleAsset[kind]!);
      final buffer =
          await ui.ImmutableBuffer.fromUint8List(data.buffer.asUint8List());
      final descriptor = await ui.ImageDescriptor.encoded(buffer);

      // Fit the longest side into the marker box; the other side follows, so
      // the tall bike/auto artwork isn't squashed into a square.
      final longest = math.max(descriptor.width, descriptor.height);
      final logicalW = _kIconMaxSide * descriptor.width / longest;
      final logicalH = _kIconMaxSide * descriptor.height / longest;

      final codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (logicalW * dpr).round()),
        targetHeight: math.max(1, (logicalH * dpr).round()),
      );
      final frame = await codec.getNextFrame();
      final pngBytes = await _pngWithBackgroundRemoved(frame.image);

      if (pngBytes != null) {
        icon = BitmapDescriptor.bytes(
          pngBytes,
          width: logicalW,
          height: logicalH,
        );
      }
    } catch (e) {
      debugPrint('Vehicle icon load failed for $kind, using default: $e');
    }

    if (!mounted) return;
    setState(() {
      // Remember the kind either way: a missing asset shouldn't make every
      // poll retry the decode. A null icon falls back to the hue marker.
      _iconKind = kind;
      _driverIcon = icon;
    });
  }

  /// Knocks out the flat white studio background that some of the source PNGs
  /// ship with, which would otherwise draw as a white box on the map.
  ///
  /// Only white pixels reachable from the image border are cleared, and only
  /// when the artwork has no alpha of its own (opaque corners) — so the two
  /// car PNGs, which are white vehicles on a transparent background, are
  /// passed through untouched.
  Future<Uint8List?> _pngWithBackgroundRemoved(ui.Image image) async {
    Future<Uint8List?> asPng() async {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      return png?.buffer.asUint8List();
    }

    final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (raw == null) return asPng();

    final w = image.width, h = image.height;
    final pixels = raw.buffer.asUint8List();

    bool opaque(int i) => pixels[i * 4 + 3] > 250;
    bool nearWhite(int i) {
      final o = i * 4;
      return pixels[o] >= 236 && pixels[o + 1] >= 236 && pixels[o + 2] >= 236;
    }

    final corners = [0, w - 1, (h - 1) * w, w * h - 1];
    if (!corners.every(opaque)) return asPng(); // already has transparency

    final visited = Uint8List(w * h);
    final stack = <int>[];

    void push(int x, int y) {
      if (x < 0 || y < 0 || x >= w || y >= h) return;
      final i = y * w + x;
      if (visited[i] != 0) return;
      visited[i] = 1;
      stack.add(i);
    }

    for (var x = 0; x < w; x++) {
      push(x, 0);
      push(x, h - 1);
    }
    for (var y = 0; y < h; y++) {
      push(0, y);
      push(w - 1, y);
    }

    while (stack.isNotEmpty) {
      final i = stack.removeLast();
      // Anything already transparent is background too — keep flooding past it.
      if (opaque(i) && !nearWhite(i)) continue; // reached the vehicle

      final o = i * 4;
      // rawRgba is premultiplied, so clear the colour along with the alpha.
      pixels[o] = 0;
      pixels[o + 1] = 0;
      pixels[o + 2] = 0;
      pixels[o + 3] = 0;

      final x = i % w, y = i ~/ w;
      push(x - 1, y);
      push(x + 1, y);
      push(x, y - 1);
      push(x, y + 1);
    }

    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      w,
      h,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    final cleaned = await completer.future;
    final png = await cleaned.toByteData(format: ui.ImageByteFormat.png);
    return png?.buffer.asUint8List();
  }

  Future<void> _initAsync() async {
    await _fetchActiveRide(initialLoad: true);
    _startPolling();
    _slideCtrl.forward();
    // An SOS raised on this ride before the app was closed is still live —
    // the SOS pill has to say so rather than offer to raise another.
    unawaited(SosService.restore(_rideId));
  }

  /// Polling every 5s while the app is in the background burns battery and data
  /// for a map nobody is looking at, and the rider comes back to whatever the
  /// last tick left behind. Pause on background, refresh immediately on return.
  ///
  /// `inactive` is deliberately not treated as backgrounded — it fires
  /// transiently for things like the notification shade, and stopping on it
  /// would churn the timer.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Hand the ride to the foreground service on the way out and take it back
    // on the way in. This goes first, and without an await in front of it:
    // anything asynchronous here would push the service start past the window
    // in which Android still treats the app as foregrounded, and the start
    // would be refused.
    _background.handleLifecycle(state);

    if (state == AppLifecycleState.resumed) {
      // A ride that has ended has already torn the map down; restarting the
      // timer for it would fight the close-out path.
      if (_closingRide || _finishingRide || _rideStatus.isTerminal) return;
      _startPolling();
      _fetchActiveRide();
    } else if (state != AppLifecycleState.inactive) {
      _stopPolling();
    }
  }

  /// A ride update observed by the background service.
  ///
  /// Nothing here navigates. The service can tell that a ride reached a
  /// terminal status, but working out *how* it ended — receipt and rating, or
  /// the cancellation notice — is [_closeOutRide]'s job, and that needs the
  /// navigator. So a terminal event just releases the service and lets the
  /// poll that runs on resume take the screen through its normal close-out.
  void _onBackgroundRideEvent(RideBackgroundEvent event) {
    if (!mounted) return;

    switch (event.type) {
      case RideBackgroundEventType.ended:
        unawaited(_background.end());

      case RideBackgroundEventType.error:
        // Session expired, or the link stayed down long enough for the service
        // to give up. Either way the screen recovers on resume: a 401 sends the
        // rider to login through ApiResponseHandler, and a network failure is
        // just the next poll.
        debugPrint(
            '[LiveTracking] background service stopped: ${event.rideId}');

      case RideBackgroundEventType.update:
      case RideBackgroundEventType.unknown:
        // Only meaningful while the app is away — once it is back, this
        // screen's own 5s poll is fresher than anything the service reports.
        // Recording the time keeps the staleness banner honest across a
        // background stretch instead of showing "3 minutes ago" for data the
        // service was in fact keeping current.
        //
        // Only ever forward. On resume the stored snapshot is drained at the
        // same moment the screen runs its own fetch, and the snapshot is by
        // definition the older of the two — letting it win would drag the
        // timestamp backwards and flash a staleness banner over fresh data.
        if (event.status != RideStatus.unknown) {
          final seenAt = event.observedAt ?? DateTime.now();
          final last = _lastFetchOk;
          if (last == null || seenAt.isAfter(last)) _lastFetchOk = seenAt;
        }

        // The driver may have reached a later pickup while the app was away,
        // and by now be well past it — nothing this screen polls afterwards
        // would show that, so take the service's word for it.
        if (event.pickupsReached > 0) {
          if (event.rideId == _rideId) {
            _recordPickupsReached(event.pickupsReached);
          } else {
            unawaited(StorageService.savePickupsReached(
              event.rideId,
              event.pickupsReached,
            ));
          }
        }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _background.dispose();
    _pollTimer?.cancel();
    _mapController?.dispose();
    _pulseCtrl.dispose();
    _slideCtrl.dispose();
    super.dispose();
  }

  // ══════════════════════════════════════════════════════════
  // POLLING
  // ══════════════════════════════════════════════════════════

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(_pollInterval, (_) => _fetchActiveRide());
  }

  void _stopPolling() => _pollTimer?.cancel();

  // ══════════════════════════════════════════════════════════
  // FETCH ACTIVE RIDE
  // ══════════════════════════════════════════════════════════

  Future<void> _fetchActiveRide({bool initialLoad = false}) async {
    if (_fetchingRide || _closingRide) return;
    _fetchingRide = true;
    try {
      final token = await StorageService.getToken();
      if (token == null || token.isEmpty) {
        if (mounted) {
          setState(() {
            _loadingRide = false;
            _rideError = 'Please login again.';
          });
        }
        return;
      }

      // Shorter than the 5s poll interval, per activeRide's own contract, so a
      // stalled request cannot outlive its tick. The _fetchingRide guard above
      // already stops attempts overlapping; this bounds how stale the driver
      // marker can get before a fresh attempt is allowed to start.
      final response = await ApiService.activeRide(
        token,
        timeout: const Duration(seconds: 4),
      );
      final ride = _extractRideData(response);

      if (!mounted) return;

      if (ride == null) {
        // The ride left the active set. When we were already tracking one, the
        // driver almost certainly just ended it — showing "no active ride"
        // here reads as a bug, so go find out how it actually finished.
        if (_rideId.isNotEmpty) {
          await _closeOutRide(token);
        } else {
          setState(() {
            _loadingRide = false;
            _rideError = response['message']?.toString().isNotEmpty == true
                ? response['message'].toString()
                : 'No active ride found.';
          });
        }
        return;
      }

      _lastFetchOk = DateTime.now();
      await _applyRide(ride);
    } catch (e) {
      // A poll that fails mid-ride is a network blip, not the end of the ride:
      // keep the last good screen up and let the next tick recover.
      if (mounted && initialLoad && _rideId.isEmpty) {
        setState(() {
          _loadingRide = false;
          _rideError = 'Unable to fetch ride. Retrying...';
        });
      } else if (mounted) {
        // Nothing to update, but rebuild so the staleness indicator re-reads
        // the clock. Each failed tick refreshes its "Xs ago".
        setState(() {});
      }
    } finally {
      _fetchingRide = false;
    }
  }

  // ══════════════════════════════════════════════════════════
  // RIDE CLOSE-OUT  (driver ended / cancelled the ride)
  // ══════════════════════════════════════════════════════════

  /// Works out how a ride that vanished from the active list actually ended and
  /// sends the rider to the right place: the receipt + rating flow when it was
  /// completed, the cancelled screen when it was called off.
  ///
  /// Falls back to the last phase we saw if the lookup itself fails, so the
  /// rider is never stranded on a stale tracking map.
  Future<void> _closeOutRide(String token) async {
    if (_closingRide) return;
    _closingRide = true;
    _stopPolling();
    // Whichever way this resolves, there is nothing left for a background
    // service to watch. Released here rather than in each branch below so the
    // "false alarm, ride is still live" path re-arms from _applyRide instead of
    // having to remember to.
    unawaited(_background.end());

    if (mounted) setState(() => _finishingRide = true);

    Map<String, dynamic>? finalRide;
    try {
      final res = await ApiService.rideDetails(token: token, rideId: _rideId);
      if (res['success'] == true) finalRide = _asMap(res['data']);
    } catch (e) {
      debugPrint('Ride close-out lookup failed: $e');
    }

    // A 401 anywhere in here already sent the rider to the login screen.
    if (!mounted || AuthService.isLoggingOut) return;

    final settled = finalRide;
    final status = RideStatus.parse(settled?['status']?.toString());

    switch (status) {
      case RideStatus.completed:
        _navigateToCompleted(settled);
        return;

      case RideStatus.cancelled:
        _showRideCancelled(
          settled?['cancellationReason']?.toString() ??
              'This ride was cancelled.',
        );
        return;

      // Every non-terminal status, including one this build does not
      // recognise. If the ride record came back at all then the ride has not
      // ended — only COMPLETED and CANCELLED end it — so resume rather than
      // guessing. Treating an unrecognised status as "finished" is what showed
      // riders a cancelled screen part-way through a running trip.
      case RideStatus.searching:
      case RideStatus.driverAssigned:
      case RideStatus.driverArrived:
      case RideStatus.ongoing:
      case RideStatus.unknown:
        if (settled != null) {
          // False alarm — the ride is still live, the active list hiccuped.
          setState(() => _finishingRide = false);
          _closingRide = false;
          await _applyRide(settled);
          _startPolling();
          return;
        }
        break;
    }

    // Couldn't reach the ride record. Trust the last phase we saw: a ride that
    // had already started is far more likely finished than cancelled.
    if (_isPickedUp) {
      _navigateToCompleted(settled);
    } else {
      _showRideCancelled('This ride is no longer active.');
    }
  }

  /// Switches the screen over to the cancelled state and tears down the map.
  void _showRideCancelled(String reason) {
    setState(() {
      _finishingRide = false;
      _rideStatus = RideStatus.cancelled;
      _cancelReason = reason;
      _markers.clear();
      _polylines.clear();
      _follower.reset();
    });
    _closingRide = false;
  }

  Map<String, dynamic>? _extractRideData(Map<String, dynamic> response) {
    final data = response['data'];
    if (data is List && data.isNotEmpty) return _asMap(data.first);
    if (data is Map) return _asMap(data);
    return null;
  }

  // ══════════════════════════════════════════════════════════
  // APPLY RIDE DATA  (unchanged)
  // ══════════════════════════════════════════════════════════

  Future<void> _applyRide(Map<String, dynamic> ride) async {
    final pickup = _asMap(ride['pickup']);
    final drop = _asMap(ride['drop']);
    final vehicle = _asMap(ride['vehicleId']);
    final driver = _DriverInfo.fromActiveRide(ride);
    final status = RideStatus.parse(ride['status']?.toString());
    final pickupStatus = _parsePickupStatus(ride['pickupStatus']?.toString());
    final rideId = ride['_id']?.toString() ?? '';
    // The first entry is the pickup itself.
    final extraPickups =
        RideStop.listFrom(ride['pickupPoints']).skip(1).toList();

    // Once per ride: how far through its pickups it had got before this
    // screen (or the app) last went away.
    if (rideId.isNotEmpty && rideId != _stopsRideId) {
      _stopsRideId = rideId;
      final restored = await StorageService.getPickupsReached(rideId);
      if (!mounted) return;
      _pickupsReached = restored;
    }

    setState(() {
      _rideId = rideId;
      _otp = ride['otp']?.toString() ?? '';
      _amount = (ride['finalFare'] ?? ride['estimatedFare'] ?? 0).toString();
      _vehicleName = vehicle?['name']?.toString() ?? '';
      _paymentMethod = ride['paymentMethod']?.toString().trim() ?? '';
      _pickupLatLng = _placeToLatLng(pickup);
      _dropLatLng = _placeToLatLng(drop);
      _extraPickups = extraPickups;
      _pickupAddress = pickup?['address']?.toString() ?? _pickupAddress;
      _dropAddress = drop?['address']?.toString() ?? _dropAddress;
      _tripDistance = _fmtDist(ride['distance']);
      _tripDuration = _fmtDur(ride['duration']);
      _driver = driver;
      _rideStatus = status;
      _pickupStatus = pickupStatus;
      _cancelReason = ride['cancellationReason']?.toString();
      _loadingRide = false;
      _rideError = null;
    });

    switch (status) {
      case RideStatus.cancelled:
        _stopPolling();
        unawaited(_background.end());
        setState(() {
          _markers.clear();
          _polylines.clear();
          _follower.reset();
        });
        return;
      case RideStatus.completed:
        _stopPolling();
        unawaited(_background.end());
        if (mounted) {
          setState(() => _finishingRide = true);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _navigateToCompleted(ride);
          });
        }
        return;
      default:
        break;
    }

    // Before arming, so the service starts from the leg this screen shows.
    _advanceStops(driver);
    unawaited(_syncArrival(ride));

    // Arm the background service now, in the foreground, with the ride id this
    // poll just confirmed. Deliberately here and not in the lifecycle handler:
    // arming reads the auth token asynchronously, and doing that at
    // backgrounding time is what gets an Android 12+ foreground start refused.
    // Re-arming for the same ride is a no-op, so running it every tick is fine.
    unawaited(_background.armFor(_rideId, pickupsReached: _pickupsReached));

    if (_pickupAddress.isEmpty && _pickupLatLng != null) {
      _reverseGeocode(_pickupLatLng!, isPickup: true);
    }
    if (_dropAddress.isEmpty && _dropLatLng != null) {
      _reverseGeocode(_dropLatLng!, isPickup: false);
    }

    // Marker artwork follows the booked vehicle, not a fixed car image.
    await _ensureVehicleIcon(_resolveVehicleKind(
      vehicleId: _vehicleRefId(ride['vehicleId']),
      name: _vehicleName,
      type: (vehicle?['vehicleType'] ?? ride['vehicleType'])?.toString() ?? '',
      capacity: (vehicle?['capacity'] as num?)?.toInt() ?? 0,
    ));

    if (driver.hasLocation) await _updateMapForPhase(driver);
  }

  // ══════════════════════════════════════════════════════════
  // MAP UPDATE — keeps the vehicle on the road
  // ══════════════════════════════════════════════════════════

  /// Keeps the car on the road and measures what is left of the leg.
  final RouteFollower _follower = RouteFollower();

  /// The stop the current leg ends at. When it changes — the rider was picked
  /// up — the old leg's numbers are cleared rather than shown on the way out.
  LatLng? _legDestination;

  /// What the camera frames, and what the recenter button returns to.
  List<LatLng> _cameraFocus = const [];

  Future<void> _updateMapForPhase(_DriverInfo driver) async {
    final raw = driver.latLng;
    // ONGOING / IN_PROGRESS / STARTED all resolve to isUnderway, so a trip that
    // the backend reports with any of those spellings routes onward. Note
    // driverArrived is NOT underway: the driver is at the pickup point but the
    // rider has not boarded, so the route still points at pickup.
    final bool isPickedUp =
        _pickupStatus == _PickupStatus.pickedUp || _rideStatus.isUnderway;
    // With more than one pickup, the leg after the first runs to the next
    // pickup still to collect; only after the last does it run to the drop.
    final nextPickup = _nextExtraPickup;

    final LatLng destination;
    if (nextPickup != null) {
      destination = LatLng(nextPickup.lat, nextPickup.lng);
    } else if (isPickedUp && _dropLatLng != null) {
      destination = _dropLatLng!;
    } else if (_pickupLatLng != null) {
      destination = _pickupLatLng!;
    } else {
      return;
    }

    if (_legDestination != destination) {
      _legDestination = destination;
      _metersLeft = null;
      _distance = '--';
      _eta = '--';
    }

    final progress = await _follower.update(raw, destination);
    if (!mounted || _legDestination != destination) return;

    if (progress.heading != null) {
      // The way the road runs just ahead of the car.
      _driverHeading = progress.heading!;
    } else if (!progress.onRoad &&
        _lastRawDriverPoint != null &&
        RouteGeometry.distanceMeters(_lastRawDriverPoint!, raw) >= 5) {
      // No road to read: the direction they actually moved.
      _driverHeading = RouteGeometry.bearing(_lastRawDriverPoint!, raw);
    } else if (!progress.onRoad && driver.bearing != 0) {
      _driverHeading = driver.bearing;
    }
    // Otherwise keep the last heading — a stationary vehicle shouldn't spin.
    _lastRawDriverPoint = raw;

    final carAt = progress.position;

    _metersLeft = progress.metersLeft;
    // Without a road route the distance is as the crow flies, and says so.
    _distance = progress.onRoad
        ? formatDistance(progress.metersLeft)
        : '~${formatDistance(progress.metersLeft)}';
    _eta = progress.secondsLeft == null
        ? '--'
        : formatDuration(progress.secondsLeft!);

    final Polyline? line;
    if (progress.ahead != null) {
      // Only the road still ahead, starting exactly under the car.
      line = Polyline(
        polylineId: const PolylineId('route'),
        points: progress.ahead!,
        color: AppColors.brandPrimary,
        width: 5,
        jointType: JointType.round,
        startCap: Cap.roundCap,
        endCap: Cap.roundCap,
      );
    } else if (!progress.arriving) {
      // No road geometry to follow: a straight hop, dashed so it never reads
      // as the way the driver will actually go.
      line = Polyline(
        polylineId: const PolylineId('fallback'),
        points: [carAt, destination],
        color: AppColors.brandPrimary,
        width: 4,
        patterns: [PatternItem.dash(20), PatternItem.gap(10)],
      );
    } else {
      // Already there — nothing to draw between the car and the stop.
      line = null;
    }

    final newMarkers = <Marker>{
      Marker(
        markerId: const MarkerId('driver'),
        position: carAt,
        rotation: (_driverHeading + _kIconHeadingOffset) % 360,
        anchor: const Offset(0.5, 0.5),
        flat: true,
        zIndexInt: 3,
        icon: _driverIcon ??
            BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
        infoWindow: InfoWindow(title: driver.name),
      ),
      // Only the stop the driver is heading for: pickup until the rider is
      // aboard, then any further pickup, then the drop.
      if (!isPickedUp)
        Marker(
          markerId: const MarkerId('pickup'),
          position: destination,
          zIndexInt: 2,
          icon:
              BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
          infoWindow: InfoWindow(
            title: _extraPickups.isEmpty ? 'Pickup' : 'Pickup 1',
            snippet: _pickupAddress,
          ),
        )
      else if (nextPickup != null)
        Marker(
          markerId: MarkerId('pickup${_pickupsReached + 2}'),
          position: destination,
          zIndexInt: 2,
          icon:
              BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
          infoWindow: InfoWindow(
            title: 'Pickup ${_pickupsReached + 2}',
            snippet: nextPickup.address,
          ),
        )
      else
        Marker(
          markerId: const MarkerId('drop'),
          position: destination,
          zIndexInt: 2,
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
          infoWindow: InfoWindow(title: 'Drop', snippet: _dropAddress),
        ),
    };

    setState(() {
      _markers
        ..clear()
        ..addAll(newMarkers);
      _polylines.clear();
      if (line != null) _polylines.add(line);
      // Camera: only the two points that matter right now — the car and
      // where it is heading.
      _cameraFocus = [carAt, destination];
    });

    if (_mapReady) _fitBounds(_cameraFocus);
  }

  // ══════════════════════════════════════════════════════════
  // HELPERS  (unchanged + new)
  // ══════════════════════════════════════════════════════════

  String _fmtDist(dynamic v) {
    final d = _dbl(v);
    return d <= 0 ? '--' : '${d.toStringAsFixed(1)} km';
  }

  String _fmtDur(dynamic v) {
    final d = _dbl(v);
    return d <= 0 ? '--' : '${d.ceil()} min';
  }

  Future<void> _reverseGeocode(LatLng pos, {required bool isPickup}) async {
    try {
      final url = Uri.parse(
        'https://maps.googleapis.com/maps/api/geocode/json'
        '?latlng=${pos.latitude},${pos.longitude}'
        '&key=${Env.googleMapsKey}',
      );
      final res = await http.get(url);
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        final results = body['results'] as List?;
        if (results != null && results.isNotEmpty) {
          final addr = results.first['formatted_address']?.toString() ?? '';
          if (mounted && addr.isNotEmpty) {
            setState(() {
              if (isPickup) {
                _pickupAddress = addr;
              } else {
                _dropAddress = addr;
              }
            });
          }
        }
      }
    } catch (e) {
      debugPrint('Reverse geocode for ride addresses failed: $e');
    }
  }

  void _fitBounds(List<LatLng> points) {
    if (!_mapReady || _mapController == null || points.isEmpty) return;
    double minLat = points.first.latitude, maxLat = points.first.latitude;
    double minLng = points.first.longitude, maxLng = points.first.longitude;
    for (final p in points) {
      minLat = math.min(minLat, p.latitude);
      maxLat = math.max(maxLat, p.latitude);
      minLng = math.min(minLng, p.longitude);
      maxLng = math.max(maxLng, p.longitude);
    }

    // The car waiting at the pickup is two points on top of each other, which
    // would fit to the map's maximum zoom. Hold a street-level view instead.
    final southwest = LatLng(minLat, minLng);
    final northeast = LatLng(maxLat, maxLng);
    if (RouteGeometry.distanceMeters(southwest, northeast) < 150) {
      _mapController!.animateCamera(
        CameraUpdate.newLatLngZoom(
          LatLng((minLat + maxLat) / 2, (minLng + maxLng) / 2),
          17,
        ),
      );
      return;
    }

    _mapController!.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLat, minLng),
          northeast: LatLng(maxLat, maxLng),
        ),
        // Sized for the map card, not a full screen — 80 left a card-sized
        // map almost nothing to draw the route in.
        48,
      ),
    );
  }

  /// Hands the receipt screen everything it needs to render the trip and file
  /// a rating. [finalRide] is the settled ride record when we have it; without
  /// it we fall back to the last state the tracking screen was showing.
  void _navigateToCompleted([Map<String, dynamic>? finalRide]) {
    if (_navigatedAway) return;
    _navigatedAway = true;

    final driver = _asMap(finalRide?['driverId']);
    final fare = finalRide?['finalFare'] ??
        finalRide?['estimatedFare'] ??
        _amount; // last fare the rider saw
    // Whether the settled record already carries the rider's review, so the
    // receipt does not ask for one again. The receipt re-checks with the
    // server when this is not known.
    final record = finalRide == null ? null : RideDetails.fromJson(finalRide);

    Navigator.pushReplacementNamed(
      context,
      '/ride-completed',
      arguments: {
        'rideId': _rideId,
        'amount': fare.toString(),
        'pickup': _pickupAddress,
        'morePickups': [for (final p in _extraPickups) p.address],
        'drop': _dropAddress,
        'distance':
            finalRide != null ? _fmtDist(finalRide['distance']) : _tripDistance,
        'duration':
            finalRide != null ? _fmtDur(finalRide['duration']) : _tripDuration,
        'payment': finalRide?['paymentMethod']?.toString() ?? 'Cash',
        'driverName': _driver?.name ?? 'Your Driver',
        'driverRating': driver?['rating']?.toString() ??
            (_driver != null && _driver!.rating > 0
                ? _driver!.rating.toString()
                : '—'),
        'vehicleNumber': _driver?.plate ?? '',
        'vehicle':
            _vehicleName.isNotEmpty ? _vehicleName : (_driver?.vehicle ?? ''),
        'reviewed': record?.hasReviewed ?? false,
        'userRating': record?.userRating,
        'userReview': record?.userReview ?? '',
      },
    );
  }

  // ══════════════════════════════════════════════════════════
  // ── NEW: CALL DRIVER via url_launcher ─────────────────────
  // ══════════════════════════════════════════════════════════

  /// Dials the driver's phone number using the tel: URI scheme.
  /// Falls back gracefully with a SnackBar if the number is unavailable
  /// or the device cannot handle the intent.
  Future<void> _callDriver() async {
    final phone = _driver?.phone ?? '';

    // Guard: no phone number stored
    if (phone.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Driver's phone number is not available."),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // Sanitise: strip spaces / dashes so the dialer gets a clean number
    final sanitised = phone.replaceAll(RegExp(r'[\s\-()]'), '');
    final uri = Uri(scheme: 'tel', path: sanitised);

    // canLaunchUrl checks whether ANY app can handle the intent
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri); // opens native dialer
    } else {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Cannot place call to $sanitised.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  // ══════════════════════════════════════════════════════════
  // SOS
  // ══════════════════════════════════════════════════════════

  void _showSOSSheet() {
    // Once aboard, the driver's live position is the rider's too — the best
    // stand-in if the phone can't get a fix of its own.
    final onBoard = _isPickedUp && _driver?.hasLocation == true;

    showSosSheet(
      context,
      SosTripInfo(
        rideId: _rideId,
        pickup: _pickupAddress,
        drop: _dropAddress,
        driverName: _driver?.name ?? '',
        driverPlate: _driver?.plate ?? '',
        rideActive: _rideId.isNotEmpty && !_rideStatus.isTerminal,
        fallbackLat: onBoard ? _driver!.lat : null,
        fallbackLng: onBoard ? _driver!.lng : null,
      ),
    );
  }

  /// The alert raised on this ride, if there is one.
  SosAlert? _activeSosFor(SosAlert? alert) =>
      alert != null && _rideId.isNotEmpty && alert.rideId == _rideId
          ? alert
          : null;

  // ══════════════════════════════════════════════════════════
  // SHARE TRIP
  // ══════════════════════════════════════════════════════════

  void _shareTrip() => showShareTripSheet(context, rideId: _rideId);

  // ══════════════════════════════════════════════════════════
  // PHASE HELPERS  (unchanged)
  // ══════════════════════════════════════════════════════════

  bool get _isPickedUp =>
      _pickupStatus == _PickupStatus.pickedUp || _rideStatus.isUnderway;

  /// The pickup the car is heading to after the first, once the trip is under
  /// way. Null on a single-pickup ride, before the first pickup, and once
  /// every pickup has been reached.
  RideStop? get _nextExtraPickup =>
      _isPickedUp && _pickupsReached < _extraPickups.length
          ? _extraPickups[_pickupsReached]
          : null;

  /// "pickup 2" for the first pickup after the first.
  String get _nextPickupName => 'pickup ${_pickupsReached + 2}';

  /// Moves on past any extra pickup the driver has now reached. See
  /// [StopProgress] for why this is inferred rather than read.
  void _advanceStops(_DriverInfo driver) {
    final first = _pickupLatLng;
    if (!_isPickedUp || !driver.hasLocation || first == null) return;
    if (_pickupsReached >= _extraPickups.length) return;

    _recordPickupsReached(StopProgress.advance(
      reached: _pickupsReached,
      first: first,
      extras: [for (final p in _extraPickups) LatLng(p.lat, p.lng)],
      driver: driver.latLng,
    ));
  }

  /// Only ever forward — whether the count came from this screen or from the
  /// background service.
  void _recordPickupsReached(int count) {
    if (count <= _pickupsReached) return;
    setState(() => _pickupsReached = count);
    unawaited(StorageService.savePickupsReached(_rideId, count));
  }

  /// Pins down when the driver reached the pickup, once per ride, the first
  /// time the ride is seen waiting there.
  ///
  /// The ride's own arrival time wins when it carries one. Otherwise it is the
  /// first time this device saw the arrival, stored per ride so leaving and
  /// reopening the screen does not hand the rider a fresh 3 free minutes.
  Future<void> _syncArrival(Map<String, dynamic> ride) async {
    if (!_isWaitingForRider || _rideId.isEmpty) return;
    if (_arrivedRideId == _rideId) return;

    final rideId = _rideId;
    _arrivedRideId = rideId;

    final fromRide = _arrivalTimeFrom(ride);
    final stored =
        fromRide == null ? await StorageService.getDriverArrivedAt(rideId) : null;
    if (!mounted || _arrivedRideId != rideId) return;

    final at = fromRide ?? stored ?? DateTime.now();
    if (fromRide == null && stored == null) {
      unawaited(StorageService.saveDriverArrivedAt(rideId, at));
    }
    setState(() => _arrivedAt = at);
  }

  /// When the ride says the driver reached the pickup, if it says. Never later
  /// than now: a device clock running behind the server's would otherwise hold
  /// the countdown at 3:00.
  DateTime? _arrivalTimeFrom(Map<String, dynamic> ride) {
    for (final key in const ['driverArrivedAt', 'arrivedAt', 'pickupArrivedAt']) {
      final at = DateTime.tryParse(ride[key]?.toString() ?? '')?.toLocal();
      if (at == null) continue;
      final now = DateTime.now();
      return at.isAfter(now) ? now : at;
    }
    return null;
  }

  /// The driver is at the pickup and the rider is not aboard yet — the stretch
  /// the wait timer covers.
  bool get _isWaitingForRider => _isDriverArrived && !_isPickedUp;

  bool get _isCancelled => _rideStatus == RideStatus.cancelled;

  /// Arrival reaches us on either field: `pickupStatus: ARRIVED_AT_PICKUP` or
  /// `status: DRIVER_ARRIVED`. Reading only the first meant an arrival signalled
  /// on `status` never showed the rider the OTP panel.
  bool get _isDriverArrived =>
      _pickupStatus == _PickupStatus.arrivedAtPickup ||
      _rideStatus == RideStatus.driverArrived;

  /// The map chip. Agrees with the header underneath it: once the car is at
  /// the pickup it says so, even before the driver has marked themselves
  /// arrived.
  String get _phaseTitle {
    if (_isPickedUp) return 'Ride in Progress';
    if (_isDriverArrived) return 'Driver Arrived';
    if (_metersLeft != null && _metersLeft! < 50) return 'Driver is arriving';
    return 'Driver is on the way';
  }

  // String get _phaseSubtitle {
  //   if (_isPickedUp) return 'Heading to your destination';
  //   if (_isDriverArrived) return 'Share OTP with driver to start ride';
  //   return 'Your driver is coming to pick you up';
  // }

  /// The dot on the map's status chip. Brand blue rather than navy for the
  /// trip itself: navy vanishes on the dark theme's chip.
  Color get _phaseColor {
    if (_isPickedUp) return AppColors.brandBlue;
    if (_isDriverArrived) return AppColors.amber;
    return AppColors.green;
  }

  // ══════════════════════════════════════════════════════════
  // BUILD
  // ══════════════════════════════════════════════════════════

  /// Navy all but disappears on the dark theme's surfaces, so anything drawn
  /// in the brand colour on a card switches to the brand blue there.
  Color get _brandInk =>
      context.isDarkMode ? AppColors.brandBlue : AppColors.brandPrimary;

  @override
  Widget build(BuildContext context) {
    if (_isCancelled) return _buildCancelledScreen(context);
    if (_finishingRide) return _buildFinishingScreen(context);
    if (_loadingRide) return _buildLoadingScreen(context);
    if (_rideError != null) return _buildErrorScreen(context);

    return Scaffold(
      backgroundColor: context.screenBackground,
      appBar: _buildAppBar(),
      body: RefreshIndicator(
        onRefresh: _fetchActiveRide,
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
            _buildMapCard(),
            const SizedBox(height: 16),
            FadeTransition(
              opacity: _slideCtrl,
              child: SlideTransition(
                position: _slideAnim,
                child: _buildDetailsCard(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    return AppBar(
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
      title: const Text(
        'Your Ride',
        style: TextStyle(
          fontSize: 19,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.4,
          color: AppColors.white,
        ),
      ),
      // SOS lives on the map card, where it is always in reach.
      actions: [
        IconButton(
          tooltip: 'Share trip',
          onPressed: _shareTrip,
          icon: const Icon(
            Icons.share_rounded,
            color: AppColors.white,
            size: 21,
          ),
        ),
        const SizedBox(width: 4),
      ],
    );
  }

  /// Tells the rider the map has stopped updating. Without this, a driver
  /// marker frozen by a dead connection looks exactly like a driver who has
  /// stopped moving.
  Widget _buildStaleNotice(Duration staleness) {
    final seconds = staleness.inSeconds;
    final label = seconds < 60
        ? 'Reconnecting — last updated ${seconds}s ago'
        : 'Reconnecting — last updated ${staleness.inMinutes} min ago';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.amberSoft,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.amber.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(AppColors.amber),
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.amber,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════════════
  // CANCELLED SCREEN  (unchanged)
  // ══════════════════════════════════════════════════════════

  Widget _buildCancelledScreen(BuildContext context) {
    return Scaffold(
      backgroundColor: context.screenBackground,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 120,
                  height: 120,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.error.withValues(alpha: 0.10),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.error.withValues(alpha: 0.15),
                        blurRadius: 30,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.cancel_rounded,
                    color: AppColors.error,
                    size: 64,
                  ),
                ),
                const SizedBox(height: 28),
                Text(
                  'Ride Cancelled',
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w900,
                    color: context.textPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  _cancelReason?.isNotEmpty == true
                      ? CancelReason.describe(_cancelReason!)
                      : 'This ride has been cancelled.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: context.textMuted,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: context.screenSurfaceAlt,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: context.screenBorder),
                  ),
                  child: Text(
                    'Ride ID: $_rideId',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: context.textMuted,
                    ),
                  ),
                ),
                const SizedBox(height: 36),
                SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    onPressed: () {
                      Navigator.pushNamedAndRemoveUntil(
                        context,
                        '/home',
                        (route) => false,
                      );
                    },
                    icon: const Icon(Icons.home_rounded),
                    label: const Text(
                      'Back to Home',
                      style:
                          TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: () => _showSOSSheet(), // ── opens SOS/support
                  child: const Text(
                    'Need Help?',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════
  // LOADING & ERROR  (unchanged)
  // ══════════════════════════════════════════════════════════

  /// Shown for the moment between the driver ending the ride and the receipt
  /// opening, so the rider never sees an error where their trip used to be.
  Widget _buildFinishingScreen(BuildContext context) {
    return Scaffold(
      backgroundColor: context.screenBackground,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.green.withValues(alpha: 0.10),
              ),
              child: const Icon(
                Icons.check_circle_rounded,
                color: AppColors.green,
                size: 52,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'Ride Ended',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                color: context.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Wrapping up your trip…',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: context.textMuted,
              ),
            ),
            const SizedBox(height: 24),
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingScreen(BuildContext context) {
    return Scaffold(
      backgroundColor: context.screenBackground,
      body: const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 20),
            Text(
              'Finding your ride...',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorScreen(BuildContext context) {
    return Scaffold(
      backgroundColor: context.screenBackground,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.error_outline_rounded,
                  size: 64, color: context.textMuted),
              const SizedBox(height: 16),
              Text(
                _rideError ?? 'Something went wrong',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: context.textMuted,
                ),
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: () {
                  setState(() {
                    _loadingRide = true;
                    _rideError = null;
                  });
                  _fetchActiveRide(initialLoad: true);
                },
                child: const Text('Retry'),
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Go Back'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════
  // MAP CARD
  // ══════════════════════════════════════════════════════════

  Widget _buildMapCard() {
    final staleness = _staleness;

    return MapCard(
      height: MapCard.heightFor(context),
      map: _buildMap(),
      // Phase, and — only once the data is old enough to mislead — the
      // staleness notice underneath it.
      topLeft: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MapStatusChip(label: _phaseTitle, color: _phaseColor),
          if (staleness != null) ...[
            const SizedBox(height: 8),
            _buildStaleNotice(staleness),
          ],
        ],
      ),
      topRight: _buildSosButton(),
      bottomRight: _mapReady
          ? MapRoundButton(
              icon: Icons.my_location_rounded,
              tooltip: 'Recenter map',
              // The car and where it is heading — not the route line, which
              // is gone once the car has arrived.
              onTap: () => _fitBounds(_cameraFocus),
            )
          : null,
    );
  }

  Widget _buildMap() {
    final target = _pickupLatLng ?? const LatLng(17.3850, 78.4867);
    return GoogleMap(
      initialCameraPosition: CameraPosition(target: target, zoom: 14),
      myLocationButtonEnabled: false,
      myLocationEnabled: false,
      zoomControlsEnabled: false,
      mapToolbarEnabled: false,
      compassEnabled: false,
      markers: _markers,
      polylines: _polylines,
      gestureRecognizers: MapCard.gestures,
      padding: MapCard.mapPadding,
      onMapCreated: (c) {
        _mapController = c;
        // setState, not a bare assignment: the recenter button waits on this.
        if (mounted) setState(() => _mapReady = true);
        if (_driver != null) _updateMapForPhase(_driver!);
      },
    );
  }

  /// SOS, floating on the map: where riders of every ride-hailing app look
  /// for it, and in reach without scrolling. A tap only opens the emergency
  /// sheet — the alert itself needs a hold and a countdown there. While an
  /// alert is live the button glows and says so.
  Widget _buildSosButton() {
    return ValueListenableBuilder<SosAlert?>(
      valueListenable: SosService.active,
      builder: (context, alert, _) {
        final active = _activeSosFor(alert) != null;
        final face = Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              'SOS',
              style: TextStyle(
                color: AppColors.white,
                fontSize: 15,
                height: 1,
                fontWeight: FontWeight.w900,
                letterSpacing: 1,
              ),
            ),
            if (active) ...[
              const SizedBox(height: 2),
              const Text(
                'ACTIVE',
                style: TextStyle(
                  color: AppColors.white,
                  fontSize: 7.5,
                  height: 1,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.6,
                ),
              ),
            ],
          ],
        );

        return Semantics(
          button: true,
          label: active
              ? 'SOS active. Open emergency options'
              : 'SOS. Open emergency options',
          excludeSemantics: true,
          child: GestureDetector(
            onTap: _showSOSSheet,
            child: active
                ? AnimatedBuilder(
                    animation: _pulseCtrl,
                    builder: (context, child) =>
                        _sosCircle(glow: _pulseCtrl.value, child: child!),
                    child: face,
                  )
                : _sosCircle(glow: 0, child: face),
          ),
        );
      },
    );
  }

  Widget _sosCircle({required double glow, required Widget child}) {
    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppColors.error,
        border: Border.all(color: AppColors.white, width: 3),
        boxShadow: [
          BoxShadow(
            color: AppColors.error.withValues(alpha: 0.35 + 0.3 * glow),
            blurRadius: 12 + 12 * glow,
            spreadRadius: 5 * glow,
            offset: Offset(0, 2 * (1 - glow)),
          ),
        ],
      ),
      child: child,
    );
  }

  // ══════════════════════════════════════════════════════════
  // DETAILS CARD
  // ══════════════════════════════════════════════════════════

  Widget _buildDetailsCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: context.screenBorder),
        boxShadow: context.screenShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildStatusHeader(),
          if (_isWaitingForRider &&
              _arrivedAt != null &&
              _arrivedRideId == _rideId) ...[
            const SizedBox(height: 14),
            _WaitTimerCard(arrivedAt: _arrivedAt!),
          ],
          _sectionDivider(),
          _buildDriverRow(),
          const SizedBox(height: 14),
          _buildStatsRow(),
          _sectionDivider(),
          _buildRouteInfo(),
          const SizedBox(height: 16),
          _buildSafetyBanner(),
          if (!_isPickedUp) ...[
            const SizedBox(height: 12),
            _buildCancelButton(),
          ],
        ],
      ),
    );
  }

  Widget _sectionDivider() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Divider(height: 1, thickness: 1, color: context.screenBorder),
    );
  }

  // ── Status: what is happening now, and the OTP beside it ─────────

  Widget _buildStatusHeader() {
    final hasEta = _eta.isNotEmpty && _eta != '--';
    // Within a few metres "1 min away" is wrong; say what is happening.
    final arriving = _metersLeft != null && _metersLeft! < 50;

    final String title;
    final String subtitle;
    final nextPickup = _nextExtraPickup;
    if (nextPickup != null) {
      title = arriving
          ? 'Almost at $_nextPickupName'
          : hasEta
              ? 'Reaching $_nextPickupName in $_eta'
              : 'Heading to $_nextPickupName';
      final stop = nextPickup.address.split(',').first.trim();
      subtitle =
          stop.isEmpty ? 'Picking up the next rider' : 'Picking up at $stop';
    } else if (_isPickedUp) {
      title = arriving
          ? 'Almost there'
          : hasEta
              ? 'Reaching in $_eta'
              : 'Ride in progress';
      final drop = _dropAddress.split(',').first.trim();
      subtitle =
          drop.isEmpty ? 'Heading to your destination' : 'Heading to $drop';
    } else if (_isDriverArrived) {
      title = 'Your driver has arrived';
      subtitle = 'Share the OTP with your driver to start the ride';
    } else {
      title = arriving
          ? 'Driver is arriving now'
          : hasEta
              ? 'Arriving in $_eta'
              : 'Driver is on the way';
      subtitle = arriving
          ? 'Your driver is at the pickup point'
          : 'Meet your driver at the pickup point';
    }

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.3,
                  color: _isDriverArrived && !_isPickedUp
                      ? AppColors.amber
                      : context.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.35,
                  fontWeight: FontWeight.w600,
                  color: context.textMuted,
                ),
              ),
            ],
          ),
        ),
        // The OTP only matters until the ride starts — and until then it is
        // the one thing the rider must be able to find at a glance.
        if (!_isPickedUp) ...[
          const SizedBox(width: 12),
          _buildOtpBadge(),
        ],
      ],
    );
  }

  Widget _buildOtpBadge() {
    final arrived = _isDriverArrived;
    final accent = arrived ? AppColors.amber : _brandInk;
    final otp = _otp.isNotEmpty ? _otp : '----';

    return Semantics(
      label: _otp.isEmpty
          ? 'OTP not available yet'
          : 'Ride OTP ${otp.split('').join(' ')}',
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        padding: const EdgeInsets.fromLTRB(14, 8, 11, 9),
        decoration: BoxDecoration(
          color: context.soft(accent, lightAlpha: .08, darkAlpha: .16),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: accent.withValues(alpha: arrived ? .55 : .22),
            width: arrived ? 1.5 : 1,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'OTP',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
                color: context.textMuted,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              otp,
              style: TextStyle(
                fontSize: 22,
                height: 1.1,
                fontWeight: FontWeight.w900,
                letterSpacing: 3,
                color: accent,
                fontFeatures: const [ui.FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Driver ───────────────────────────────────────────────────────

  Widget _buildDriverRow() {
    final driver = _driver;
    if (driver == null) return _driverSkeleton();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DriverSummary(
          name: driver.name,
          rating: driver.rating,
          vehicle: _vehicleName.isNotEmpty ? _vehicleName : driver.vehicle,
          plate: driver.plate,
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 46,
          child: FilledButton.tonalIcon(
            onPressed: _callDriver,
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
    );
  }

  Widget _driverSkeleton() {
    return Row(
      children: [
        CircleAvatar(radius: 24, backgroundColor: context.screenBorder),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _skeleton(130),
              const SizedBox(height: 8),
              _skeleton(90),
            ],
          ),
        ),
      ],
    );
  }

  Widget _skeleton(double w) => Container(
        width: w,
        height: 12,
        decoration: BoxDecoration(
          color: context.screenBorder,
          borderRadius: BorderRadius.circular(6),
        ),
      );

  // ── Distance · Fare · Payment ────────────────────────────────────
  //
  // No ETA here: it already leads the card in the status header.

  String get _fareLabel {
    final fare = num.tryParse(_amount) ?? 0;
    return fare > 0 ? money(fare) : '--';
  }

  /// "CASH" → "Cash", "UPI" stays "UPI". Empty when the ride doesn't say, in
  /// which case the column is left out rather than guessed.
  String get _paymentLabel {
    final raw = _paymentMethod.replaceAll('_', ' ').trim();
    if (raw.isEmpty) return '';
    if (raw.length <= 3) return raw.toUpperCase();
    return raw[0].toUpperCase() + raw.substring(1).toLowerCase();
  }

  IconData get _paymentIcon {
    final raw = _paymentMethod.toUpperCase();
    if (raw.contains('CASH')) return Icons.payments_rounded;
    if (raw.contains('WALLET')) return Icons.account_balance_wallet_rounded;
    if (raw.contains('CARD')) return Icons.credit_card_rounded;
    return Icons.qr_code_rounded;
  }

  Widget _buildStatsRow() {
    final divider = VerticalDivider(
      width: 1,
      thickness: 1,
      indent: 4,
      endIndent: 4,
      color: context.screenBorder,
    );

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: context.screenBackground,
        borderRadius: BorderRadius.circular(16),
      ),
      child: IntrinsicHeight(
        child: Row(
          children: [
            _stat(
              icon: Icons.route_rounded,
              label: _nextExtraPickup != null
                  ? 'To pickup ${_pickupsReached + 2}'
                  : _isPickedUp
                      ? 'To drop'
                      : 'Away',
              value: _distance,
              // The first road measurement takes a moment; it is on its way
              // rather than unknown.
              loading: _distance == '--' && _driver?.hasLocation == true,
            ),
            divider,
            _stat(
              icon: Icons.currency_rupee_rounded,
              label: 'Fare',
              value: _fareLabel,
            ),
            if (_paymentLabel.isNotEmpty) ...[
              divider,
              _stat(
                icon: _paymentIcon,
                label: 'Payment',
                value: _paymentLabel,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _stat({
    required IconData icon,
    required String label,
    required String value,
    bool loading = false,
  }) {
    // Not known yet reads as a dash, not as a placeholder left in.
    if (value.isEmpty || value == '--') value = '—';
    return Expanded(
      child: Semantics(
        label: loading
            ? '$label loading'
            : value == '—'
                ? '$label not available'
                : '$label $value',
        excludeSemantics: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 14, color: context.textMuted),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: context.textMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              if (loading)
                // Same height as the value it stands in for, so nothing
                // shifts when the number lands.
                SizedBox(
                  height: 20,
                  child: Center(
                    child: Container(
                      width: 44,
                      height: 12,
                      decoration: BoxDecoration(
                        color: context.screenBorder,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
                )
              else
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.3,
                    fontWeight: FontWeight.w900,
                    color: context.textPrimary,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Route ────────────────────────────────────────────────────────

  Widget _buildRouteInfo() => TripRoute(
        pickup: _pickupAddress,
        drop: _dropAddress,
        pickupLabel: _isPickedUp
            ? 'PICKED UP FROM'
            : _extraPickups.isEmpty
                ? 'PICKUP'
                : 'PICKUP 1',
        morePickups: [
          for (var i = 0; i < _extraPickups.length; i++)
            (
              label: _isPickedUp && i < _pickupsReached
                  ? 'PICKED UP FROM'
                  : 'PICKUP ${i + 2}',
              address: _extraPickups[i].address,
            ),
        ],
      );

  // ── Safety ───────────────────────────────────────────────────────

  Widget _buildSafetyBanner() {
    return ValueListenableBuilder<SosAlert?>(
      valueListenable: SosService.active,
      builder: (context, alert, _) {
        final sos = _activeSosFor(alert);
        return sos == null ? _buildSafeBanner() : _buildSosActiveBanner(sos);
      },
    );
  }

  /// Stays on screen for the rest of the ride, so the rider always has the
  /// reference and a way back to the emergency options.
  Widget _buildSosActiveBanner(SosAlert alert) {
    return _bannerTile(
      color: AppColors.error,
      icon: Icons.emergency_share_rounded,
      title: 'SOS active — safety team alerted',
      subtitle: alert.alertId.isEmpty
          ? 'Tap for emergency options'
          : 'Reference ${alert.alertId}',
      action: 'View',
    );
  }

  /// A second way into the emergency sheet besides the SOS button — the one a
  /// rider finds when they are uneasy rather than in danger.
  Widget _buildSafeBanner() {
    return _bannerTile(
      color: AppColors.green,
      icon: Icons.verified_user_rounded,
      title: _isPickedUp
          ? 'Ride in progress — stay safe'
          : 'Your safety is our priority',
      subtitle: 'Emergency help and trip sharing',
      action: 'Safety',
    );
  }

  Widget _bannerTile({
    required Color color,
    required IconData icon,
    required String title,
    required String subtitle,
    required String action,
  }) {
    return Material(
      color: context.soft(color, lightAlpha: .07, darkAlpha: .14),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: color.withValues(alpha: .25)),
      ),
      child: InkWell(
        onTap: _showSOSSheet,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 11, 8, 11),
          child: Row(
            children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: context.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: context.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                action,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  color: color,
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: color, size: 20),
            ],
          ),
        ),
      ),
    );
  }

  // ── Cancel ───────────────────────────────────────────────────────

  Widget _buildCancelButton() {
    return SizedBox(
      height: 50,
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.error,
          side: BorderSide(color: AppColors.error.withValues(alpha: 0.45)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        onPressed: _openCancelSheet,
        icon: const Icon(Icons.close_rounded, size: 20),
        label: const Text(
          'Cancel Ride',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════
  // CANCEL
  // ══════════════════════════════════════════════════════════

  /// Asks why and cancels, through the same sheet the matching screen uses.
  ///
  /// The request, its spinner and its errors all live in the sheet, which
  /// only reports a cancellation the backend confirmed — a refusal ("driver
  /// already arrived") keeps the rider in the sheet with the reason on
  /// screen, and never flips this screen to cancelled while the driver is
  /// still coming.
  Future<void> _openCancelSheet() async {
    if (_cancelSheetOpen) return;
    _cancelSheetOpen = true;

    final cancelled = await showCancelRideSheet(
      context,
      rideId: _rideId,
      status: _rideStatus,
    );

    _cancelSheetOpen = false;
    if (!cancelled || !mounted) return;

    // ── Confirmed cancelled: nothing left to poll or watch ────
    _stopPolling();
    unawaited(_background.end());
    _showRideCancelled('Ride cancelled by you.');
  }
}

// ══════════════════════════════════════════════════════════════
// PICKUP WAIT TIMER
// ══════════════════════════════════════════════════════════════

/// How long the driver waits at the pickup before waiting charges begin.
const Duration _kFreeWait = Duration(minutes: 3);

/// The wait at the pickup: a countdown through the free minutes, then how long
/// the driver has been kept waiting once charges apply. No amount is shown —
/// the backend works the charge out, and the receipt itemises it.
///
/// Ticks on its own so the rest of the screen, map included, is not rebuilt
/// every second.
class _WaitTimerCard extends StatefulWidget {
  final DateTime arrivedAt;

  const _WaitTimerCard({required this.arrivedAt});

  @override
  State<_WaitTimerCard> createState() => _WaitTimerCardState();
}

class _WaitTimerCardState extends State<_WaitTimerCard> {
  late final Timer _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker.cancel();
    super.dispose();
  }

  /// "2:05" — minutes are not capped at 59, since an hour's wait is not a
  /// case worth a third field.
  static String _clock(int totalSeconds) {
    final m = totalSeconds ~/ 60;
    final s = totalSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  static String _spoken(int totalSeconds) {
    final m = totalSeconds ~/ 60;
    final s = totalSeconds % 60;
    if (m == 0) return '$s seconds';
    return s == 0 ? '$m minutes' : '$m minutes $s seconds';
  }

  @override
  Widget build(BuildContext context) {
    final waitedMs = math.max(
      0,
      DateTime.now().difference(widget.arrivedAt).inMilliseconds,
    );
    final freeMs = _kFreeWait.inMilliseconds;
    final charged = waitedMs >= freeMs;

    // Counting down rounds up, so the timer opens on 3:00 and reaches 0:00
    // only as charges begin; counting up rounds down, as clocks do.
    final waitedSec = waitedMs ~/ 1000;
    final leftSec = (freeMs - waitedMs + 999) ~/ 1000;
    final overSec = (waitedMs - freeMs) ~/ 1000;

    final color = charged ? AppColors.error : AppColors.amber;
    final freeLabel = '${_kFreeWait.inMinutes} min';

    final title = charged ? 'Waiting charges now apply' : 'Free waiting time';
    final subtitle = charged
        ? '${_clock(overSec)} past the free $freeLabel · added to your fare'
        : 'Charges apply after $freeLabel of waiting';
    final clock = charged ? _clock(waitedSec) : _clock(leftSec);
    final clockLabel = charged ? 'WAITED' : 'LEFT';

    return Semantics(
      label: charged
          ? 'Waiting charges now apply. Driver has waited '
              '${_spoken(waitedSec)}.'
          : 'Free waiting time. ${_spoken(leftSec)} left before waiting '
              'charges apply.',
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 12),
        decoration: BoxDecoration(
          color: context.soft(color, lightAlpha: .07, darkAlpha: .14),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: .35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  charged ? Icons.more_time_rounded : Icons.timer_outlined,
                  color: color,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: charged ? color : context.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.3,
                          fontWeight: FontWeight.w600,
                          color: context.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      clock,
                      style: TextStyle(
                        fontSize: 20,
                        height: 1.1,
                        fontWeight: FontWeight.w900,
                        color: color,
                        fontFeatures: const [ui.FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      clockLabel,
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                        color: context.textMuted,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),
            // How much of the free time is used up; full once charges apply.
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: charged ? 1 : waitedMs / freeMs,
                minHeight: 5,
                color: color,
                backgroundColor: color.withValues(alpha: .15),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
