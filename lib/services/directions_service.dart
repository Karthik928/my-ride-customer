import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;

import '../core/env.dart';
import '../core/polyline.dart';
import '../core/route_geometry.dart';

/// A driving route, at road resolution.
class DrivingRoute {
  /// Never empty. A single point when the origin is already at the
  /// destination.
  final List<LatLng> points;
  final double distanceMeters;
  final double durationSeconds;

  const DrivingRoute({
    required this.points,
    required this.distanceMeters,
    required this.durationSeconds,
  });

  /// Where the route begins: the origin as Google moved it onto the nearest
  /// road. For a vehicle, that is where it is actually driving.
  LatLng get start => points.first;

  /// Nothing left to drive — the vehicle is already where it is going.
  bool get isArrival => points.length < 2 || distanceMeters < 15;
}

class DirectionsService {
  DirectionsService._();

  /// A driving route from [origin] to [destination], or null when Google has
  /// none to give (no key, no route, no network).
  ///
  /// The geometry is stitched from each step's own polyline, not taken from
  /// `overview_polyline`. The overview is simplified for display and cuts
  /// corners — straight through the buildings on a bend — so a vehicle snapped
  /// onto it ends up off the road. The steps follow the road itself.
  ///
  /// An origin already at the destination still gets a route: one point, zero
  /// metres. Google has moved that point onto the road, which is exactly where
  /// a vehicle waiting at a pickup should be drawn.
  static Future<DrivingRoute?> fetch(LatLng origin, LatLng destination) async {
    try {
      final url = Uri.parse(
        'https://maps.googleapis.com/maps/api/directions/json'
        '?origin=${origin.latitude},${origin.longitude}'
        '&destination=${destination.latitude},${destination.longitude}'
        '&mode=driving'
        '&key=${Env.googleMapsKey}',
      );
      final res = await http.get(url).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      return parse(jsonDecode(res.body));
    } catch (e) {
      if (kDebugMode) debugPrint('Directions error: $e');
      return null;
    }
  }

  /// Reads a Directions API response body. Null when it holds no route.
  @visibleForTesting
  static DrivingRoute? parse(dynamic data) {
    final routes = data is Map ? data['routes'] : null;
    if (routes is! List || routes.isEmpty || routes.first is! Map) return null;

    final route = routes.first as Map;
    final legs = route['legs'];
    if (legs is! List || legs.isEmpty) return null;

    final points = <LatLng>[];
    var meters = 0.0, seconds = 0.0;

    void add(LatLng p) {
      // Each step starts where the last one ended, and a leg's precise start
      // sits a hair from its polyline's rounded one. Either way the repeat is
      // skipped: a sub-metre segment has no meaningful direction, and it is
      // the one a vehicle at the start of the route would be turned to face.
      if (points.isEmpty || RouteGeometry.distanceMeters(points.last, p) > 1) {
        points.add(p);
      }
    }

    for (final leg in legs.whereType<Map>()) {
      meters += _num(leg['distance']?['value']);
      seconds += _num(leg['duration']?['value']);

      final start = _latLng(leg['start_location']);
      if (start != null) add(start);

      final steps = leg['steps'];
      if (steps is List) {
        for (final step in steps.whereType<Map>()) {
          final encoded = step['polyline']?['points']?.toString() ?? '';
          if (encoded.isEmpty) continue;
          PolylineCodec.decode(encoded).forEach(add);
        }
      }

      final end = _latLng(leg['end_location']);
      if (end != null) add(end);
    }

    // Steps and leg ends both missing: the overview is still better than
    // nothing.
    if (points.isEmpty) {
      final overview = route['overview_polyline']?['points']?.toString();
      if (overview != null && overview.isNotEmpty) {
        PolylineCodec.decode(overview).forEach(add);
      }
    }
    if (points.isEmpty) return null;

    return DrivingRoute(
      points: points,
      distanceMeters: meters,
      durationSeconds: seconds,
    );
  }

  static LatLng? _latLng(dynamic v) {
    if (v is! Map) return null;
    final lat = v['lat'], lng = v['lng'];
    if (lat is! num || lng is! num) return null;
    return LatLng(lat.toDouble(), lng.toDouble());
  }

  static double _num(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? '') ?? 0;
  }
}
