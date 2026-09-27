import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:geolocator/geolocator.dart';
import 'package:geocoding/geocoding.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../models/ride_status.dart';
import '../services/vehicle_catalog.dart';
import '../models/shared_trip_model.dart' show ShareTripDetails;
import '../core/active_ride_guard.dart';
import '../core/app_colors.dart';
import '../core/env.dart';
import '../widgets/shimmer.dart';
import 'intercity_screen.dart';
import 'parcel_screen.dart';

// ══════════════════════════════════════════════════════════════════════════════
//  DESIGN TOKENS
// ══════════════════════════════════════════════════════════════════════════════

abstract final class _T {
  static bool _dark = false;

  static void configure(BuildContext context) {
    _dark = Theme.of(context).brightness == Brightness.dark;
  }

  static Color get white => _dark ? AppColors.darkSurface : AppColors.white;
  static Color get bg =>
      _dark ? AppColors.darkScaffoldBg : AppColors.lightScaffoldBg;
  static Color get surface =>
      _dark ? AppColors.darkSurface : AppColors.lightSurface;
  static Color get surfaceElev =>
      _dark ? AppColors.darkSurfaceAlt : AppColors.lightSurfaceAlt;
  static Color get border =>
      _dark ? AppColors.darkBorder : AppColors.lightBorder;
  static Color get divider =>
      _dark ? AppColors.darkBorder : AppColors.lightBorder;
  static Color get textPri =>
      _dark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
  static Color get textSec =>
      _dark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
  static Color get textHint =>
      _dark ? AppColors.darkTextMuted : AppColors.lightTextMuted;
  static Color get overlay => AppColors.black;

  static const Color green = AppColors.green;
  static const Color greenSoft = AppColors.greenSoft;
  static const Color blue = AppColors.brandPrimary;
  static Color blueSoft = AppColors.brandPrimaryLight;
  static const Color red = AppColors.error;

  /// Background wash for a tinted badge — keeps the tint itself legible on
  /// top of it in either theme.
  static Color tintWash(Color tint) => tint.withAlpha(_dark ? 48 : 26);

  static const double r8 = 8;
  static const double r10 = 10;
  static const double r12 = 12;
  static const double r14 = 14;
  static const double r16 = 16;
  static const double r18 = 18;

  static List<BoxShadow> get shadowXs => [
        BoxShadow(
          color: overlay.withAlpha(10),
          blurRadius: 6,
          offset: const Offset(0, 1),
        ),
      ];

  static List<BoxShadow> get shadowLg => [
        BoxShadow(
          color: overlay.withAlpha(22),
          blurRadius: 24,
          offset: const Offset(0, 8),
        ),
      ];

  static List<BoxShadow> get shadowGreen => [
        BoxShadow(
          color: green.withAlpha(60),
          blurRadius: 14,
          offset: const Offset(0, 4),
        ),
      ];
}

// ══════════════════════════════════════════════════════════════════════════════
//  DATA MODELS
// ══════════════════════════════════════════════════════════════════════════════

class _RecentDest {
  final String title;
  final String subtitle;
  final String distance;

  /// Coordinates as stored with the search, so tapping a recent needs no
  /// geocoding round trip and lands on exactly the saved point.
  final double? lat;
  final double? lng;

  bool isFavourite;

  _RecentDest({
    required this.title,
    required this.subtitle,
    required this.distance,
    this.lat,
    this.lng,
  }) : isFavourite = false;

  bool get hasCoords => lat != null && lng != null;
}

enum _LocationAction { retry, appSettings, locationSettings }

// ══════════════════════════════════════════════════════════════════════════════
//  HOME SCREEN
// ══════════════════════════════════════════════════════════════════════════════

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with
        TickerProviderStateMixin,
        WidgetsBindingObserver,
        AutomaticKeepAliveClientMixin {
  // ── Map ───────────────────────────────────────────────────────────────────
  final Completer<GoogleMapController> _mapCtrl = Completer();
  static const double _mapHeight = 210;

  // ── Location state ───────────────────────────────────────────────────────
  LatLng? _currentLoc;
  String _locationLabel = 'Getting your location…';
  String _locationSub = '';
  bool _locating = true;
  bool _locationError = false;
  bool _canUseMyLocationLayer = false;
  _LocationAction _locationAction = _LocationAction.retry;
  StreamSubscription<Position>? _posStream;
  bool _isInitializingLocation = false;
  int _locationEpoch = 0;
  DateTime? _lastLocationAttempt;

  final Set<Marker> _markers = {};

  /// Every recent the payload returned, unfiltered. [_visibleRecents] narrows
  /// it — the GPS fix this screen filters against arrives independently of the
  /// home payload, so the cut cannot be made at parse time.
  List<_RecentDest> _recents = [];

  /// A recent closer than this to where the rider is standing is dropped: it
  /// is walking distance, not somewhere you book a ride to.
  static const double _minRecentMetres = 1000;

  /// How many recents the card shows once the near ones are out.
  static const int _maxRecents = 2;

  List<Map<String, dynamic>> _activeRides = [];
  bool _loadingActiveRides = false;
  int _activeRideRequestId = 0;
  Timer? _activeRideTimer;

  // ── Home payload (/api/customers/home) ────────────────────────────────────
  /// False until the first home fetch settles, either way. Recents and
  /// services show shimmer placeholders until then; after a failed first
  /// fetch they fall back to their empty and built-in states rather than
  /// shimmering for good.
  bool _homeLoaded = false;

  String _customerName = '';
  num? _walletBalance;

  /// Services the payload lists. Null until one arrives, and the grid shows
  /// [_defaultServices] meanwhile so the section is never empty.
  List<_ServiceItem>? _apiServices;

  /// Consecutive failures, used to back the 20s poll off instead of hammering
  /// a link that is not working.
  int _homeFailures = 0;
  int _pollTick = 0;

  // ── Animations ────────────────────────────────────────────────────────────
  // _pulseCtrl and its two tweens are gone: nothing read _pulseScale or
  // _pulseOpacity, so the controller was repeating forever — ticking every
  // frame — to drive nothing.
  late AnimationController _fabCtrl;
  late Animation<double> _fabScale;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _fabCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _fabScale = CurvedAnimation(parent: _fabCtrl, curve: Curves.elasticOut);
    Future.delayed(const Duration(milliseconds: 200), () {
      if (mounted) _fabCtrl.forward();
    });

    _fetchHome();
    _startActiveRideRefresh();
    _initLocation();
  }

  @override
  bool get wantKeepAlive => true;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;

    _fetchHome();

    // A `retry` action normally means the rider has something to tap, and
    // auto-retrying it here would re-prompt for permission on every resume
    // when the last failure was a denial. The exception is a stream that died
    // after a fix was already obtained: permission is granted in that case, so
    // re-initialising cannot prompt, and this is the only path that revives a
    // silently frozen pin. The cooldown below still stops it looping.
    if (_locationAction == _LocationAction.retry && _currentLoc == null) return;

    final now = DateTime.now();
    final lastAttempt = _lastLocationAttempt;
    final cooldownPassed =
        lastAttempt == null || now.difference(lastAttempt).inSeconds >= 2;

    if (!_isInitializingLocation &&
        !_locating &&
        _locationError &&
        _posStream == null &&
        cooldownPassed) {
      _initLocation();
    }
  }

  void _startActiveRideRefresh() {
    _activeRideTimer?.cancel();
    _activeRideTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (!mounted || _loadingActiveRides) return;
      _pollTick++;
      // After a failure, poll every _homeFailures-th tick (up to ~2 min apart)
      // so a dead link is not retried every 20s.
      final stride = _homeFailures.clamp(1, 6).toInt();
      if (_pollTick % stride != 0) return;
      _fetchHome();
    });
  }

  // ── GPS permission + fetch ────────────────────────────────────────────────

  Future<void> _initLocation() async {
    if (!mounted) return;
    if (_isInitializingLocation) return;

    _isInitializingLocation = true;
    _lastLocationAttempt = DateTime.now();
    final epoch = ++_locationEpoch;

    if (mounted) {
      setState(() {
        _locating = true;
        _locationError = false;
      });
    }

    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!mounted || epoch != _locationEpoch) return;

      if (!serviceEnabled) {
        _setErrorState(
          label: 'Location is turned off',
          sub: 'Tap to enable GPS',
          action: _LocationAction.locationSettings,
        );
        return;
      }

      LocationPermission perm = await Geolocator.checkPermission();
      if (!mounted || epoch != _locationEpoch) return;

      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
        if (!mounted || epoch != _locationEpoch) return;
      }

      if (perm == LocationPermission.denied) {
        _setErrorState(
          label: 'Location permission denied',
          sub: 'Tap to try again',
          action: _LocationAction.retry,
        );
        return;
      }

      if (perm == LocationPermission.deniedForever) {
        _setErrorState(
          label: 'Location permission blocked',
          sub: 'Open Settings → allow location',
          action: _LocationAction.appSettings,
        );
        return;
      }

      try {
        final last = await Geolocator.getLastKnownPosition();
        if (!mounted || epoch != _locationEpoch) return;
        if (last != null) {
          await _applyPosition(
            LatLng(last.latitude, last.longitude),
            animate: true,
          );
        }
      } catch (e) {
        debugPrint('getLastKnownPosition error: $e');
      }

      if (!mounted || epoch != _locationEpoch) return;

      Position? fresh;
      try {
        fresh = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 15),
          ),
        );
      } on TimeoutException {
        debugPrint('getCurrentPosition timed out');
      } catch (e) {
        debugPrint('getCurrentPosition error: $e');
      }

      if (!mounted || epoch != _locationEpoch) return;

      if (fresh != null) {
        final pos = LatLng(fresh.latitude, fresh.longitude);
        await _applyPosition(pos, animate: _currentLoc == null);
        if (mounted && epoch == _locationEpoch) _reverseGeocode(pos);
      } else if (_currentLoc == null) {
        _setErrorState(
          label: 'Could not get location',
          sub: 'Tap to retry',
          action: _LocationAction.retry,
        );
        return;
      }

      if (!mounted || epoch != _locationEpoch) return;

      await _posStream?.cancel();
      _posStream = null;

      _posStream = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 15,
        ),
      ).listen(
        (p) {
          if (!mounted) return;
          final pos = LatLng(p.latitude, p.longitude);
          _applyPosition(pos, animate: false);
          _reverseGeocode(pos);
        },
        onError: (Object e) {
          debugPrint('Position stream error: $e');
          if (!mounted) return;
          _posStream = null;

          if (_currentLoc == null) {
            // Nothing usable on screen yet, so the full error state is right.
            _setErrorState(
              label: 'Location signal lost',
              sub: 'Tap to retry',
              action: _LocationAction.retry,
            );
            return;
          }

          // A fix was already obtained and the stream has since died. Flag the
          // error so the resume path can re-initialise, and drop the my-location
          // layer since the blue dot is no longer live — but keep the resolved
          // address. _locationLabel is what gets handed on as the pickup
          // address, so overwriting it here would start a booking from
          // "Location signal lost".
          setState(() {
            _locationError = true;
            _locating = false;
            _canUseMyLocationLayer = false;
          });
        },
        cancelOnError: true,
      );
    } catch (e, st) {
      debugPrint('_initLocation unexpected: $e\n$st');
      if (mounted) {
        _setErrorState(
          label: 'Location error',
          sub: 'Tap to retry',
          action: _LocationAction.retry,
        );
      }
    } finally {
      _isInitializingLocation = false;
    }
  }

  void _setErrorState({
    required String label,
    required String sub,
    required _LocationAction action,
  }) {
    if (!mounted) return;
    setState(() {
      _locationLabel = label;
      _locationSub = sub;
      _locating = false;
      _locationError = true;
      _canUseMyLocationLayer = false;
      _locationAction = action;
    });
  }

  Future<void> _applyPosition(LatLng pos, {required bool animate}) async {
    if (!mounted) return;
    setState(() {
      _currentLoc = pos;
      _locating = false;
      _locationError = false;
      _locationAction = _LocationAction.retry;
      _canUseMyLocationLayer = true;
    });
    if (!animate || !_mapCtrl.isCompleted) return;
    try {
      final ctrl = await _mapCtrl.future;
      await ctrl.animateCamera(
        CameraUpdate.newCameraPosition(
          CameraPosition(target: pos, zoom: 16.5, tilt: 0, bearing: 0),
        ),
      );
    } catch (e) {
      debugPrint('animateCamera error: $e');
    }
  }


  Future<void> _reverseGeocode(LatLng pos) async {
    try {
      final marks = await placemarkFromCoordinates(pos.latitude, pos.longitude);
      if (marks.isEmpty || !mounted) return;
      final p = marks.first;

      final parts = [
        p.name,
        p.thoroughfare,
        p.subLocality,
        p.locality,
      ].where((s) => s != null && s.trim().isNotEmpty).toList();
      final label = parts.take(2).join(', ');
      final sub = [
        p.locality,
        p.administrativeArea,
      ].where((s) => s != null && s.trim().isNotEmpty).join(', ');

      if (!mounted) return;
      setState(() {
        _locationLabel = label.isNotEmpty ? label : 'Current Location';
        _locationSub = sub;
      });
    } catch (e) {
      debugPrint('Geocode error: $e');
    }
  }

  // ── Fetch home payload ─────────────────────────────────────────────────────

  /// One call for everything on this screen: customer, wallet, active ride,
  /// recent searches and the services list. Replaces the separate
  /// active-ride and recent-search requests this screen used to fire.
  Future<void> _fetchHome() async {
    if (!mounted) return;
    final requestId = ++_activeRideRequestId;
    setState(() => _loadingActiveRides = true);

    try {
      final token = await StorageService.getToken();
      if (token == null || token.isEmpty) {
        if (mounted && requestId == _activeRideRequestId) {
          setState(() {
            _activeRides = [];
            _loadingActiveRides = false;
            _homeLoaded = true;
          });
        }
        return;
      }

      final response = await ApiService.customerHome(token);
      if (!mounted || requestId != _activeRideRequestId) return;

      final data = _asStringMap(response['data']);
      if (response['success'] != true || data == null) {
        setState(() {
          _activeRides = [];
          _loadingActiveRides = false;
          _homeLoaded = true;
        });
        return;
      }

      _homeFailures = 0;
      // `services` replaced the old `vehicles` array; its city entries are the
      // same vehicles the fare estimate lists.
      VehicleCatalog.setFromJson(data['vehicles'] ?? data['services']);

      final customer = _asStringMap(data['customer']);
      final wallet = _asStringMap(data['wallet']);

      setState(() {
        _customerName = _asText(customer?['name']);
        _walletBalance = wallet == null ? null : _asNum(wallet['balance']);
        _activeRides = _normalizeActiveRides(data['activeRide']);
        _recents = _parseRecents(data['recentSearches']);
        _apiServices = _parseServices(data['services']);
        _loadingActiveRides = false;
        _homeLoaded = true;
      });
    } catch (e) {
      // ApiException.toString() already reads as a reason.
      debugPrint('Home fetch error: $e');
      _homeFailures++;
      // Keep whatever is on screen rather than blanking it on a transient
      // network failure; the next successful poll corrects it.
      if (mounted && requestId == _activeRideRequestId) {
        setState(() {
          _loadingActiveRides = false;
          _homeLoaded = true;
        });
      }
    }
  }

  List<_RecentDest> _parseRecents(dynamic raw) {
    if (raw is! List) return _recents;
    return raw
        .map(_asStringMap)
        .whereType<Map<String, dynamic>>()
        // Keep more than the card shows: the nearby ones are filtered out
        // afterwards, and taking only two here could leave nothing behind.
        .take(12)
        .map(
          (m) => _RecentDest(
            title: _asText(m['address']),
            subtitle: _asText(m['title']),
            distance: '',
            lat: (m['latitude'] as num?)?.toDouble(),
            lng: (m['longitude'] as num?)?.toDouble(),
          ),
        )
        .toList();
  }

  /// Active services from the payload, in its order. A payload with none keeps
  /// the current list, so a partial response never empties the grid.
  List<_ServiceItem>? _parseServices(dynamic raw) {
    if (raw is! List) return _apiServices;
    final parsed = raw
        .map(_asStringMap)
        .whereType<Map<String, dynamic>>()
        .where((m) => m['isActive'] != false)
        .map(_serviceFromJson)
        .where((s) => s.label.isNotEmpty)
        .toList();
    return parsed.isEmpty ? _apiServices : parsed;
  }

  _ServiceItem _serviceFromJson(Map<String, dynamic> m) {
    final code = _asText(m['serviceCode']).toUpperCase();
    final category =
        _asText(m['category'] ?? m['serviceType'], fallback: 'CITY')
            .toUpperCase();
    final vehicleType = _asText(m['vehicleType']).toUpperCase();
    final name = _asText(m['name']);
    final base = _fallbackFor(code, category, vehicleType);

    return _ServiceItem(
      id: code.isNotEmpty ? code.toLowerCase() : _asText(m['id']),
      category: category,
      label: name.isNotEmpty ? name : base?.label ?? '',
      caption: _asText(m['description'], fallback: base?.caption ?? ''),
      icon: base?.icon ?? Icons.directions_car_rounded,
      image: base?.image,
      imageUrl: _mediaUrl(m['iconUrl'] ?? m['icon'] ?? m['image']),
      tint: base?.tint ?? AppColors.brandPrimary,
      vehicleName: name.isNotEmpty ? name.toUpperCase() : base?.vehicleName,
      vehicleType: vehicleType.isNotEmpty ? vehicleType : base?.vehicleType,
    );
  }

  /// The built-in tile an API service borrows its fallback art, glyph and tint
  /// from: the same service code first, then the same non-city category, then
  /// a city tile of the same vehicle type. Null for a service unlike any.
  _ServiceItem? _fallbackFor(String code, String category, String vehicleType) {
    final rules = <bool Function(_ServiceItem)>[
      (s) => s.id == code.toLowerCase(),
      (s) => category != 'CITY' && s.category == category,
      (s) => s.category == 'CITY' && s.vehicleType == vehicleType,
    ];
    for (final matches in rules) {
      for (final s in _defaultServices) {
        if (matches(s)) return s;
      }
    }
    return null;
  }

  /// [raw] as a URL this device can load. A development backend writes its
  /// uploads under `localhost`, which only resolves on the backend's own
  /// machine, so those move onto [Env.baseUrl] — the address the app already
  /// reaches the backend on. A relative path is resolved against it too.
  String _mediaUrl(dynamic raw) {
    final url = _asText(raw);
    if (url.isEmpty) return '';
    if (!url.startsWith('http')) {
      return '${Env.baseUrl}/${url.replaceFirst(RegExp(r'^/+'), '')}';
    }
    return ShareTripDetails.rebaseLocalUrl(url, Env.baseUrl);
  }

  /// The recents worth offering as a destination — anything within
  /// [_minRecentMetres] of the rider is dropped.
  ///
  /// This is computed at build time rather than when the payload is parsed
  /// because the two inputs land independently: the home fetch and the GPS fix
  /// race each other, so filtering here means the list corrects itself the
  /// moment a position arrives.
  List<_RecentDest> get _visibleRecents {
    final here = _currentLoc;
    // Nothing to measure against yet. Showing the list beats blanking the
    // section — the first fix re-filters it.
    if (here == null) return _recents.take(_maxRecents).toList();

    return _recents
        .where((dest) {
          // A recent saved without coordinates cannot be proven near, so it
          // stays rather than being dropped on a guess.
          if (!dest.hasCoords) return true;
          final metres = Geolocator.distanceBetween(
            here.latitude,
            here.longitude,
            dest.lat!,
            dest.lng!,
          );
          return metres >= _minRecentMetres;
        })
        .take(_maxRecents)
        .toList();
  }

  /// Shape the search screen expects for its own recents list.
  List<Map<String, String>> _recentsArgument() => _visibleRecents
      .map(
        (e) => {
          'title': e.title,
          'subtitle': e.subtitle,
          'distance': e.distance,
        },
      )
      .toList();

  List<Map<String, dynamic>> _normalizeActiveRides(dynamic data) {
    final rides = <Map<String, dynamic>>[];

    if (data is List) {
      for (final item in data) {
        final ride = _asStringMap(item);
        if (ride != null && _isActiveRide(ride)) rides.add(ride);
      }
    } else {
      final ride = _asStringMap(data);
      if (ride != null && _isActiveRide(ride)) rides.add(ride);
    }

    return rides;
  }

  bool _isActiveRide(Map<String, dynamic> ride) {
    final raw = ride['status']?.toString() ?? '';
    // A missing status is not an active ride; anything the client does not
    // recognise still is, since only COMPLETED and CANCELLED end a ride.
    return raw.trim().isNotEmpty && !RideStatus.parse(raw).isTerminal;
  }

  Map<String, dynamic>? _asStringMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  num _asNum(dynamic value, {num fallback = 0}) {
    if (value is num) return value;
    return num.tryParse(value?.toString() ?? '') ?? fallback;
  }

  String _asText(dynamic value, {String fallback = ''}) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? fallback : text;
  }

  // ── Map callbacks ──────────────────────────────────────────────────────────

  void _onMapCreated(GoogleMapController ctrl) async {
    if (!_mapCtrl.isCompleted) _mapCtrl.complete(ctrl);
    if (_currentLoc == null) return;
    await Future.delayed(const Duration(milliseconds: 350));
    ctrl.animateCamera(
      CameraUpdate.newCameraPosition(
        CameraPosition(target: _currentLoc!, zoom: 16.5),
      ),
    );
  }

  Future<void> _recenter() async {
    if (_currentLoc == null || !_mapCtrl.isCompleted) return;
    HapticFeedback.lightImpact();
    final ctrl = await _mapCtrl.future;
    await ctrl.animateCamera(
      CameraUpdate.newCameraPosition(
        CameraPosition(target: _currentLoc!, zoom: 16.5, tilt: 0, bearing: 0),
      ),
    );
  }

  /// Whether a new trip may be started from here. With a ride already under
  /// way it may not: the rider is shown that ride instead of a booking flow
  /// they could not finish. The Book buttons ask the server again before
  /// booking, which covers the moments before this screen has loaded.
  bool _canStartTrip() {
    final ride = ActiveRideGuard.firstBlocking(_activeRides);
    if (ride == null) return true;
    ActiveRideGuard.showBlockedSheet(context, ride);
    return false;
  }

  /// [vehicleName] / [vehicleType] travel through search to the fare estimate,
  /// which preselects the matching ride when the rider came from a service tile.
  Future<void> _goSearch({String? vehicleName, String? vehicleType}) async {
    if (!_canStartTrip()) return;
    HapticFeedback.lightImpact();
    await Navigator.pushNamed(
      context,
      '/search',
      arguments: {
        'currentLocation': _locationLabel,
        // Exact GPS coords behind the label, so search → fare estimate uses
        // the same pickup point instead of re-geocoding the label text.
        'currentLat': _currentLoc?.latitude,
        'currentLng': _currentLoc?.longitude,
        if (vehicleName != null) 'preferredVehicleName': vehicleName,
        if (vehicleType != null) 'preferredVehicleType': vehicleType,
        'recents': _recentsArgument(),
      },
    );
    if (mounted) _fetchHome();
  }

  Future<void> _goToFareEstimateFromRecent(_RecentDest dest) async {
    if (!_canStartTrip()) return;
    HapticFeedback.lightImpact();
    // Recent searches come back with the coordinates they were saved with —
    // only fall back to geocoding the address text when they are missing.
    final dropLL = dest.hasCoords
        ? LatLng(dest.lat!, dest.lng!)
        : await _resolveAddressToLatLng(dest.title);
    if (!mounted) return;
    if (dropLL == null) {
      await Navigator.pushNamed(
        context,
        '/search',
        arguments: {
          'currentLocation': _locationLabel,
          'currentLat': _currentLoc?.latitude,
          'currentLng': _currentLoc?.longitude,
          'prefillDrop': dest.title,
          'recents': _recentsArgument(),
        },
      );
      if (mounted) _fetchHome();
      return;
    }
    if (_currentLoc == null) {
      _showSnack('Waiting for your location. Please try again.');
      return;
    }
    await Navigator.pushNamed(
      context,
      '/fare-estimate',
      arguments: {
        'pickup': _locationLabel,
        'drop': dest.title,
        'pickupLat': _currentLoc!.latitude,
        'pickupLng': _currentLoc!.longitude,
        'dropLat': dropLL.latitude,
        'dropLng': dropLL.longitude,
      },
    );
    if (mounted) _fetchHome();
  }

  Future<LatLng?> _resolveAddressToLatLng(String address) async {
    try {
      final locations = await locationFromAddress(address);
      if (locations.isEmpty) return null;
      return LatLng(locations.first.latitude, locations.first.longitude);
    } catch (e) {
      debugPrint('resolveAddressToLatLng error: $e');
      return null;
    }
  }

  // ── Dispose ───────────────────────────────────────────────────────────────

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _posStream?.cancel();
    _activeRideTimer?.cancel();
    _fabCtrl.dispose();
    super.dispose();
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  BUILD ROOT
  // ══════════════════════════════════════════════════════════════════════════

  /// Approx height reserved so list content never sits behind the floating
  /// nav bar rendered globally on top of this screen.
  static const double _floatingNavClearance = 90;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    _T.configure(context);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: AppColors.transparent,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: _T.bg,
        body: Column(
          children: [
            _buildHeader(),
            Transform.translate(
              offset: const Offset(0, -22),
              child: _buildLocationCard(),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  0,
                  0,
                  0,
                  _floatingNavClearance + MediaQuery.of(context).padding.bottom,
                ),
                physics: const ClampingScrollPhysics(),
                children: [
                  Transform.translate(
                    offset: const Offset(0, -8),
                    child: _buildMapContainer(),
                  ),
                  const SizedBox(height: 6),
                  _buildActiveRidesSection(),
                  if (_activeRides.isNotEmpty) const SizedBox(height: 14),
                  _buildRecentsSection(),
                  const SizedBox(height: 18),
                  _buildServicesSection(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  HEADER (navy: greeting + customer name, wallet balance — no menu icon)
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildHeader() {
    final hour = DateTime.now().hour;
    final greet = hour < 12
        ? 'Good Morning'
        : hour < 17
            ? 'Good Afternoon'
            : 'Good Evening';

    return Container(
      width: double.infinity,
      color: AppColors.brandPrimary,
      padding: EdgeInsets.fromLTRB(
        20,
        MediaQuery.of(context).padding.top + 14,
        20,
        32, // extra bottom space for the overlapping location card
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _customerName.isEmpty ? greet : '$greet,',
                  style: TextStyle(
                    color: _customerName.isEmpty
                        ? AppColors.white
                        : AppColors.white70,
                    fontSize: _customerName.isEmpty ? 19 : 13.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
                if (_customerName.isNotEmpty)
                  Text(
                    _customerName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                    ),
                  ),
              ],
            ),
          ),
          if (_walletBalance != null) _buildWalletPill(),
        ],
      ),
    );
  }

  /// Wallet balance from the home payload. Display only — the Wallet tab in
  /// the bottom nav remains the place to manage it.
  Widget _buildWalletPill() {
    final balance = _walletBalance!;
    final text = balance == balance.roundToDouble()
        ? balance.round().toString()
        : balance.toStringAsFixed(2);

    return Semantics(
      label: 'Wallet balance ₹$text',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: AppColors.white24,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.white24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.account_balance_wallet_rounded,
              size: 15,
              color: AppColors.white,
            ),
            const SizedBox(width: 6),
            Text(
              '₹$text',
              style: const TextStyle(
                color: AppColors.white,
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  PICKUP / DROP CARD (replaces the floating address pill)
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildLocationCard() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        decoration: BoxDecoration(
          color: _T.surface,
          borderRadius: BorderRadius.circular(_T.r18),
          border: Border.all(color: _T.border),
          boxShadow: _T.shadowLg,
        ),
        child: Semantics(
          label: 'Search destination',
          button: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(_T.r18),
            onTap: _goSearch,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              child: Row(
                children: [
                  Icon(Icons.location_on_rounded, color: _T.red, size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Where are you going?',
                      style: TextStyle(
                        color: _T.textHint,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  MAP — fixed-height container, not full screen
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildMapContainer() {
    final initPos = _currentLoc ?? const LatLng(20.5937, 78.9629);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(_T.r18),
        child: SizedBox(
          height: _mapHeight,
          child: Stack(
            children: [
              GoogleMap(
                onMapCreated: _onMapCreated,
                initialCameraPosition: CameraPosition(
                  target: initPos,
                  zoom: _currentLoc != null ? 16.5 : 11.0,
                ),
                markers:
                    _markers.where((m) => m.markerId.value != 'user').toSet(),
                myLocationEnabled: _canUseMyLocationLayer,
                myLocationButtonEnabled: false,
                zoomControlsEnabled: false,
                compassEnabled: false,
                mapToolbarEnabled: false,
                buildingsEnabled: true,
                trafficEnabled: false,
                mapType: MapType.normal,
              ),
              Positioned(
                right: 10,
                bottom: 10,
                child: ScaleTransition(
                  scale: _fabScale,
                  child: Semantics(
                    label: 'Re-center map to my location',
                    button: true,
                    child: GestureDetector(
                      onTap: _recenter,
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: _T.surface,
                          shape: BoxShape.circle,
                          border: Border.all(color: _T.green.withAlpha(40)),
                          boxShadow: _T.shadowGreen,
                        ),
                        child: Icon(Icons.my_location_rounded,
                            color: _T.green, size: 18),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Active Rides section ──────────────────────────────────────────────────

  Widget _buildActiveRidesSection() {
    if (_activeRides.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
          child: Text(
            'ACTIVE RIDES',
            style: TextStyle(
              color: _T.textHint,
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.4,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            children: _activeRides.asMap().entries.map((e) {
              final idx = e.key;
              final ride = e.value;
              final isLast = idx == _activeRides.length - 1;
              return Padding(
                padding: EdgeInsets.only(bottom: isLast ? 0 : 12),
                child: _buildActiveRideCard(ride),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _buildActiveRideCard(Map<String, dynamic> ride) {
    final driverId = _asStringMap(ride['driverId']);
    final otp = _asText(ride['otp'], fallback: '--');
    final estimatedFare = _asNum(
      ride['estimatedFare'] ?? ride['amount'] ?? ride['fare'],
    ).round();
    final distance = _asNum(ride['distance']);

    final vehicleName = ActiveRideGuard.vehicleName(ride);
    final vehicleNumber = _asText(driverId?['vehicleNumber']);

    // Labels come off the same parse the routing uses, so a ride cannot be
    // routed as one phase and labelled as another.
    final phase = ActiveRideGuard.phaseOf(ride);
    final statusColor = phase.color;
    final statusIcon = phase.icon;
    final statusText = phase.label;

    return GestureDetector(
      onTap: () => ActiveRideGuard.openRide(context, ride).then((_) {
        if (mounted) _fetchHome();
      }),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _T.surface,
          borderRadius: BorderRadius.circular(_T.r14),
          border: Border.all(color: _T.border),
          boxShadow: _T.shadowXs,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _activeRideArt(ride, tint: statusColor),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        vehicleName,
                        style: TextStyle(
                          color: _T.textPri,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        vehicleNumber,
                        style: TextStyle(
                          color: _T.textSec,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withAlpha(25),
                    borderRadius: BorderRadius.circular(_T.r8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(statusIcon, color: statusColor, size: 13),
                      const SizedBox(width: 5),
                      Text(
                        statusText,
                        style: TextStyle(
                          color: statusColor,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.1,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _T.surfaceElev,
                      borderRadius: BorderRadius.circular(_T.r10),
                      border: Border.all(color: _T.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'OTP',
                          style: TextStyle(
                            color: _T.textHint,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.3,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          otp,
                          style: TextStyle(
                            color: _T.textPri,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _T.greenSoft,
                      borderRadius: BorderRadius.circular(_T.r10),
                      border: Border.all(color: _T.green.withAlpha(40)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Est. Fare',
                          style: TextStyle(
                            color: _T.green,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.3,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '₹$estimatedFare',
                          style: const TextStyle(
                            color: _T.green,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _T.surfaceElev,
                      borderRadius: BorderRadius.circular(_T.r10),
                      border: Border.all(color: _T.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Distance',
                          style: TextStyle(
                            color: _T.textHint,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.3,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${distance.toStringAsFixed(1)} km',
                          style: TextStyle(
                            color: _T.textPri,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 11),
                decoration: BoxDecoration(
                  color: _T.blue,
                  borderRadius: BorderRadius.circular(_T.r10),
                ),
                child: const Center(
                  child: Text(
                    'View Details',
                    style: TextStyle(
                      color: AppColors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.1,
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

  /// The booked vehicle's own illustration — bike for a bike, mini for a
  /// mini — on a plate washed in the ride's status colour. The glyph stands
  /// in only when the ride names a vehicle we ship no artwork for.
  Widget _activeRideArt(Map<String, dynamic> ride, {required Color tint}) {
    final asset = ActiveRideGuard.vehicleAsset(ride);
    final glyph = Icon(Icons.directions_car_rounded, color: tint, size: 24);

    return Container(
      width: 52,
      height: 52,
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: _T.tintWash(tint),
        borderRadius: BorderRadius.circular(_T.r12),
      ),
      child: asset == null
          ? glyph
          : Image.asset(
              asset,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, __, ___) => glyph,
            ),
    );
  }

  // ── Recents section ───────────────────────────────────────────────────────

  Widget _buildRecentsSection() {
    if (!_homeLoaded) return _buildRecentsSkeleton();
    final recents = _visibleRecents;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
          child: Text(
            'RECENT PLACES',
            style: TextStyle(
              color: _T.textHint,
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.4,
            ),
          ),
        ),
        if (recents.isEmpty)
          _buildRecentsEmpty()
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              decoration: BoxDecoration(
                color: _T.surface,
                borderRadius: BorderRadius.circular(_T.r16),
                border: Border.all(color: _T.border),
                boxShadow: _T.shadowXs,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: recents.asMap().entries.map((e) {
                  final idx = e.key;
                  final dest = e.value;
                  final isFirst = idx == 0;
                  final isLast = idx == recents.length - 1;
                  return _RecentTile(
                    dest: dest,
                    isFirst: isFirst,
                    isLast: isLast,
                    onTap: () => _goToFareEstimateFromRecent(dest),
                    onFavTap: () {
                      HapticFeedback.lightImpact();
                      setState(() => dest.isFavourite = !dest.isFavourite);
                    },
                  );
                }).toList(),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildRecentsEmpty() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: _T.surfaceElev,
          borderRadius: BorderRadius.circular(_T.r14),
          border: Border.all(color: _T.border),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: _T.blueSoft,
                borderRadius: BorderRadius.circular(_T.r12),
              ),
              child: Icon(
                Icons.history_rounded,
                color: _T.white,
                size: 22,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'No recent places yet',
                    style: TextStyle(
                      color: _T.textPri,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Your ride history will appear here',
                    style: TextStyle(color: _T.textSec, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Stand-in for the recents card while the first home fetch is in flight:
  /// the same card, with shimmering rows where the places will be.
  Widget _buildRecentsSkeleton() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('RECENT PLACES'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Container(
            decoration: BoxDecoration(
              color: _T.surface,
              borderRadius: BorderRadius.circular(_T.r16),
              border: Border.all(color: _T.border),
              boxShadow: _T.shadowXs,
            ),
            child: Shimmer(
              semanticsLabel: 'Loading recent places',
              child: Column(
                children: [
                  for (var i = 0; i < _maxRecents; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 13,
                      ),
                      child: Row(
                        children: [
                          const ShimmerBox(width: 40, height: 40, radius: 10),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                FractionallySizedBox(
                                  widthFactor: i.isEven ? 0.8 : 0.62,
                                  child: const ShimmerBox(height: 13),
                                ),
                                const SizedBox(height: 7),
                                const ShimmerBox(width: 72, height: 10),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The small caps label above each home section.
  Widget _sectionHeader(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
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
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  SERVICES  —  uniform tile grid, one tile per service
  // ══════════════════════════════════════════════════════════════════════════

  /// The built-in services. The grid shows these until the home payload lists
  /// its own, and each API service borrows its bundled art, glyph and tint
  /// from the matching one here (see [_fallbackFor]).
  ///
  /// Each carries a single [_ServiceItem.tint]; the tile derives the badge wash
  /// behind the artwork from it, so adding a service means choosing one colour
  /// rather than a matched foreground/background pair.
  static const List<_ServiceItem> _defaultServices = [
    _ServiceItem(
      id: 'bike',
      label: 'Bike',
      caption: 'Beat the traffic, ride solo',
      icon: Icons.two_wheeler_rounded,
      image: 'assets/rides/bike.png',
      tint: AppColors.green,
      vehicleName: 'BIKE',
      vehicleType: 'TWO_WHEELER',
    ),
    _ServiceItem(
      id: 'auto',
      label: 'Auto',
      caption: 'Everyday rides across the city',
      icon: Icons.local_taxi_rounded,
      image: 'assets/rides/auto.png',
      tint: AppColors.amber,
      vehicleName: 'AUTO',
      vehicleType: 'THREE_WHEELER',
    ),
    _ServiceItem(
      id: 'cab',
      label: 'Cab',
      caption: 'AC comfort with more seats',
      icon: Icons.directions_car_rounded,
      image: 'assets/rides/mini.png',
      tint: AppColors.brandPrimary,
      vehicleName: 'MINI',
      vehicleType: 'FOUR_WHEELER',
    ),
    _ServiceItem(
      id: 'parcel',
      category: 'PARCEL',
      label: 'Parcel',
      caption: 'Send a package across town',
      icon: Icons.inventory_2_rounded,
      image: 'assets/rides/parcel.png',
      tint: AppColors.routeOrange,
    ),
    _ServiceItem(
      id: 'intercity',
      category: 'INTERCITY',
      label: 'Intercity',
      caption: 'Outstation trips, one way or return',
      icon: Icons.alt_route_rounded,
      image: 'assets/rides/elite.png',
      tint: AppColors.purple,
    ),
  ];

  Widget _buildServicesSection() {
    // Until the first fetch settles, the grid holds shimmering tiles in the
    // built-in layout rather than services the payload may be about to swap.
    final loading = !_homeLoaded && _apiServices == null;
    final services = _apiServices ?? _defaultServices;
    Widget tile(int i, {bool wide = false}) => loading
        ? _serviceTileSkeleton(wide: wide)
        : _buildServiceTile(services[i], wide: wide);

    final rows = <Widget>[];

    // Two tiles per row. An odd service left over at the end takes the full
    // width rather than sitting beside a gap.
    for (var i = 0; i < services.length; i += 2) {
      final isLastRow = i + 2 >= services.length;
      final hasPair = i + 1 < services.length;
      rows.add(
        Padding(
          padding: EdgeInsets.only(bottom: isLastRow ? 0 : 12),
          child: hasPair
              // Both tiles take the height of the taller one, so a caption that
              // wraps onto a second line does not leave the row ragged.
              ? IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: tile(i)),
                      const SizedBox(width: 12),
                      Expanded(child: tile(i + 1)),
                    ],
                  ),
                )
              : tile(i, wide: true),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('OUR SERVICES'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(children: rows),
        ),
      ],
    );
  }

  /// A service tile's frame with shimmering art, name and caption inside —
  /// the same geometry as [_buildServiceTile], so nothing jumps when the
  /// services land.
  Widget _serviceTileSkeleton({bool wide = false}) {
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: const [
        ShimmerBox(width: 64, height: 15),
        SizedBox(height: 6),
        ShimmerBox(height: 10),
        SizedBox(height: 5),
        ShimmerBox(width: 84, height: 10),
      ],
    );

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _T.surface,
        borderRadius: BorderRadius.circular(_T.r16),
        border: Border.all(color: _T.border),
      ),
      child: Shimmer(
        semanticsLabel: 'Loading services',
        child: wide
            ? Row(
                children: [
                  const ShimmerBox(
                    width: _artWideWidth,
                    height: _artWideHeight,
                    radius: _T.r12,
                  ),
                  const SizedBox(width: 14),
                  Expanded(child: text),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ShimmerBox(
                    width: double.infinity,
                    height: _artHeight,
                    radius: _T.r12,
                  ),
                  const SizedBox(height: 12),
                  text,
                ],
              ),
      ),
    );
  }

  /// Art plate geometry.
  ///
  /// The ride artwork is landscape — `elite.png` is nearly 2:1 — so a square
  /// plate with `BoxFit.contain` rendered it as a thin strip with empty plate
  /// above and below. A compact tile now gives the art the full width of the
  /// card and the wide tile a landscape plate, so every asset is limited by
  /// the plate's height rather than shrunk to fit a square.
  static const double _artHeight = 72;

  /// Wide enough that even the ~2:1 artwork fills the plate's height instead
  /// of being pinned by its width.
  static const double _artWideWidth = 112;
  static const double _artWideHeight = 64;

  /// One service tile. The compact form stacks art over label; [wide] runs
  /// art, text and chevron along a single row.
  Widget _buildServiceTile(_ServiceItem item, {bool wide = false}) {
    final radius = BorderRadius.circular(_T.r16);

    final label = Text(
      item.label,
      style: TextStyle(
        color: _T.textPri,
        fontSize: 15,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
    );
    final caption = Text(
      item.caption,
      style: TextStyle(
        color: _T.textSec,
        fontSize: 11.5,
        height: 1.3,
        fontWeight: FontWeight.w500,
      ),
    );

    return Semantics(
      label: '${item.label}. ${item.caption}',
      button: true,
      child: Material(
        color: _T.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: _T.border),
        ),
        child: InkWell(
          onTap: () => _onServiceTap(item),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: wide
                ? Row(
                    children: [
                      _serviceArt(
                        item,
                        width: _artWideWidth,
                        height: _artWideHeight,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            label,
                            const SizedBox(height: 3),
                            caption,
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        color: _T.textHint,
                        size: 20,
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Full card width, so the art is bounded by its height
                      // rather than squeezed into a square.
                      _serviceArt(
                        item,
                        width: double.infinity,
                        height: _artHeight,
                      ),
                      const SizedBox(height: 12),
                      label,
                      const SizedBox(height: 3),
                      caption,
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  /// Tinted plate holding the service artwork: the backend's image when it
  /// lists one, the bundled asset while that loads or if it fails, and the
  /// glyph when there is neither or the asset fails to decode too.
  ///
  /// Inset is kept small and asymmetric: the assets are full-bleed — none of
  /// them carries transparent margin of its own — so the plate only needs
  /// enough breathing room that the art does not touch its rounded corners.
  Widget _serviceArt(
    _ServiceItem item, {
    required double width,
    required double height,
  }) {
    final glyph = Icon(item.icon, color: item.tint, size: height * 0.46);
    final bundled = item.image == null
        ? glyph
        : Image.asset(
            item.image!,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => glyph,
          );
    final url = item.imageUrl ?? '';
    final art = url.isEmpty
        ? bundled
        : Image.network(
            url,
            fit: BoxFit.contain,
            // The bundled art holds the plate until the first frame decodes,
            // so a slow link shows the old artwork rather than an empty plate.
            frameBuilder: (_, child, frame, sync) =>
                sync || frame != null ? child : bundled,
            errorBuilder: (_, __, ___) => bundled,
          );

    return Container(
      width: width,
      height: height,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: _T.tintWash(item.tint),
        borderRadius: BorderRadius.circular(_T.r12),
      ),
      child: identical(art, glyph)
          ? glyph
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: art,
            ),
    );
  }

  /// Routes a service tap by its category. City rides funnel through search →
  /// fare estimate, carrying a hint so the fare screen opens on the vehicle
  /// that was tapped.
  ///
  /// The name is matched against the fare options' own names; the type is the
  /// broader fallback when that exact vehicle is not offered on the route.
  /// When neither matches, the fare screen keeps its default pick.
  void _onServiceTap(_ServiceItem item) {
    switch (item.category) {
      case 'INTERCITY':
        _goIntercity();
        break;
      case 'PARCEL':
        _goParcel();
        break;
      case 'RENTAL':
      case 'RENTALS':
        _goRentals();
        break;
      default:
        _goSearch(
          vehicleName: item.vehicleName,
          vehicleType: item.vehicleType,
        );
    }
  }

  void _goParcel() {
    if (!_canStartTrip()) return;
    HapticFeedback.lightImpact();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ParcelScreen(
          currentLat: _currentLoc?.latitude,
          currentLng: _currentLoc?.longitude,
          currentAddress: _locationSub.isNotEmpty
              ? '$_locationLabel, $_locationSub'
              : _locationLabel,
        ),
      ),
    );
  }

  void _goIntercity() {
    if (!_canStartTrip()) return;
    HapticFeedback.lightImpact();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => IntercityScreen(
          currentLat: _currentLoc?.latitude,
          currentLng: _currentLoc?.longitude,
          currentAddress: _locationSub.isNotEmpty
              ? '$_locationLabel, $_locationSub'
              : _locationLabel,
        ),
      ),
    );
  }

  void _goRentals() {
    HapticFeedback.lightImpact();
    //Navigator.pushNamed(context, '/Rentals');
    _showSnack('Rentals are coming soon');
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            msg,
            style: TextStyle(
              color: _T.textPri,
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
            ),
          ),
          backgroundColor: _T.surface,
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(_T.r14),
            side: BorderSide(color: _T.border),
          ),
          duration: const Duration(seconds: 2),
          elevation: 6,
        ),
      );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  EXTRACTED WIDGETS
// ══════════════════════════════════════════════════════════════════════════════

class _RecentTile extends StatelessWidget {
  final _RecentDest dest;
  final bool isFirst;
  final bool isLast;
  final VoidCallback onTap;
  final VoidCallback onFavTap;

  const _RecentTile({
    required this.dest,
    required this.isFirst,
    required this.isLast,
    required this.onTap,
    required this.onFavTap,
  });

  @override
  Widget build(BuildContext context) {
    final borderRadius = BorderRadius.vertical(
      top: isFirst ? Radius.circular(_T.r16) : Radius.zero,
      bottom: isLast ? Radius.circular(_T.r16) : Radius.zero,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: AppColors.transparent,
          borderRadius: borderRadius,
          child: InkWell(
            onTap: onTap,
            borderRadius: borderRadius,
            splashColor: _T.blue.withAlpha(10),
            highlightColor: _T.blue.withAlpha(5),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: _T.surfaceElev,
                      borderRadius: BorderRadius.circular(_T.r10),
                      border: Border.all(color: _T.border),
                    ),
                    child: Icon(
                      Icons.history_rounded,
                      color: _T.textSec,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          dest.title,
                          style: TextStyle(
                            color: _T.textPri,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.1,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (dest.subtitle.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            dest.subtitle,
                            style: TextStyle(color: _T.textSec, fontSize: 12),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (dest.distance.isNotEmpty) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: _T.surfaceElev,
                        borderRadius: BorderRadius.circular(_T.r8),
                        border: Border.all(color: _T.border),
                      ),
                      child: Text(
                        dest.distance,
                        style: TextStyle(
                          color: _T.textHint,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (!isLast)
          Container(
            height: 1,
            margin: const EdgeInsets.only(left: 66),
            color: _T.divider,
          ),
      ],
    );
  }
}

/// A service the app offers. [imageUrl] is the artwork the backend lists for
/// it; [image] is the bundled art shown while that loads, if it fails, or when
/// there is none; and [icon] stands in when neither can be shown. [tint]
/// colours the glyph and, washed out, the plate behind it.
///
/// [category] decides where a tap goes (CITY, PARCEL, INTERCITY or RENTAL).
/// [vehicleName] and [vehicleType] are the hints a city ride hands the fare
/// estimate so it opens on the matching vehicle.
class _ServiceItem {
  final String id;
  final String category;
  final String label;
  final String caption;
  final IconData icon;
  final String? image;
  final String? imageUrl;
  final Color tint;
  final String? vehicleName;
  final String? vehicleType;

  const _ServiceItem({
    required this.id,
    required this.label,
    required this.caption,
    required this.icon,
    required this.tint,
    this.category = 'CITY',
    this.image,
    this.imageUrl,
    this.vehicleName,
    this.vehicleType,
  });
}
