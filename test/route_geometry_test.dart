import 'package:flutter_test/flutter_test.dart';
import 'package:myride/core/route_geometry.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// An L-shaped road in Hyderabad: ~550 m east, then ~550 m north.
const _corner = LatLng(17.4400, 78.3800);
const _route = [
  LatLng(17.4400, 78.3748),
  _corner,
  LatLng(17.4450, 78.3800),
];

void main() {
  group('RouteGeometry.snap', () {
    test('puts a fix beside the road back on it', () {
      // ~30 m south of the east-west leg, a third of the way along.
      const raw = LatLng(17.43973, 78.3766);
      final fix = RouteGeometry.snap(raw, _route)!;

      expect(fix.segment, 0);
      expect(fix.position.latitude, closeTo(17.4400, 1e-6));
      expect(fix.position.longitude, closeTo(78.3766, 1e-6));
      expect(fix.offsetMeters, closeTo(30, 2));
      // Driving east.
      expect(fix.heading, closeTo(90, 1));
    });

    test('a fix inside the bend belongs to the nearer leg', () {
      // Just west of the north-south leg, well past the corner.
      const raw = LatLng(17.4440, 78.37985);
      final fix = RouteGeometry.snap(raw, _route)!;

      expect(fix.segment, 1);
      expect(fix.position.longitude, closeTo(78.3800, 1e-6));
      // Driving north.
      expect(fix.heading, closeTo(0, 1));
    });

    test('needs at least one segment', () {
      expect(RouteGeometry.snap(_corner, const [_corner]), isNull);
      expect(RouteGeometry.snap(_corner, const []), isNull);
    });
  });

  group('RouteGeometry.remaining', () {
    test('starts under the car and keeps every later point', () {
      const raw = LatLng(17.4400, 78.3774); // halfway along the first leg
      final fix = RouteGeometry.snap(raw, _route)!;
      final ahead = RouteGeometry.remaining(_route, fix);

      expect(ahead.first, fix.position);
      expect(ahead.sublist(1), [_corner, _route.last]);
    });

    test('shrinks as the car moves along', () {
      final total = RouteGeometry.lengthMeters(_route);
      final halfway = RouteGeometry.remainingMeters(
        _route,
        RouteGeometry.snap(const LatLng(17.4400, 78.3800), _route)!,
      );

      expect(halfway, lessThan(total));
      expect(halfway, closeTo(total / 2, 30));
    });
  });

  group('formatting', () {
    test('distance', () {
      expect(formatDistance(120), '100 m');
      expect(formatDistance(860), '850 m');
      expect(formatDistance(4210), '4.2 km');
      expect(formatDistance(12400), '12 km');
    });

    test('duration never says zero', () {
      expect(formatDuration(0), '1 min');
      expect(formatDuration(20), '1 min');
      expect(formatDuration(12 * 60), '12 min');
      expect(formatDuration(60 * 60), '1 hr');
      expect(formatDuration(65 * 60), '1 hr 5 min');
    });
  });
}
