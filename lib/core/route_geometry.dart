import 'dart:math' as math;

import 'package:google_maps_flutter/google_maps_flutter.dart';

/// Pure geometry over a drawn route: where a GPS fix belongs on it, which way
/// the road runs there, and how much of it is left.
///
/// Everything here works in plain metres over spans of a city — equirectangular
/// maths, accurate to centimetres at that scale — so none of it needs a
/// geodesy library.
class RouteGeometry {
  const RouteGeometry._();

  static const double _earthRadiusM = 6371000.0;

  /// Compass bearing from [a] to [b], 0–360.
  static double bearing(LatLng a, LatLng b) {
    final lat1 = a.latitude * math.pi / 180;
    final lat2 = b.latitude * math.pi / 180;
    final dLng = (b.longitude - a.longitude) * math.pi / 180;
    final y = math.sin(dLng) * math.cos(lat2);
    final x = math.cos(lat1) * math.sin(lat2) -
        math.sin(lat1) * math.cos(lat2) * math.cos(dLng);
    return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
  }

  static double distanceMeters(LatLng a, LatLng b) {
    final latRad = (a.latitude + b.latitude) / 2 * math.pi / 180;
    final dx = (b.longitude - a.longitude) * math.pi / 180 * math.cos(latRad);
    final dy = (b.latitude - a.latitude) * math.pi / 180;
    return math.sqrt(dx * dx + dy * dy) * _earthRadiusM;
  }

  /// Total length of [route].
  static double lengthMeters(List<LatLng> route) {
    var total = 0.0;
    for (var i = 0; i < route.length - 1; i++) {
      total += distanceMeters(route[i], route[i + 1]);
    }
    return total;
  }

  /// Projects [raw] onto the nearest segment of [route], so a vehicle marker
  /// rides the road instead of sitting in whichever building the GPS fix
  /// landed in. Null when there is no route to project onto.
  static RouteFix? snap(LatLng raw, List<LatLng> route) {
    if (route.length < 2) return null;

    // Longitude degrees shrink with latitude; compressing them lets the whole
    // projection run in plain 2-D over the short spans of one segment.
    final latScale = math.cos(raw.latitude * math.pi / 180);
    if (latScale.abs() < 1e-6) return null;

    var bestDistSq = double.infinity;
    LatLng? bestPoint;
    var bestSegment = 0;

    final px = raw.longitude * latScale, py = raw.latitude;

    for (var i = 0; i < route.length - 1; i++) {
      final a = route[i], b = route[i + 1];
      final ax = a.longitude * latScale, ay = a.latitude;
      final bx = b.longitude * latScale, by = b.latitude;

      final dx = bx - ax, dy = by - ay;
      final lenSq = dx * dx + dy * dy;
      if (lenSq == 0) continue; // duplicate point — no direction to read

      final t = (((px - ax) * dx + (py - ay) * dy) / lenSq).clamp(0.0, 1.0);
      final cx = ax + dx * t, cy = ay + dy * t;
      final ddx = px - cx, ddy = py - cy;
      final distSq = ddx * ddx + ddy * ddy;

      if (distSq < bestDistSq) {
        bestDistSq = distSq;
        bestPoint = LatLng(cy, cx / latScale);
        bestSegment = i;
      }
    }

    if (bestPoint == null) return null;
    return RouteFix(
      position: bestPoint,
      segment: bestSegment,
      heading: bearing(route[bestSegment], route[bestSegment + 1]),
      offsetMeters: distanceMeters(raw, bestPoint),
    );
  }

  /// What is left of [route] from [fix] on — the line still to be driven,
  /// starting exactly where the vehicle is.
  static List<LatLng> remaining(List<LatLng> route, RouteFix fix) {
    if (fix.segment + 1 >= route.length) return [fix.position];
    return [fix.position, ...route.sublist(fix.segment + 1)];
  }

  /// Length of [remaining].
  static double remainingMeters(List<LatLng> route, RouteFix fix) =>
      lengthMeters(remaining(route, fix));

  /// The way a vehicle at [fix] is facing: toward the point [lookAhead] metres
  /// further along the road.
  ///
  /// Steadier than the direction of the one segment it is on, which can be a
  /// metre long at a junction and point anywhere.
  static double headingAhead(
    List<LatLng> route,
    RouteFix fix, {
    double lookAhead = 15,
  }) {
    final ahead = remaining(route, fix);
    var travelled = 0.0;
    for (var i = 0; i < ahead.length - 1; i++) {
      travelled += distanceMeters(ahead[i], ahead[i + 1]);
      if (travelled >= lookAhead) return bearing(fix.position, ahead[i + 1]);
    }
    return ahead.length >= 2 ? bearing(fix.position, ahead.last) : fix.heading;
  }
}

/// Where a raw fix belongs on a route.
class RouteFix {
  /// The point on the route closest to the fix.
  final LatLng position;

  /// Index of the segment [position] lies on: between `route[segment]` and
  /// `route[segment + 1]`.
  final int segment;

  /// Direction the road runs at [position] — the way the vehicle is facing.
  final double heading;

  /// How far the raw fix was from the route.
  final double offsetMeters;

  const RouteFix({
    required this.position,
    required this.segment,
    required this.heading,
    required this.offsetMeters,
  });
}

/// "850 m", "4.2 km", "12 km".
String formatDistance(double meters) {
  if (meters < 950) return '${(meters / 50).round() * 50} m';
  final km = meters / 1000;
  return km < 10 ? '${km.toStringAsFixed(1)} km' : '${km.round()} km';
}

/// "1 min", "12 min", "1 hr 5 min". Never "0 min" — under a minute is
/// still "1 min" to a rider watching for a car.
String formatDuration(double seconds) {
  final minutes = math.max(1, (seconds / 60).ceil());
  if (minutes < 60) return '$minutes min';
  final h = minutes ~/ 60, m = minutes % 60;
  return m == 0 ? '$h hr' : '$h hr $m min';
}
