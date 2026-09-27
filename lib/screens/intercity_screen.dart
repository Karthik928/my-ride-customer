import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;

import '../core/app_colors.dart';
import '../core/env.dart';
import '../models/intercity_models.dart';
import '../services/city_service.dart';
import '../services/places_service.dart';
import '../core/polyline.dart';
import 'intercity_rides_screen.dart';

// ══════════════════════════════════════════════════════════════════════════════
//  DESIGN TOKENS — mirrors _T in home_screen.dart / search_screen.dart
// ══════════════════════════════════════════════════════════════════════════════

abstract final class _RT {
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
  static Color get textPri =>
      _dark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
  static Color get textSec =>
      _dark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
  static Color get textHint =>
      _dark ? AppColors.darkTextMuted : AppColors.lightTextMuted;
  static Color get overlay => AppColors.black;

  static const Color blue = AppColors.brandPrimary;
  // A translucent wash of `blue`, not a solid color — safe as a background
  // behind navy icons/text (brandPrimaryLight is itself a dark navy shade).
  static Color get blueSoft => blue.withAlpha(_dark ? 46 : 24);
  static const Color amber = AppColors.amber;
  static const Color green = AppColors.green;
  static const Color drop = AppColors.routeOrange;
  static const Color red = AppColors.error;

  static Color get amberSoft =>
      _dark ? AppColors.amberSurfaceDark : AppColors.amberSoft;
  static Color get redSoft =>
      _dark ? AppColors.errorSurfaceDark : AppColors.errorSoft;

  static const double r10 = 10;
  static const double r12 = 12;
  static const double r14 = 14;
  static const double r16 = 16;
  static const double r24 = 24;
  static const double r28 = 28;
}

// Minute increments shown on the time wheel (matches the reference design).
const int _kMinuteStep = 5;

/// Card art for the destination shortcuts. Cities come from the API, which
/// carries no imagery, so each card takes the next pair in this list.
const _kDestinationGradients = <List<Color>>[
  [AppColors.gradientPurpleStart, AppColors.gradientPurpleEnd],
  [AppColors.gradientOrangeStart, AppColors.gradientOrangeEnd],
  [AppColors.brandPrimaryLight, AppColors.blueDeep],
  [AppColors.gradientOrangeEnd, AppColors.gradientPurpleStart],
];

const _kDestinationIcons = <IconData>[
  Icons.landscape_rounded,
  Icons.temple_hindu_rounded,
  Icons.water_rounded,
  Icons.location_city_rounded,
];

/// Closest a suggested destination may be to the pickup. Anything nearer is
/// the rider's own city or its outskirts, which is a city ride, not this.
const double _kMinDestinationKm = 30;

/// How many cities we ask Places about. Each is one request, so this bounds
/// both the cost and how long the section takes to fill.
const int _kMaxDestinationCities = 10;

/// Best-known landmark per city, kept for the app's lifetime. Landmarks do not
/// move, so this never needs invalidating, and it makes switching pickup back
/// and forth free.
final Map<String, PlaceSearchResult?> _landmarkCache = {};

/// A place worth travelling to from the rider's city, ready to drop straight
/// into the trip — Places text search returns coordinates, so tapping one
/// needs no further lookup.
class _PopularDestination {
  final String name;

  /// City the landmark sits in — the reason it is on this list.
  final String cityName;
  final String address;
  final double lat;
  final double lng;

  /// Straight-line distance from the pickup. Shown as approximate because the
  /// road route — the one the 750 km limit is actually judged on — is longer.
  final double km;

  const _PopularDestination({
    required this.name,
    required this.cityName,
    required this.address,
    required this.lat,
    required this.lng,
    required this.km,
  });
}

/// Great-circle distance between two points, in kilometres.
double _haversineKm(double lat1, double lng1, double lat2, double lng2) {
  const earthRadiusKm = 6371.0;
  double toRad(double deg) => deg * math.pi / 180;

  final dLat = toRad(lat2 - lat1);
  final dLng = toRad(lng2 - lng1);
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(toRad(lat1)) *
          math.cos(toRad(lat2)) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return earthRadiusKm * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

// ══════════════════════════════════════════════════════════════════════════════
//  INTERCITY SCREEN — plan the trip: route, trip type, schedule
// ══════════════════════════════════════════════════════════════════════════════

class IntercityScreen extends StatefulWidget {
  final double? currentLat;
  final double? currentLng;
  final String? currentAddress;

  /// Pre-fills the drop point too — used when the rider is switched here from
  /// the normal-ride fare screen because their trip crosses the city boundary,
  /// so they land with both ends already filled in instead of retyping the
  /// destination.
  final double? initialDropLat;
  final double? initialDropLng;
  final String? initialDropAddress;

  const IntercityScreen({
    super.key,
    this.currentLat,
    this.currentLng,
    this.currentAddress,
    this.initialDropLat,
    this.initialDropLng,
    this.initialDropAddress,
  });

  @override
  State<IntercityScreen> createState() => _IntercityScreenState();
}

class _IntercityScreenState extends State<IntercityScreen> {
  // ── Trip ──────────────────────────────────────────────────────────────────
  IntercityTripType _tripType = IntercityTripType.oneWay;
  IntercityPoint? _pickup;
  IntercityPoint? _drop;
  IntercitySchedule _schedule = const IntercitySchedule.now();
  DateTime? _returnAt;

  /// Departure the current [_returnAt] was chosen against. A "leave now" trip's
  /// departure advances with the clock, so re-deriving it on every rebuild
  /// would eventually invalidate a return the rider already picked — freeze it
  /// at pick time instead.
  DateTime? _returnBasis;

  // ── City names ────────────────────────────────────────────────────────────
  // An intercity trip is addressed by city NAME, so both ends are reverse
  // geocoded to fill `pickupCity` / `dropCity` on the booking. The destination
  // is deliberately NOT checked against the serviced-city list — an intercity
  // trip runs to cities we do not operate in, so that list says nothing about
  // whether the route is valid. Distance is the limit that applies instead.
  // Epochs discard a lookup whose point has since been changed or swapped away.
  PointCity? _pickupCity;
  PointCity? _dropCity;
  bool _checkingPickupCity = false;
  bool _checkingDropCity = false;
  int _pickupCityEpoch = 0;
  int _dropCityEpoch = 0;

  // ── Popular destinations — real places reachable from the pickup city ────
  List<_PopularDestination> _popular = const [];
  bool _loadingPopular = false;
  int _popularEpoch = 0;

  /// Pickup city the current [_popular] list was fetched for, so re-resolving
  /// the same city does not refetch.
  String _popularForCity = '';

  // ── Map ───────────────────────────────────────────────────────────────────
  GoogleMapController? _mapCtrl;
  bool _mapReady = false;
  final Set<Marker> _markers = {};
  final Set<Polyline> _polylines = {};
  int _routeEpoch = 0;

  /// Road distance of one leg, in km — null until the route resolves. This is
  /// what the 750 km limit is measured against.
  double? _routeKm;

  bool _initialized = false;
  bool _switching = false;

  static const _fallbackCamera = CameraPosition(
    target: LatLng(17.4239, 78.4738),
    zoom: 12,
  );

  final DraggableScrollableController _sheetCtrl =
      DraggableScrollableController();

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;

    double? lat = widget.currentLat;
    double? lng = widget.currentLng;
    String? address = widget.currentAddress;
    double? dropLat = widget.initialDropLat;
    double? dropLng = widget.initialDropLng;
    String? dropAddress = widget.initialDropAddress;

    if (lat == null || lng == null) {
      final args =
          ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
      if (args != null) {
        lat = (args['currentLat'] as num?)?.toDouble();
        lng = (args['currentLng'] as num?)?.toDouble();
        address ??= args['currentAddress']?.toString();
        dropLat ??= (args['initialDropLat'] as num?)?.toDouble();
        dropLng ??= (args['initialDropLng'] as num?)?.toDouble();
        dropAddress ??= args['initialDropAddress']?.toString();
      }
    }

    if (lat != null && lng != null) {
      _pickup = IntercityPoint(
        lat: lat,
        lng: lng,
        address: address?.trim().isNotEmpty == true
            ? address!.trim()
            : 'Current location',
      );
    }
    if (dropLat != null && dropLng != null) {
      _drop = IntercityPoint(
        lat: dropLat,
        lng: dropLng,
        address: dropAddress?.trim().isNotEmpty == true
            ? dropAddress!.trim()
            : 'Drop location',
      );
    }

    final resolvePickup = _pickup != null;
    final resolveDrop = _drop != null;
    // Both ends arriving pre-filled together only happens via the switch-from
    // Normal-Ride flow — a quiet confirmation orients the rider on landing.
    final showSwitchNotice = resolvePickup && resolveDrop;

    if (resolvePickup || resolveDrop) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (resolvePickup) _resolveCity(isPickup: true);
        if (resolveDrop) _resolveCity(isPickup: false);
        _rebuildRoute();
        if (showSwitchNotice) {
          ScaffoldMessenger.of(context)
            ..clearSnackBars()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  'Switched to Intercity — pickup and drop carried over.',
                  style: TextStyle(
                    color: _RT.textPri,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                backgroundColor: _RT.surface,
                behavior: SnackBarBehavior.floating,
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(_RT.r14),
                  side: BorderSide(color: _RT.border),
                ),
                duration: const Duration(seconds: 3),
                elevation: 6,
              ),
            );
        }
      });
    }
  }

  @override
  void dispose() {
    _mapCtrl?.dispose();
    _sheetCtrl.dispose();
    super.dispose();
  }

  // ── Popular destinations ──────────────────────────────────────────────────

  /// Real landmarks the rider could travel to from [city].
  ///
  /// The destinations come from the platform's own serviced-city list, and
  /// Places is then asked for the best-known landmark in each. Asking Places
  /// directly for "places near {city}" does not work — it answers with
  /// attractions INSIDE that city, which is a city ride, not an intercity one.
  Future<void> _loadPopular(String city) async {
    final origin = _pickup;
    if (city.isEmpty || origin == null) {
      setState(() {
        _popular = const [];
        _loadingPopular = false;
        _popularForCity = '';
      });
      return;
    }
    // Same city as last time — the list we already have still stands.
    if (city == _popularForCity && _popular.isNotEmpty) {
      setState(() => _loadingPopular = false);
      return;
    }

    final epoch = ++_popularEpoch;
    _popularForCity = city;

    final cityKey = city.trim().toLowerCase();
    final targets = (await CityService.cities())
        .where(
            (c) => c.isActive && c.displayName.trim().toLowerCase() != cityKey)
        .take(_kMaxDestinationCities)
        .toList();
    if (!mounted || epoch != _popularEpoch) return;

    // One lookup per city, all in flight together, so the section fills after
    // a single round trip rather than one per city.
    final landmarks = await Future.wait(targets.map(_landmarkFor));
    if (!mounted || epoch != _popularEpoch) return;

    final spots = <_PopularDestination>[];
    for (var i = 0; i < targets.length; i++) {
      final place = landmarks[i];
      if (place == null) continue;

      final km = _haversineKm(origin.lat, origin.lng, place.lat, place.lng);
      // Too close is the rider's own city; too far is a trip we do not run.
      if (km < _kMinDestinationKm || km > kIntercityMaxOneWayKm) continue;

      spots.add(
        _PopularDestination(
          name: place.name,
          cityName: targets[i].displayName,
          address: place.address,
          lat: place.lat,
          lng: place.lng,
          km: km,
        ),
      );
    }

    // Nearest first, so the cheapest trips lead.
    spots.sort((a, b) => a.km.compareTo(b.km));

    setState(() {
      _popular = spots;
      _loadingPopular = false;
    });
  }

  /// The best-known landmark in [city]: of the handful Places returns, the one
  /// the most people have rated — a far better proxy for "famous" than the
  /// order Places itself hands back.
  ///
  /// Cached for the session, so changing pickup between two cities costs
  /// nothing the second time.
  Future<PlaceSearchResult?> _landmarkFor(ServiceCity city) async {
    final key = city.displayName.trim().toLowerCase();
    if (_landmarkCache.containsKey(key)) return _landmarkCache[key];

    final results = await PlacesService.textSearch(
      'top tourist attraction in ${city.displayName}',
      limit: 5,
    );

    PlaceSearchResult? best;
    for (final result in results) {
      if (best == null || result.ratingCount > best.ratingCount) best = result;
    }
    // Cached even when null — a city with nothing to show should not be
    // re-queried on every visit.
    _landmarkCache[key] = best;
    return best;
  }

  void _pickPopular(_PopularDestination d) {
    HapticFeedback.selectionClick();
    _applyPoint(
      IntercityPoint(
        lat: d.lat,
        lng: d.lng,
        // The formatted address rarely repeats the place name, and the name is
        // what a driver actually navigates to.
        address: d.address.isEmpty ? d.name : '${d.name}, ${d.address}',
      ),
      isPickup: false,
    );

    // Bring the freshly filled drop field back into view.
    if (_sheetCtrl.isAttached) {
      _sheetCtrl.animateTo(
        0.55,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOut,
      );
    }
  }

  // ── City resolution ───────────────────────────────────────────────────────

  Future<void> _resolveCity({required bool isPickup}) async {
    final point = isPickup ? _pickup : _drop;
    if (point == null) return;

    final epoch = isPickup ? ++_pickupCityEpoch : ++_dropCityEpoch;
    setState(() {
      if (isPickup) {
        _checkingPickupCity = true;
        // The destinations on offer belong to the old pickup city; show them
        // as loading until we know which city we are now leaving from.
        _loadingPopular = true;
      } else {
        _checkingDropCity = true;
      }
    });

    // Names the city for the booking payload. A match against the serviced
    // list is a bonus (it fills `cityId`), never a requirement.
    final result = await CityService.resolvePoint(point.lat, point.lng);
    if (!mounted) return;
    // A newer lookup (or a switch) superseded this one.
    if (isPickup ? epoch != _pickupCityEpoch : epoch != _dropCityEpoch) return;

    final current = isPickup ? _pickup : _drop;
    if (current == null) return;

    setState(() {
      final updated = current.copyWith(
        cityId: result.city?.id ?? '',
        cityName: result.label,
      );
      if (isPickup) {
        _pickup = updated;
        _pickupCity = result;
        _checkingPickupCity = false;
      } else {
        _drop = updated;
        _dropCity = result;
        _checkingDropCity = false;
      }
    });

    if (isPickup) _loadPopular(result.label);
  }

  bool get _checkingCity => _checkingPickupCity || _checkingDropCity;

  /// Something wrong with the route itself — a hard stop, shown in red.
  ///
  /// Only two things disqualify a route. The booking is addressed by city
  /// name, so an end whose city could not be named at all has nothing to put
  /// in `pickupCity` / `dropCity`; and the trip has to fit inside the distance
  /// we run. Whether a city is in the serviced list is deliberately NOT
  /// checked — intercity trips go to cities the platform does not operate in.
  String? get _routeIssue {
    final pickupCity = _pickupCity;
    final dropCity = _dropCity;

    if (_pickup != null && pickupCity != null && !pickupCity.resolved) {
      return 'We could not identify the city for your pickup. '
          'Pick the address again or choose a nearby landmark.';
    }
    if (_drop != null && dropCity != null && !dropCity.resolved) {
      return 'We could not identify the city for your destination. '
          'Pick the address again or choose a nearby landmark.';
    }

    return _distanceIssue;
  }

  /// Total distance across every leg, or null while it is still unknown.
  double? get _totalKm {
    final leg = _routeKm;
    if (leg == null) return null;
    return _tripType.isRoundTrip ? leg * kRoundTripLegs : leg;
  }

  /// A route we do not run because it is too long. Null while the distance is
  /// unknown — a failed Directions lookup should not block a valid booking,
  /// and the fare estimate re-checks it before anything is booked.
  String? get _distanceIssue {
    final total = _totalKm;
    if (total == null) return null;
    final limit = intercityMaxKmFor(_tripType);
    if (total <= limit) return null;

    return _tripType.isRoundTrip
        ? 'This round trip covers ${total.round()} km. We run intercity round '
            'trips up to ${limit.round()} km — about '
            '${kIntercityMaxOneWayKm.round()} km each way.'
        : 'This trip covers ${total.round()} km. We run intercity trips up to '
            '${limit.round()} km one way.';
  }

  /// Something still to fill in on the schedule — a prompt, shown in amber.
  String? get _scheduleIssue {
    if (!_tripType.isRoundTrip) return null;
    final returnAt = _returnAt;
    if (returnAt == null) return 'Choose when you want to return.';
    // Measured against the departure this return was picked for, not against a
    // "now" that has moved on since.
    final basis = _returnBasis ?? _departure;
    if (returnAt.difference(basis) < kIntercityMinReturnGap) {
      return 'The return leg must be at least '
          '${kIntercityMinReturnGap.inHours} hours after departure.';
    }
    return null;
  }

  String? get _serviceIssue => _routeIssue ?? _scheduleIssue;

  // ── Address flow ──────────────────────────────────────────────────────────

  Future<void> _editPoint({required bool isPickup}) async {
    HapticFeedback.lightImpact();
    final picked = await showModalBottomSheet<IntercityPoint>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.transparent,
      builder: (_) => _AddressSearchSheet(
        title: isPickup ? 'Pickup from' : 'Where to?',
        allowCurrentLocation: isPickup,
      ),
    );
    if (picked == null || !mounted) return;
    _applyPoint(picked, isPickup: isPickup);
  }

  void _applyPoint(IntercityPoint point, {required bool isPickup}) {
    setState(() {
      if (isPickup) {
        _pickup = point;
        _pickupCity = null;
      } else {
        _drop = point;
        _dropCity = null;
      }
    });
    _resolveCity(isPickup: isPickup);
    _rebuildRoute();
  }

  void _switchPoints() {
    if (_switching || (_pickup == null && _drop == null)) return;
    HapticFeedback.lightImpact();
    setState(() {
      _switching = true;
      final tmpPoint = _pickup;
      _pickup = _drop;
      _drop = tmpPoint;

      // The cities travel with their points; bump both epochs so any lookup
      // still in flight lands on the slot it was started for and is dropped.
      final tmpCity = _pickupCity;
      _pickupCity = _dropCity;
      _dropCity = tmpCity;
      _pickupCityEpoch++;
      _dropCityEpoch++;
      _checkingPickupCity = false;
      _checkingDropCity = false;

      // Destinations belong to the origin, which just changed.
      _loadingPopular = true;
    });
    _rebuildRoute();
    // The swapped-in city is already resolved, so this only refetches the
    // destination list — no reverse geocoding needed.
    _loadPopular(_pickupCity?.label ?? '');
    Future.delayed(const Duration(milliseconds: 240), () {
      if (mounted) setState(() => _switching = false);
    });
  }

  // ── Map ───────────────────────────────────────────────────────────────────

  /// Repaints markers, then fetches the real road route in the background and
  /// replaces the straight-line placeholder with it.
  Future<void> _rebuildRoute() async {
    final pickup = _pickup;
    final drop = _drop;
    final epoch = ++_routeEpoch;

    setState(() {
      _markers
        ..clear()
        ..addAll([
          if (pickup != null)
            Marker(
              markerId: const MarkerId('pickup'),
              position: LatLng(pickup.lat, pickup.lng),
              infoWindow: InfoWindow(title: 'Pickup', snippet: pickup.address),
              icon: BitmapDescriptor.defaultMarkerWithHue(
                BitmapDescriptor.hueGreen,
              ),
            ),
          if (drop != null)
            Marker(
              markerId: const MarkerId('drop'),
              position: LatLng(drop.lat, drop.lng),
              infoWindow: InfoWindow(title: 'Drop', snippet: drop.address),
              icon: BitmapDescriptor.defaultMarkerWithHue(
                BitmapDescriptor.hueRed,
              ),
            ),
        ]);

      // The old distance belongs to the old route — clear it so the limit is
      // never judged against a leg the rider has already replaced.
      _routeKm = null;
      _polylines.clear();
      if (pickup != null && drop != null) {
        // Straight line while the Directions call is in flight.
        _polylines.add(
          Polyline(
            polylineId: const PolylineId('route'),
            points: [
              LatLng(pickup.lat, pickup.lng),
              LatLng(drop.lat, drop.lng),
            ],
            color: _RT.blue.withAlpha(90),
            width: 4,
          ),
        );
      }
    });

    _fitCamera();
    if (pickup == null || drop == null) return;

    final route = await _fetchIntercityRoute(
      origin: LatLng(pickup.lat, pickup.lng),
      destination: LatLng(drop.lat, drop.lng),
    );
    // A newer route superseded this one, or Directions gave us nothing — the
    // straight line already drawn is a fine fallback.
    if (!mounted || epoch != _routeEpoch || route == null) return;

    setState(() {
      _routeKm = route.km;
      if (route.points.isNotEmpty) {
        _polylines
          ..clear()
          ..add(
            Polyline(
              polylineId: const PolylineId('route'),
              points: route.points,
              color: _RT.blue,
              width: 5,
              startCap: Cap.roundCap,
              endCap: Cap.roundCap,
            ),
          );
      }
    });
    _fitCamera(points: route.points);
  }

  /// Frames the whole route, or the single point we have. A no-op until the
  /// map is laid out — moving the camera before that throws on Android.
  void _fitCamera({List<LatLng>? points}) {
    final ctrl = _mapCtrl;
    if (ctrl == null || !_mapReady) return;
    try {
      _moveCamera(ctrl, points);
    } catch (_) {
      // The map was disposed or is not laid out yet — the next route change
      // reframes it anyway.
    }
  }

  void _moveCamera(GoogleMapController ctrl, List<LatLng>? points) {
    final pickup = _pickup;
    final drop = _drop;

    if (pickup != null && drop != null) {
      final all = <LatLng>[
        LatLng(pickup.lat, pickup.lng),
        LatLng(drop.lat, drop.lng),
        ...?points,
      ];
      double minLat = all.first.latitude, maxLat = all.first.latitude;
      double minLng = all.first.longitude, maxLng = all.first.longitude;
      for (final p in all) {
        if (p.latitude < minLat) minLat = p.latitude;
        if (p.latitude > maxLat) maxLat = p.latitude;
        if (p.longitude < minLng) minLng = p.longitude;
        if (p.longitude > maxLng) maxLng = p.longitude;
      }
      // Zero-span bounds make the camera zoom to its maximum; nudge the box
      // open so two near-identical points still frame sensibly.
      const minSpan = 0.005;
      if (maxLat - minLat < minSpan) {
        final mid = (maxLat + minLat) / 2;
        minLat = mid - minSpan / 2;
        maxLat = mid + minSpan / 2;
      }
      if (maxLng - minLng < minSpan) {
        final mid = (maxLng + minLng) / 2;
        minLng = mid - minSpan / 2;
        maxLng = mid + minSpan / 2;
      }
      ctrl.animateCamera(
        CameraUpdate.newLatLngBounds(
          LatLngBounds(
            southwest: LatLng(minLat, minLng),
            northeast: LatLng(maxLat, maxLng),
          ),
          56,
        ),
      );
      return;
    }

    final single = pickup ?? drop;
    if (single == null) return;
    ctrl.animateCamera(
      CameraUpdate.newLatLngZoom(LatLng(single.lat, single.lng), 13),
    );
  }

  // ── Schedule ──────────────────────────────────────────────────────────────

  /// Departure as an absolute time — "leave now" resolves to this instant.
  DateTime get _departure => _schedule.resolve();

  Future<void> _openPickupSchedule() async {
    HapticFeedback.lightImpact();
    final now = DateTime.now();
    final result = await Navigator.push<IntercitySchedule>(
      context,
      MaterialPageRoute(
        builder: (_) => _ScheduleScreen(
          title: 'Choose a Pick-up Time',
          note: 'Leave now or reserve up to '
              '$kIntercityPickupDaysAhead days ahead',
          nowTitle: 'Leave now',
          nowSubtitle: 'Request a trip, hop in and go',
          laterTitle: 'Reserve for later',
          laterSubtitle: 'Book your intercity trip in advance',
          allowNow: true,
          minimum: now.add(kIntercityMinLeadTime),
          maximum: now.add(const Duration(days: kIntercityPickupDaysAhead)),
          initial: _schedule,
        ),
      ),
    );
    if (result == null || !mounted) return;

    setState(() {
      _schedule = result;
      // Re-anchor the return to the new departure. A later departure can leave
      // no room for a return already chosen — drop it rather than send the
      // backend an impossible pair.
      final departure = _departure;
      if (_returnAt != null &&
          _returnAt!.difference(departure) < kIntercityMinReturnGap) {
        _returnAt = null;
        _returnBasis = null;
      } else if (_returnAt != null) {
        _returnBasis = departure;
      }
    });
  }

  Future<void> _openReturnSchedule() async {
    HapticFeedback.lightImpact();
    // Snapshot the departure so the picker's floor and the later validation
    // agree, even for a "leave now" trip whose clock keeps moving.
    final basis = _departure;
    final earliest = basis.add(kIntercityMinReturnGap);
    final result = await Navigator.push<IntercitySchedule>(
      context,
      MaterialPageRoute(
        builder: (_) => _ScheduleScreen(
          title: 'Choose a Return Time',
          note: 'Your driver waits and brings you back. Return any time from '
              '${intercityDateTimeLabel(earliest)}.',
          allowNow: false,
          minimum: earliest,
          maximum: basis.add(const Duration(days: kIntercityReturnDaysAhead)),
          initial: _returnAt == null
              ? IntercitySchedule.at(earliest)
              : IntercitySchedule.at(_returnAt!),
        ),
      ),
    );
    if (result == null || result.dateTime == null || !mounted) return;
    setState(() {
      _returnAt = result.dateTime;
      _returnBasis = basis;
    });
  }

  void _onTripTypeChanged(IntercityTripType type) {
    if (type.value == _tripType.value) return;
    HapticFeedback.selectionClick();
    setState(() {
      _tripType = type;
      if (!type.isRoundTrip) {
        _returnAt = null;
        _returnBasis = null;
      }
    });
  }

  String get _pickupLabel {
    if (_schedule.isNow) return 'Leave now';
    return intercityDateTimeLabel(_schedule.dateTime!);
  }

  String get _returnLabel => _returnAt == null
      ? 'Add return date'
      : intercityDateTimeLabel(_returnAt!);

  // ── Continue ──────────────────────────────────────────────────────────────

  bool get _canSearch =>
      _pickup != null &&
      _drop != null &&
      _pickupCity != null &&
      _dropCity != null &&
      !_checkingCity &&
      _serviceIssue == null;

  void _searchRides() {
    if (!_canSearch) return;
    HapticFeedback.mediumImpact();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => IntercityRidesScreen(
          trip: IntercityTrip(
            pickup: _pickup!,
            drop: _drop!,
            tripType: _tripType,
            schedule: _schedule,
            returnAt: _tripType.isRoundTrip ? _returnAt : null,
          ),
        ),
      ),
    );
  }

  void _showComingSoon(String feature) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            '$feature — coming soon',
            style: TextStyle(
              color: _RT.textPri,
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
            ),
          ),
          backgroundColor: _RT.surface,
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(_RT.r14),
            side: BorderSide(color: _RT.border),
          ),
          duration: const Duration(seconds: 2),
          elevation: 6,
        ),
      );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    _RT.configure(context);

    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: AppColors.transparent,
      statusBarIconBrightness: Brightness.light,
    ));

    return Scaffold(
      backgroundColor: _RT.bg,
      body: Column(
        children: [
          _buildHeader(),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final areaH = constraints.maxHeight;
                return Stack(
                  children: [
                    // ① Real, interactive Google Map — capped to the TOP
                    //    HALF of the remaining area only (not the full
                    //    stack), so it never expands to fill behind the
                    //    sheet.
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: areaH * 0.5,
                      child: GoogleMap(
                        initialCameraPosition: _pickup == null
                            ? _fallbackCamera
                            : CameraPosition(
                                target: LatLng(_pickup!.lat, _pickup!.lng),
                                zoom: 13,
                              ),
                        markers: _markers,
                        polylines: _polylines,
                        zoomControlsEnabled: false,
                        myLocationEnabled: false,
                        myLocationButtonEnabled: false,
                        compassEnabled: false,
                        mapToolbarEnabled: false,
                        onMapCreated: (c) {
                          _mapCtrl = c;
                          // Framing bounds before the surface has laid out
                          // throws on Android — give it a beat first.
                          Future.delayed(
                            const Duration(milliseconds: 320),
                            () {
                              if (!mounted) return;
                              _mapReady = true;
                              _fitCamera();
                            },
                          );
                        },
                      ),
                    ),

                    // Fill the remaining lower half with the sheet's own
                    // background colour so there's no gap/flash below the
                    // map before the sheet settles at its resting size.
                    Positioned(
                      top: areaH * 0.5,
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Container(color: _RT.bg),
                    ),

                    // ② Draggable bottom sheet — half screen ⇄ full
                    //    screen, with internal scrolling once fully
                    //    expanded.
                    DraggableScrollableSheet(
                      controller: _sheetCtrl,
                      initialChildSize: 0.55,
                      minChildSize: 0.55,
                      maxChildSize: 0.92,
                      snap: true,
                      snapSizes: const [0.55, 0.92],
                      builder: (context, scrollController) {
                        return Container(
                          decoration: BoxDecoration(
                            color: _RT.surface,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(_RT.r24),
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: _RT.overlay.withAlpha(22),
                                blurRadius: 32,
                                offset: const Offset(0, -8),
                              ),
                            ],
                          ),
                          child: CustomScrollView(
                            controller: scrollController,
                            physics: const ClampingScrollPhysics(),
                            slivers: [
                              SliverToBoxAdapter(child: _buildHandle()),
                              const SliverToBoxAdapter(
                                  child: SizedBox(height: 10)),
                              SliverToBoxAdapter(child: _buildTripTypeTabs()),
                              SliverToBoxAdapter(child: _buildLocationFields()),
                              SliverToBoxAdapter(child: _buildScheduleRow()),
                              SliverToBoxAdapter(child: _buildServiceBanner()),
                              // Header and list travel together — no dangling
                              // heading when the search comes back empty.
                              if (_loadingPopular || _popular.isNotEmpty) ...[
                                SliverToBoxAdapter(
                                    child: _buildSectionHeader(
                                        'Popular destinations')),
                                SliverToBoxAdapter(child: _buildDestinations()),
                              ],
                              SliverToBoxAdapter(
                                  child: _buildSectionHeader(
                                      'Ride with confidence')),
                              SliverToBoxAdapter(child: _buildTrustBadges()),
                              SliverToBoxAdapter(child: _buildSearchButton()),
                              SliverToBoxAdapter(
                                child: SizedBox(
                                  height:
                                      MediaQuery.of(context).padding.bottom +
                                          20,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // ── Header — navy full-bleed bar, matches the rest of the app ──────────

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
          Align(
            alignment: Alignment.centerLeft,
            child: _HeaderIconBtn(
              icon: Icons.arrow_back_ios_new_rounded,
              onTap: () => Navigator.pop(context),
            ),
          ),
          const Text(
            'Intercity',
            style: TextStyle(
              color: AppColors.white,
              fontSize: 19,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: _HeaderPillBtn(
              icon: Icons.help_outline_rounded,
              label: 'FAQ',
              onTap: () => _showComingSoon('FAQs'),
            ),
          ),
        ],
      ),
    );
  }

  // ── Sheet content builders ──────────────────────────────────────────────

  Widget _buildHandle() => Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 4),
        child: Center(
          child: Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: _RT.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      );

  Widget _buildTripTypeTabs() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Container(
          height: 46,
          decoration: BoxDecoration(
            border: Border.all(color: _RT.border),
            borderRadius: BorderRadius.circular(_RT.r14),
          ),
          child: Row(
            children: IntercityTripType.all
                .map(
                  (t) => _PlanTab(
                    label: t.label,
                    selected: t.value == _tripType.value,
                    onTap: () => _onTripTypeChanged(t),
                  ),
                )
                .toList(),
          ),
        ),
      );

  Widget _buildLocationFields() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Stack(
          alignment: Alignment.centerRight,
          children: [
            Container(
              decoration: BoxDecoration(
                color: _RT.surfaceElev,
                borderRadius: BorderRadius.circular(_RT.r14),
                border: Border.all(color: _RT.border),
              ),
              child: Column(
                children: [
                  _LocationRow(
                    dotColor: _RT.green,
                    label: 'PICKUP',
                    value: _pickup?.address,
                    placeholder: 'Add a pickup point',
                    city: _pickup == null ? null : _cityHint(isPickup: true),
                    busy: _checkingPickupCity,
                    onTap: () => _editPoint(isPickup: true),
                  ),
                  Divider(height: 1, indent: 44, color: _RT.border),
                  _LocationRow(
                    dotColor: _RT.drop,
                    label: 'DROP',
                    value: _drop?.address,
                    placeholder: 'Where to?',
                    city: _drop == null ? null : _cityHint(isPickup: false),
                    busy: _checkingDropCity,
                    onTap: () => _editPoint(isPickup: false),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: _SwitchBtn(
                spinning: _switching,
                onTap: _switchPoints,
              ),
            ),
          ],
        ),
      );

  /// The line under an address: the city we named it in. Serviceability is
  /// deliberately not shown — an intercity destination is expected to sit
  /// outside the cities the platform operates in.
  String? _cityHint({required bool isPickup}) {
    final city = isPickup ? _pickupCity : _dropCity;
    final busy = isPickup ? _checkingPickupCity : _checkingDropCity;
    if (busy) return 'Checking city…';
    if (city == null) return null;
    if (!city.resolved) return 'City not identified';
    return city.label;
  }

  Widget _buildScheduleRow() {
    final roundTrip = _tripType.isRoundTrip;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(
            child: _ScheduleBtn(
              icon: _schedule.isNow
                  ? Icons.access_time_rounded
                  : Icons.event_rounded,
              label: _pickupLabel,
              caption: roundTrip ? 'Departure' : null,
              highlighted: !_schedule.isNow,
              onTap: _openPickupSchedule,
            ),
          ),
          if (roundTrip) ...[
            const SizedBox(width: 10),
            Expanded(
              child: _ScheduleBtn(
                icon: Icons.keyboard_return_rounded,
                label: _returnLabel,
                caption: 'Return',
                highlighted: _returnAt != null,
                warn: _returnAt == null,
                onTap: _openReturnSchedule,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildServiceBanner() {
    // Only nag once there is something to nag about — an empty form is not an
    // error, it is just unfinished.
    if (_pickup == null || _drop == null) return const SizedBox.shrink();

    // A broken route is an error; an unfinished schedule is only a prompt.
    final routeIssue = _routeIssue;
    final issue = routeIssue ?? _scheduleIssue;
    if (issue == null) return const SizedBox.shrink();

    final isReturnPrompt = routeIssue == null;
    final color = isReturnPrompt ? _RT.amber : _RT.red;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isReturnPrompt ? _RT.amberSoft : _RT.redSoft,
          borderRadius: BorderRadius.circular(_RT.r12),
          border: Border.all(color: color.withAlpha(70)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              isReturnPrompt
                  ? Icons.info_outline_rounded
                  : Icons.error_outline_rounded,
              size: 18,
              color: color,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                issue,
                style: TextStyle(
                  color: _RT.textPri,
                  fontSize: 12.5,
                  height: 1.35,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 22, 18, 10),
        child: Text(
          title,
          style: TextStyle(
            color: _RT.textPri,
            fontSize: 15,
            fontWeight: FontWeight.w800,
          ),
        ),
      );

  Widget _buildDestinations() {
    if (_loadingPopular) {
      return SizedBox(
        height: 158,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: 3,
          separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemBuilder: (_, __) => Container(
            width: 160,
            decoration: BoxDecoration(
              color: _RT.surfaceElev,
              borderRadius: BorderRadius.circular(_RT.r16),
              border: Border.all(color: _RT.border),
            ),
          ),
        ),
      );
    }

    if (_popular.isEmpty) return const SizedBox.shrink();

    return SizedBox(
      height: 158,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: _popular.length,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (_, i) => _DestinationCard(
          destination: _popular[i],
          gradient: _kDestinationGradients[i % _kDestinationGradients.length],
          icon: _kDestinationIcons[i % _kDestinationIcons.length],
          onTap: () => _pickPopular(_popular[i]),
        ),
      ),
    );
  }

  Widget _buildTrustBadges() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: const [
            _TrustBadge(icon: Icons.star_rounded, label: 'Top-rated\ndrivers'),
            _TrustBadge(
                icon: Icons.support_agent_rounded, label: '24/7 live\nsupport'),
            _TrustBadge(
                icon: Icons.alt_route_rounded, label: '3k+ routes\nserved'),
            _TrustBadge(
                icon: Icons.groups_rounded, label: 'Trusted by\n1Cr+ riders'),
          ],
        ),
      );

  Widget _buildSearchButton() {
    final label = _pickup == null
        ? 'Add a pickup point'
        : _drop == null
            ? 'Add a destination'
            : 'Search rides';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
      child: SizedBox(
        width: double.infinity,
        height: 54,
        child: ElevatedButton(
          onPressed: _canSearch ? _searchRides : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: _RT.blue,
            disabledBackgroundColor: _RT.blue.withAlpha(70),
            foregroundColor: AppColors.white,
            disabledForegroundColor: AppColors.white70,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(_RT.r14),
            ),
          ),
          child: _checkingCity
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.4,
                    color: AppColors.white,
                  ),
                )
              : Text(
                  label,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  DIRECTIONS — road polyline plus the distance the limit is judged against
// ══════════════════════════════════════════════════════════════════════════════

class _IntercityRoute {
  final List<LatLng> points;

  /// Road distance of the leg, in kilometres.
  final double km;

  const _IntercityRoute({required this.points, required this.km});
}

/// One driving route between two points. Returns null when Directions has
/// nothing to offer — callers treat that as "distance unknown", not as an
/// error, so a lookup failure never blocks a booking on its own.
Future<_IntercityRoute?> _fetchIntercityRoute({
  required LatLng origin,
  required LatLng destination,
}) async {
  final uri = Uri.parse('https://maps.googleapis.com/maps/api/directions/json')
      .replace(queryParameters: {
    'origin': '${origin.latitude},${origin.longitude}',
    'destination': '${destination.latitude},${destination.longitude}',
    'key': Env.googleMapsKey,
    'mode': 'driving',
    'language': 'en',
  });

  try {
    final resp = await http.get(uri).timeout(const Duration(seconds: 12));
    if (resp.statusCode != 200) return null;
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    if (data['status'] != 'OK') return null;
    final routes = data['routes'] as List?;
    if (routes == null || routes.isEmpty) return null;

    final route = routes.first as Map<String, dynamic>;
    final encoded =
        (route['overview_polyline'] as Map<String, dynamic>?)?['points'];

    // A route is made of legs; their distances add up to the whole leg we care
    // about. Values are metres.
    var metres = 0.0;
    for (final leg in (route['legs'] as List? ?? const [])) {
      if (leg is! Map) continue;
      final value = (leg['distance'] as Map?)?['value'];
      if (value is num) metres += value.toDouble();
    }

    return _IntercityRoute(
      points:
          encoded is String ? PolylineCodec.decode(encoded) : const <LatLng>[],
      km: metres / 1000,
    );
  } catch (e) {
    debugPrint('Intercity directions error: $e');
    return null;
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  ADDRESS SEARCH SHEET
// ══════════════════════════════════════════════════════════════════════════════

class _AddressSearchSheet extends StatefulWidget {
  final String title;
  final bool allowCurrentLocation;

  const _AddressSearchSheet({
    required this.title,
    this.allowCurrentLocation = true,
  });

  @override
  State<_AddressSearchSheet> createState() => _AddressSearchSheetState();
}

class _AddressSearchSheetState extends State<_AddressSearchSheet> {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();

  List<PlaceResult> _predictions = [];
  bool _searching = false;
  bool _locating = false;
  Timer? _debounce;
  String? _sessionToken;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    if (value.trim().length < 3) {
      setState(() {
        _predictions = [];
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);
    _sessionToken ??= PlacesService.newSessionToken();
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final results = await PlacesService.autocomplete(
        value.trim(),
        sessionToken: _sessionToken,
      );
      if (!mounted) return;
      setState(() {
        _predictions = results;
        _searching = false;
      });
    });
  }

  Future<void> _pickPrediction(PlaceResult p) async {
    HapticFeedback.selectionClick();
    final token = _sessionToken ?? PlacesService.newSessionToken();
    _sessionToken = null;
    setState(() => _searching = true);

    final ll = await PlacesService.getLatLng(p.placeId, sessionToken: token) ??
        await PlacesService.geocodeAddress(p.fullText);
    if (!mounted) return;
    setState(() => _searching = false);

    if (ll == null) {
      _snack('Could not locate that address. Try another one.');
      return;
    }
    Navigator.pop(
      context,
      IntercityPoint(lat: ll.lat, lng: ll.lng, address: p.fullText),
    );
  }

  Future<void> _useCurrentLocation() async {
    if (_locating) return;
    HapticFeedback.lightImpact();
    setState(() => _locating = true);
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (mounted) _snack('Location permission denied');
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      final address = await PlacesService.reverseGeocode(
        pos.latitude,
        pos.longitude,
      );
      if (!mounted) return;
      Navigator.pop(
        context,
        IntercityPoint(
          lat: pos.latitude,
          lng: pos.longitude,
          address: address ?? 'Current location',
        ),
      );
    } catch (_) {
      if (mounted) _snack('Could not get your location');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    _RT.configure(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        height: MediaQuery.of(context).size.height * 0.88,
        decoration: BoxDecoration(
          color: _RT.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(_RT.r24)),
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  const SizedBox(width: 40),
                  Expanded(
                    child: Text(
                      widget.title,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: _RT.textPri,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close_rounded, color: _RT.textPri),
                    tooltip: 'Close',
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _ctrl,
                focusNode: _focus,
                onChanged: _onChanged,
                textInputAction: TextInputAction.search,
                style: TextStyle(color: _RT.textPri, fontSize: 15),
                decoration: InputDecoration(
                  hintText: 'Search city, area or landmark',
                  hintStyle: TextStyle(color: _RT.textHint),
                  prefixIcon: Icon(Icons.search_rounded, color: _RT.textHint),
                  filled: true,
                  fillColor: _RT.surfaceElev,
                  contentPadding: const EdgeInsets.symmetric(vertical: 4),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(26),
                    borderSide: BorderSide(color: _RT.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(26),
                    borderSide: BorderSide(color: _RT.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(26),
                    borderSide: const BorderSide(color: AppColors.blueDeep),
                  ),
                ),
              ),
            ),
            if (_searching) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.only(top: 8),
                children: [
                  if (_predictions.isEmpty && widget.allowCurrentLocation) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                      child: Text(
                        'SUGGESTIONS',
                        style: TextStyle(
                          color: _RT.textHint,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.4,
                        ),
                      ),
                    ),
                    ListTile(
                      onTap: _locating ? null : _useCurrentLocation,
                      leading: _locating
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.near_me_rounded,
                              color: AppColors.blueDeep),
                      title: Text(
                        'Your current location',
                        style: TextStyle(
                          color: _RT.textPri,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                  ..._predictions.map(
                    (p) => ListTile(
                      onTap: () => _pickPrediction(p),
                      leading:
                          Icon(Icons.location_on_outlined, color: _RT.textHint),
                      title: Text(
                        p.mainText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _RT.textPri,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      subtitle: Text(
                        p.secondaryText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: _RT.textSec, fontSize: 12.5),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  SCHEDULE SCREEN — used for both the departure and the return leg
// ══════════════════════════════════════════════════════════════════════════════

class _ScheduleScreen extends StatefulWidget {
  final String title;
  final String note;
  final String nowTitle;
  final String nowSubtitle;
  final String laterTitle;
  final String laterSubtitle;

  /// Whether the "leave now" option is offered at all. The return leg of a
  /// round trip always has a time, so it is off there.
  final bool allowNow;

  /// Earliest selectable moment, and the last selectable day (inclusive).
  final DateTime minimum;
  final DateTime maximum;

  final IntercitySchedule initial;

  const _ScheduleScreen({
    required this.title,
    required this.note,
    required this.allowNow,
    required this.minimum,
    required this.maximum,
    required this.initial,
    this.nowTitle = 'Leave now',
    this.nowSubtitle = 'Request a trip, hop in and go',
    this.laterTitle = 'Reserve for later',
    this.laterSubtitle = 'Book your trip in advance',
  });

  @override
  State<_ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<_ScheduleScreen> {
  late bool _isNow;

  /// Earliest selectable moment, snapped UP to the next wheel step so every
  /// hour offered always has at least one selectable minute.
  late DateTime _min;
  late List<DateTime> _dates; // midnight of each selectable day
  late int _dateIndex;
  late int _hour;
  late int _minute;

  late final FixedExtentScrollController _dateCtrl;
  late final FixedExtentScrollController _hourCtrl;
  late final FixedExtentScrollController _minuteCtrl;

  @override
  void initState() {
    super.initState();

    _min = _ceilToStep(widget.minimum);
    final firstDay = DateTime(_min.year, _min.month, _min.day);
    final lastDay = DateTime(
      widget.maximum.year,
      widget.maximum.month,
      widget.maximum.day,
    );
    // Always offer at least the first day, even if `maximum` is behind it.
    final spanDays = lastDay.difference(firstDay).inDays;
    _dates = List.generate(
      spanDays < 0 ? 1 : spanDays + 1,
      (i) => firstDay.add(Duration(days: i)),
    );

    _isNow = widget.allowNow && widget.initial.isNow;

    // Seed the wheel with the previous selection, clamped into the window.
    var seed = widget.initial.dateTime ?? _min;
    if (seed.isBefore(_min)) seed = _min;
    final maxDt = _dates.last.add(
      Duration(hours: 23, minutes: 60 - _kMinuteStep),
    );
    if (seed.isAfter(maxDt)) seed = maxDt;
    seed = _ceilToStep(seed);
    if (seed.isAfter(maxDt)) seed = maxDt;

    _dateIndex = DateTime(seed.year, seed.month, seed.day)
        .difference(firstDay)
        .inDays
        .clamp(0, _dates.length - 1);
    _hour = seed.hour;
    _minute = seed.minute;
    _clampToMinimum();

    final hours = _availableHours();
    final minutes = _availableMinutes();
    _dateCtrl = FixedExtentScrollController(initialItem: _dateIndex);
    _hourCtrl = FixedExtentScrollController(
        initialItem: hours.indexOf(_hour).clamp(0, hours.length - 1));
    _minuteCtrl = FixedExtentScrollController(
        initialItem: minutes.indexOf(_minute).clamp(0, minutes.length - 1));
  }

  /// Rounds up to the next [_kMinuteStep] boundary. The result is never
  /// earlier than [dt] — leftover seconds carry a minute, so 10:00:30 becomes
  /// 10:05 rather than 10:00. Dart's DateTime normalises overflow, so 23:58
  /// correctly becomes 00:00 the next day.
  DateTime _ceilToStep(DateTime dt) {
    final hasSubMinute =
        dt.second > 0 || dt.millisecond > 0 || dt.microsecond > 0;
    final minute = dt.minute + (hasSubMinute ? 1 : 0);
    return DateTime(
      dt.year,
      dt.month,
      dt.day,
      dt.hour,
      (minute / _kMinuteStep).ceil() * _kMinuteStep,
    );
  }

  bool get _onFirstDay => isSameDay(_dates[_dateIndex], _min);

  // ── Available-range logic: never offer a moment before the minimum ────────

  List<int> _availableHours() {
    if (!_onFirstDay) return List.generate(24, (i) => i);
    // `_min` is already snapped up, so its own hour still has a valid minute.
    return List.generate(24 - _min.hour, (i) => _min.hour + i);
  }

  List<int> _availableMinutes() {
    if (_onFirstDay && _hour == _min.hour) {
      return [for (int m = _min.minute; m < 60; m += _kMinuteStep) m];
    }
    return [for (int m = 0; m < 60; m += _kMinuteStep) m];
  }

  void _clampToMinimum() {
    final hours = _availableHours();
    if (!hours.contains(_hour)) _hour = hours.first;
    final minutes = _availableMinutes();
    if (!minutes.contains(_minute)) _minute = minutes.first;
  }

  /// True while a wheel is being repositioned in code. `jumpToItem` fires
  /// `onSelectedItemChanged` just like a drag does, so without this the sync
  /// would re-enter itself.
  bool _syncing = false;

  void _onDateChanged(int index) {
    if (_syncing || index < 0 || index >= _dates.length) return;
    setState(() {
      _dateIndex = index;
      _clampToMinimum();
    });
    _syncWheels();
  }

  void _onHourChanged(int listIndex) {
    if (_syncing) return;
    final hours = _availableHours();
    if (listIndex < 0 || listIndex >= hours.length) return;
    setState(() {
      _hour = hours[listIndex];
      final minutes = _availableMinutes();
      if (!minutes.contains(_minute)) _minute = minutes.first;
    });
    _syncWheels();
  }

  void _onMinuteChanged(int listIndex) {
    if (_syncing) return;
    final minutes = _availableMinutes();
    if (listIndex < 0 || listIndex >= minutes.length) return;
    setState(() => _minute = minutes[listIndex]);
  }

  /// Re-seats the hour and minute wheels on the selection after a change that
  /// can resize them. Deferred a frame so the wheels have already rebuilt with
  /// their new item counts — jumping past the end of the old list throws.
  void _syncWheels() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncing = true;
      final hours = _availableHours();
      if (_hourCtrl.hasClients && hours.isNotEmpty) {
        _hourCtrl.jumpToItem(hours.indexOf(_hour).clamp(0, hours.length - 1));
      }
      final minutes = _availableMinutes();
      if (_minuteCtrl.hasClients && minutes.isNotEmpty) {
        _minuteCtrl
            .jumpToItem(minutes.indexOf(_minute).clamp(0, minutes.length - 1));
      }
      _syncing = false;
    });
  }

  void _onDone() {
    HapticFeedback.lightImpact();
    if (_isNow) {
      Navigator.pop(context, const IntercitySchedule.now());
      return;
    }
    final d = _dates[_dateIndex];
    var dt = DateTime(d.year, d.month, d.day, _hour, _minute);
    // The wheels are bounded by the floor this screen opened with, but the
    // clock keeps running while the picker is open — take whichever floor is
    // later so a stale selection can never come back as a past time.
    final now = DateTime.now();
    final floor = widget.minimum.isAfter(now) ? widget.minimum : now;
    if (dt.isBefore(floor)) dt = _ceilToStep(floor);
    Navigator.pop(context, IntercitySchedule.at(dt));
  }

  @override
  void dispose() {
    _dateCtrl.dispose();
    _hourCtrl.dispose();
    _minuteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _RT.configure(context);

    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: AppColors.transparent,
      statusBarIconBrightness: Brightness.light,
    ));

    return Scaffold(
      backgroundColor: _RT.bg,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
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
                Align(
                  alignment: Alignment.centerLeft,
                  child: _HeaderIconBtn(
                    icon: Icons.arrow_back_rounded,
                    onTap: () => Navigator.pop(context),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 56),
                  child: Text(
                    widget.title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: SafeArea(
              top: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                    child: Text(
                      widget.note,
                      style: TextStyle(
                        color: _RT.textSec,
                        fontSize: 13.5,
                        height: 1.35,
                      ),
                    ),
                  ),
                  Divider(
                      color: _RT.border, height: 1, indent: 20, endIndent: 20),
                  if (widget.allowNow) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: _radioRow(
                        icon: Icons.access_time_rounded,
                        title: widget.nowTitle,
                        subtitle: widget.nowSubtitle,
                        selected: _isNow,
                        onTap: () => setState(() => _isNow = true),
                      ),
                    ),
                    Divider(
                        color: _RT.border,
                        height: 1,
                        indent: 20,
                        endIndent: 20),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: _radioRow(
                        icon: Icons.calendar_today_rounded,
                        title: widget.laterTitle,
                        subtitle: widget.laterSubtitle,
                        selected: !_isNow,
                        onTap: () => setState(() => _isNow = false),
                      ),
                    ),
                  ],
                  if (!_isNow) ...[
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: _buildWheelPicker(),
                    ),
                  ],
                  const Spacer(),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                        16, 0, 16, MediaQuery.of(context).padding.bottom + 12),
                    child: SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: ElevatedButton(
                        onPressed: _onDone,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _RT.textPri,
                          foregroundColor: _RT.bg,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(_RT.r14),
                          ),
                        ),
                        child: const Text(
                          'Done',
                          style: TextStyle(
                              fontSize: 15.5, fontWeight: FontWeight.w700),
                        ),
                      ),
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

  Widget _radioRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            Icon(icon, size: 20, color: _RT.textPri),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: _RT.textPri,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(color: _RT.textSec, fontSize: 12.5),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            _RadioCircle(selected: selected),
          ],
        ),
      ),
    );
  }

  Widget _buildWheelPicker() {
    final hours = _availableHours();
    final minutes = _availableMinutes();

    return SizedBox(
      height: 220,
      child: Stack(
        children: [
          Center(
            child: Container(
              height: 44,
              margin: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: _RT.surfaceElev,
                borderRadius: BorderRadius.circular(_RT.r12),
              ),
            ),
          ),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: _wheel<DateTime>(
                  controller: _dateCtrl,
                  items: _dates,
                  labelOf: (d) {
                    final now = DateTime.now();
                    if (isSameDay(d, now)) return 'Today';
                    if (isSameDay(d, now.add(const Duration(days: 1)))) {
                      return 'Tomorrow';
                    }
                    return intercityDateLabel(d);
                  },
                  onChanged: _onDateChanged,
                ),
              ),
              Expanded(
                flex: 2,
                child: _wheel<int>(
                  controller: _hourCtrl,
                  items: hours,
                  labelOf: (h) => h.toString().padLeft(2, '0'),
                  onChanged: _onHourChanged,
                ),
              ),
              Expanded(
                flex: 2,
                child: _wheel<int>(
                  controller: _minuteCtrl,
                  items: minutes,
                  labelOf: (m) => m.toString().padLeft(2, '0'),
                  onChanged: _onMinuteChanged,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _wheel<T>({
    required FixedExtentScrollController controller,
    required List<T> items,
    required String Function(T) labelOf,
    required ValueChanged<int> onChanged,
  }) {
    return ListWheelScrollView.useDelegate(
      controller: controller,
      itemExtent: 44,
      diameterRatio: 1.6,
      perspective: 0.003,
      physics: const FixedExtentScrollPhysics(),
      onSelectedItemChanged: onChanged,
      childDelegate: ListWheelChildBuilderDelegate(
        childCount: items.length,
        builder: (context, index) => Center(
          child: Text(
            labelOf(items[index]),
            style: TextStyle(
              color: _RT.textPri,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

class _RadioCircle extends StatelessWidget {
  final bool selected;
  const _RadioCircle({required this.selected});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: _RT.textPri, width: 1.6),
      ),
      child: selected
          ? Center(
              child: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _RT.textPri,
                ),
              ),
            )
          : null,
    );
  }
}

// ── Sub-widgets ────────────────────────────────────────────────────────────

// White-on-navy icon button for the header bar (matches the header pattern
// used on Home / Search / Driver-matching / Saved Places / Help & Support).
class _HeaderIconBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _HeaderIconBtn({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.white.withAlpha(26),
      shape: CircleBorder(
        side: BorderSide(color: AppColors.white.withAlpha(46)),
      ),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 42,
          height: 42,
          child: Icon(icon, color: AppColors.white, size: 15),
        ),
      ),
    );
  }
}

class _HeaderPillBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _HeaderPillBtn({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: AppColors.white.withAlpha(28),
          borderRadius: BorderRadius.circular(_RT.r28),
          border: Border.all(color: AppColors.white.withAlpha(50)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: AppColors.white),
            const SizedBox(width: 5),
            Text(
              label,
              style: const TextStyle(
                color: AppColors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlanTab extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _PlanTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.all(4),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? _RT.blueSoft : AppColors.transparent,
            borderRadius: BorderRadius.circular(_RT.r10),
            border: selected ? Border.all(color: _RT.blue.withAlpha(60)) : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? _RT.blue : _RT.textSec,
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

class _LocationRow extends StatelessWidget {
  final Color dotColor;
  final String label;
  final String? value;
  final String placeholder;
  final String? city;
  final bool busy;
  final VoidCallback onTap;

  const _LocationRow({
    required this.dotColor,
    required this.label,
    required this.value,
    required this.placeholder,
    required this.city,
    required this.busy,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final filled = value != null && value!.isNotEmpty;

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        // Right padding leaves room for the overlaid switch button.
        padding: const EdgeInsets.fromLTRB(14, 12, 62, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 9,
              height: 9,
              margin: const EdgeInsets.only(top: 5),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: filled ? dotColor : _RT.textHint,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      color: _RT.textHint,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    filled ? value! : placeholder,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: filled ? _RT.textPri : _RT.textHint,
                      fontSize: 14,
                      fontWeight: filled ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                  if (city != null && city!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        if (busy)
                          const Padding(
                            padding: EdgeInsets.only(right: 6),
                            child: SizedBox(
                              width: 9,
                              height: 9,
                              child:
                                  CircularProgressIndicator(strokeWidth: 1.6),
                            ),
                          ),
                        Flexible(
                          child: Text(
                            city!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: _RT.textSec,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Swaps pickup and drop. Overlaid on the seam between the two rows.
class _SwitchBtn extends StatelessWidget {
  final bool spinning;
  final VoidCallback onTap;

  const _SwitchBtn({required this.spinning, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedRotation(
        turns: spinning ? 0.5 : 0,
        duration: const Duration(milliseconds: 240),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: _RT.white,
            shape: BoxShape.circle,
            border: Border.all(color: _RT.border),
            boxShadow: [
              BoxShadow(
                color: _RT.overlay.withAlpha(16),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Icon(Icons.swap_vert_rounded, size: 19, color: _RT.textPri),
        ),
      ),
    );
  }
}

/// Departure / return pill on the planner.
class _ScheduleBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? caption;
  final bool highlighted;
  final bool warn;
  final VoidCallback onTap;

  const _ScheduleBtn({
    required this.icon,
    required this.label,
    required this.highlighted,
    required this.onTap,
    this.caption,
    this.warn = false,
  });

  @override
  Widget build(BuildContext context) {
    final accent = warn ? _RT.amber : _RT.blue;
    final active = highlighted || warn;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: active ? accent.withAlpha(24) : _RT.surfaceElev,
          borderRadius: BorderRadius.circular(_RT.r12),
          border: Border.all(
            color: active ? accent.withAlpha(70) : _RT.border,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, size: 17, color: active ? accent : _RT.textSec),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (caption != null)
                    Text(
                      caption!,
                      style: TextStyle(
                        color: _RT.textHint,
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                      ),
                    ),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: active ? accent : _RT.textPri,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: active ? accent : _RT.textHint,
            ),
          ],
        ),
      ),
    );
  }
}

class _DestinationCard extends StatelessWidget {
  final _PopularDestination destination;
  final List<Color> gradient;
  final IconData icon;
  final VoidCallback onTap;

  const _DestinationCard({
    required this.destination,
    required this.gradient,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 160,
        decoration: BoxDecoration(
          color: _RT.surfaceElev,
          borderRadius: BorderRadius.circular(_RT.r16),
          border: Border.all(color: _RT.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 96,
              width: double.infinity,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: gradient,
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: Icon(icon, color: AppColors.white, size: 30),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      destination.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _RT.textPri,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Icon(Icons.near_me_rounded,
                            size: 11, color: _RT.textHint),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            // Straight-line, so approximate — the exact road
                            // distance lands once the route is drawn.
                            '${destination.cityName} · '
                            '~${destination.km.round()} km',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: _RT.textSec,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Icon(Icons.arrow_forward_rounded,
                            size: 13, color: _RT.textSec),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrustBadge extends StatelessWidget {
  final IconData icon;
  final String label;

  const _TrustBadge({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Icon(icon, color: _RT.textPri, size: 22),
        const SizedBox(height: 6),
        Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: _RT.textSec,
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            height: 1.2,
          ),
        ),
      ],
    );
  }
}
