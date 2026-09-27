import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'route_geometry.dart';

/// How far a ride has got through its extra pickups.
///
/// A ride can collect riders at more than one pickup, but the backend keeps a
/// single `pickupStatus`, and that only ever describes the first. Whether the
/// driver has been to the others is read off where the driver is: once the
/// trip is under way, reaching the next pickup counts as having collected
/// there.
///
/// The background service makes the same call from its own polls, in
/// `StopProgress.kt`. Keep the two in step, or the notification and the
/// tracking screen will disagree about where the car is going.
abstract final class StopProgress {
  /// Within this of a pickup is "at" it: room for GPS drift, and for a pin
  /// dropped on a building while the car stops on the road outside.
  static const double reachMeters = 150;

  /// Never less than this, however close together the stops are.
  static const double minReachMeters = 40;

  /// How close to [stop] counts as reaching it, coming from [previous].
  ///
  /// At most half the gap between the two, so a second pickup just down the
  /// road from the first is not marked collected the moment the trip starts.
  static double reachRadius(LatLng previous, LatLng stop) =>
      (RouteGeometry.distanceMeters(previous, stop) / 2)
          .clamp(minReachMeters, reachMeters)
          .toDouble();

  /// [reached], moved past every extra pickup a driver at [driver] has now
  /// reached. [first] is the first pickup and [extras] the ones after it, in
  /// the order they are collected. Never goes backwards.
  static int advance({
    required int reached,
    required LatLng first,
    required List<LatLng> extras,
    required LatLng driver,
  }) {
    var next = reached;
    while (next < extras.length) {
      final previous = next == 0 ? first : extras[next - 1];
      final stop = extras[next];
      if (RouteGeometry.distanceMeters(driver, stop) >
          reachRadius(previous, stop)) {
        break;
      }
      next++;
    }
    return next;
  }
}
