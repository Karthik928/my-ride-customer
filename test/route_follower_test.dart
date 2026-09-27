import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:myride/core/route_geometry.dart';
import 'package:myride/services/directions_service.dart';
import 'package:myride/services/route_follower.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// An L-shaped road: ~550 m east, then ~550 m north to the pickup.
const _roadStart = LatLng(17.4400, 78.3748);
const _corner = LatLng(17.4400, 78.3800);
const _pickup = LatLng(17.4450, 78.3800);
const _road = DrivingRoute(
  points: [_roadStart, _corner, _pickup],
  distanceMeters: 1100,
  durationSeconds: 300,
);

/// A GPS fix ~30 m south of the road — inside the buildings beside it.
const _rawInBuilding = LatLng(17.43973, 78.3748);

class _FakeDirections {
  final List<(LatLng, LatLng)> calls = [];
  DrivingRoute? Function(LatLng origin, LatLng destination) answer;
  Completer<void>? gate;

  _FakeDirections(this.answer);

  Future<DrivingRoute?> call(LatLng origin, LatLng destination) async {
    calls.add((origin, destination));
    if (gate != null) await gate!.future;
    return answer(origin, destination);
  }
}

void main() {
  late _FakeDirections directions;
  late DateTime now;
  late RouteFollower follower;

  setUp(() {
    directions = _FakeDirections((_, __) => _road);
    now = DateTime(2026, 9, 25, 10);
    follower = RouteFollower(fetch: directions.call, now: () => now);
  });

  test('puts the car where the fresh route begins, not at the raw fix',
      () async {
    final progress = await follower.update(_rawInBuilding, _pickup);

    expect(progress.onRoad, isTrue);
    expect(progress.position, _roadStart);
    expect(progress.metersLeft, closeTo(1100, 20));
    expect(progress.secondsLeft, closeTo(300, 10));
    expect(progress.ahead!.first, _roadStart);
    expect(progress.heading, closeTo(90, 2)); // facing east, along the road
  });

  test('moves the car along the route without asking again', () async {
    await follower.update(_rawInBuilding, _pickup);

    // A fix just off the north leg, 10 s later.
    now = now.add(const Duration(seconds: 10));
    final progress =
        await follower.update(const LatLng(17.4430, 78.37985), _pickup);

    expect(directions.calls, hasLength(1));
    expect(progress.position.longitude, closeTo(78.3800, 1e-6));
    expect(progress.metersLeft, closeTo(220, 15));
    expect(progress.heading, closeTo(0, 2)); // facing north
  });

  test('asks again when the car leaves the route', () async {
    await follower.update(_rawInBuilding, _pickup);
    await follower.update(const LatLng(17.4300, 78.3600), _pickup);

    expect(directions.calls, hasLength(2));
  });

  test('asks again once the route is old', () async {
    await follower.update(_rawInBuilding, _pickup);
    now = now.add(const Duration(seconds: 46));
    await follower.update(_rawInBuilding, _pickup);

    expect(directions.calls, hasLength(2));
  });

  test('asks again for a new destination', () async {
    await follower.update(_rawInBuilding, _pickup);
    await follower.update(_rawInBuilding, const LatLng(17.4500, 78.3900));

    expect(directions.calls, hasLength(2));
  });

  test('a car already at the stop is on the road, zero metres away',
      () async {
    const roadside = LatLng(17.4435384, 78.3772772);
    directions.answer = (_, __) => const DrivingRoute(
          points: [roadside],
          distanceMeters: 0,
          durationSeconds: 0,
        );

    final progress =
        await follower.update(const LatLng(17.4435, 78.3772), roadside);

    expect(progress.onRoad, isTrue);
    expect(progress.position, roadside);
    expect(progress.metersLeft, 0);
    expect(progress.arriving, isTrue);
    expect(progress.ahead, isNull);
  });

  test('with no route at all, measures in a straight line and retries',
      () async {
    directions.answer = (_, __) => null;

    final progress = await follower.update(_rawInBuilding, _pickup);

    expect(progress.onRoad, isFalse);
    expect(progress.position, _rawInBuilding);
    expect(
      progress.metersLeft,
      closeTo(RouteGeometry.distanceMeters(_rawInBuilding, _pickup), 1),
    );
    expect(progress.secondsLeft, isNull);

    await follower.update(_rawInBuilding, _pickup);
    expect(directions.calls, hasLength(2));
  });

  test('two updates at once share one request', () async {
    directions.gate = Completer<void>();

    final first = follower.update(_rawInBuilding, _pickup);
    final second = follower.update(_rawInBuilding, _pickup);
    directions.gate!.complete();

    final results = await Future.wait([first, second]);
    expect(directions.calls, hasLength(1));
    // Neither fell back to the raw fix while the other was waiting.
    expect(results.every((p) => p.position == _roadStart), isTrue);
  });

  group('DirectionsService.parse', () {
    test('keeps a zero-length route, on the road', () {
      final route = DirectionsService.parse({
        'status': 'OK',
        'routes': [
          {
            'legs': [
              {
                'distance': {'text': '1 m', 'value': 0},
                'duration': {'text': '1 min', 'value': 0},
                'start_location': {'lat': 17.4435384, 'lng': 78.3772772},
                'end_location': {'lat': 17.4435384, 'lng': 78.3772772},
                'steps': [
                  {
                    'polyline': {'points': 'c}miB_ak}M'},
                  },
                ],
              },
            ],
          },
        ],
      })!;

      expect(route.points, hasLength(1));
      expect(route.start, const LatLng(17.4435384, 78.3772772));
      expect(route.isArrival, isTrue);
    });

    test('has nothing to say about no routes', () {
      expect(DirectionsService.parse({'routes': []}), isNull);
      expect(DirectionsService.parse({'status': 'REQUEST_DENIED'}), isNull);
    });
  });
}
