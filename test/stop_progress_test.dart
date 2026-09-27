import 'package:flutter_test/flutter_test.dart';
import 'package:myride/core/route_geometry.dart';
import 'package:myride/core/stop_progress.dart';
import 'package:myride/services/ride_background_service.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

// RIDE592798, as the active-ride endpoint sent it: pickup 1 in Bachupally,
// pickup 2 on Hitech City Road, the drop in Kukatpally — which lies between
// the two pickups, so "closer to the drop" says nothing about progress.
const _pickup1 = LatLng(17.544147, 78.3642149);
const _pickup2 = LatLng(17.4503676, 78.38104539999999);
const _drop = LatLng(17.4929968, 78.3911945);

/// [from], moved [metres] due north.
LatLng _north(LatLng from, double metres) =>
    LatLng(from.latitude + metres / 111195, from.longitude);

int _advance(LatLng driver, {int reached = 0, LatLng first = _pickup1}) =>
    StopProgress.advance(
      reached: reached,
      first: first,
      extras: const [_pickup2],
      driver: driver,
    );

void main() {
  group('StopProgress.advance', () {
    test('the trip starting at pickup 1 has not reached pickup 2', () {
      // The driver's position in the sample, seconds after the start.
      expect(_advance(const LatLng(17.5441393, 78.3642143)), 0);
    });

    test('passing near the drop on the way does not count', () {
      expect(_advance(_north(_drop, 20)), 0);
    });

    test('pulling up at pickup 2 counts', () {
      expect(_advance(_north(_pickup2, 100)), 1);
    });

    test('still some way off does not', () {
      expect(_advance(_north(_pickup2, 300)), 0);
    });

    test('never goes backwards once the driver has moved on', () {
      expect(_advance(_drop, reached: 1), 1);
    });

    test('pickups close together shrink the radius', () {
      // 80 m apart: the radius is half that, floored at 40 m, so the start at
      // pickup 1 is not mistaken for having reached pickup 2.
      final first = _north(_pickup2, 80);
      expect(_advance(first, first: first), 0);
      expect(_advance(_north(_pickup2, 30), first: first), 1);
    });
  });

  group('StopProgress.reachRadius', () {
    test('is capped for stops far apart', () {
      expect(StopProgress.reachRadius(_pickup1, _pickup2), 150);
    });

    test('is half the gap for stops close together', () {
      final near = _north(_pickup2, 200);
      expect(
        StopProgress.reachRadius(near, _pickup2),
        closeTo(RouteGeometry.distanceMeters(near, _pickup2) / 2, 0.01),
      );
    });
  });

  group('RideBackgroundEvent.pickupsReached', () {
    test('comes across from the service', () {
      final event = RideBackgroundEvent.fromMap({
        'event': 'update',
        'rideId': '6ab69a66cb5f4eb5c9646eaa',
        'status': 'ONGOING',
        'pickupsReached': 1,
      });
      expect(event?.pickupsReached, 1);
    });

    test('is 0 when the service sends none', () {
      final event = RideBackgroundEvent.fromMap({'event': 'update'});
      expect(event?.pickupsReached, 0);
    });
  });
}
