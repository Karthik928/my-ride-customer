import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../core/route_geometry.dart';
import 'directions_service.dart';

/// Where a followed vehicle is, on the road, and how much is left.
class RouteProgress {
  /// Where to draw the vehicle: on the road whenever there is a road route.
  final LatLng position;

  /// The way the road runs there, or null with no route to read it from.
  final double? heading;

  /// The road still to drive, starting under the vehicle. Null when there is
  /// no road route, or nothing left of it.
  final List<LatLng>? ahead;

  /// Along the road — or, when [onRoad] is false, in a straight line.
  final double metersLeft;

  /// Null when unknown: a straight line says nothing about time.
  final double? secondsLeft;

  /// Whether [position] and [metersLeft] come from a road route.
  final bool onRoad;

  const RouteProgress({
    required this.position,
    required this.metersLeft,
    required this.onRoad,
    this.heading,
    this.ahead,
    this.secondsLeft,
  });

  /// Close enough that "N minutes away" would be wrong.
  bool get arriving => metersLeft < 50;
}

/// Keeps a moving vehicle on the road.
///
/// Fetches a driving route from the vehicle to where it is heading, and then
/// moves the vehicle along that route on each update instead of asking again —
/// a new route only when the vehicle leaves this one, the destination changes,
/// or the route is old enough that its traffic has gone stale.
///
/// A raw GPS fix is never where the vehicle is drawn while a route exists. A
/// fresh route begins at the fix as Google moved it onto the road, so that is
/// where the vehicle goes; after that, each fix is projected onto the route.
class RouteFollower {
  final Duration maxAge;

  /// A fix this far from the route means the vehicle took another road.
  final double offRouteMeters;

  final Future<DrivingRoute?> Function(LatLng, LatLng) _fetch;
  final DateTime Function() _now;

  RouteFollower({
    this.maxAge = const Duration(seconds: 45),
    this.offRouteMeters = 40,
    Future<DrivingRoute?> Function(LatLng origin, LatLng destination)? fetch,
    DateTime Function()? now,
  })  : _fetch = fetch ?? DirectionsService.fetch,
        _now = now ?? DateTime.now;

  DrivingRoute? _route;
  LatLng? _destination;
  DateTime? _fetchedAt;

  Future<DrivingRoute?>? _inFlight;
  LatLng? _inFlightFor;

  /// The route currently being followed, if any.
  DrivingRoute? get route => _route;

  /// Forgets the route — for when the vehicle is no longer being followed.
  void reset() {
    _route = null;
    _destination = null;
    _fetchedAt = null;
  }

  Future<RouteProgress> update(LatLng raw, LatLng destination) async {
    if (_destination != destination) {
      _destination = destination;
      _route = null;
      _fetchedAt = null;
    }

    var route = _route;
    final fetchedAt = _fetchedAt;
    final stale =
        fetchedAt == null || _now().difference(fetchedAt) > maxAge;

    if (stale || route == null || _distanceFrom(route, raw) > offRouteMeters) {
      final fetched = await _request(raw, destination);
      // A newer update moved on to another destination while this waited.
      if (_destination != destination) return _straight(raw, destination);

      if (fetched != null) {
        _route = route = fetched;
        _fetchedAt = _now();
        return _along(fetched, fetched.start);
      }
      // Try again on the next update rather than waiting out the max age.
      _fetchedAt = null;
    }

    if (route != null && _distanceFrom(route, raw) <= offRouteMeters) {
      return _along(route, raw);
    }
    return _straight(raw, destination);
  }

  /// Progress of a vehicle at [at], which is known to be on [route].
  RouteProgress _along(DrivingRoute route, LatLng at) {
    if (route.isArrival) {
      return RouteProgress(
        position: route.start,
        metersLeft: 0,
        secondsLeft: 0,
        onRoad: true,
      );
    }

    final fix = RouteGeometry.snap(at, route.points)!;
    final ahead = RouteGeometry.remaining(route.points, fix);
    final meters = RouteGeometry.lengthMeters(ahead);
    // Directions gives one duration for the whole route; the part still to
    // drive takes its share of it.
    final seconds = route.distanceMeters > 0
        ? route.durationSeconds * meters / route.distanceMeters
        : route.durationSeconds;

    return RouteProgress(
      position: fix.position,
      heading: RouteGeometry.headingAhead(route.points, fix),
      ahead: ahead.length >= 2 ? ahead : null,
      metersLeft: meters,
      secondsLeft: seconds,
      onRoad: true,
    );
  }

  RouteProgress _straight(LatLng raw, LatLng destination) => RouteProgress(
        position: raw,
        metersLeft: RouteGeometry.distanceMeters(raw, destination),
        onRoad: false,
      );

  /// How far [raw] is from [route]'s road.
  static double _distanceFrom(DrivingRoute route, LatLng raw) {
    if (route.isArrival) return RouteGeometry.distanceMeters(raw, route.start);
    return RouteGeometry.snap(raw, route.points)?.offsetMeters ??
        double.infinity;
  }

  /// One request at a time per destination. The poll and the map coming up
  /// both ask on first load; before this, the second saw no route yet and
  /// drew the vehicle at its raw fix — often inside a building.
  Future<DrivingRoute?> _request(LatLng origin, LatLng destination) {
    final pending = _inFlight;
    if (pending != null && _inFlightFor == destination) return pending;

    _inFlightFor = destination;
    final request = _fetchSafely(origin, destination);
    _inFlight = request;
    request.whenComplete(() {
      if (identical(_inFlight, request)) _inFlight = null;
    });
    return request;
  }

  /// Never throws: a failed fetch is just no route this time.
  Future<DrivingRoute?> _fetchSafely(LatLng origin, LatLng destination) async {
    try {
      return await _fetch(origin, destination);
    } catch (_) {
      return null;
    }
  }
}
