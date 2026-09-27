/// The single definition of a ride's lifecycle state.
///
/// Before this existed, `home_screen`, `driver_matching_screen` and
/// `live_tracking_screen` each carried their own list of status strings and
/// they disagreed: live tracking recognised five values where the other two
/// recognised nine, so an `ACCEPTED` or `STARTED` ride reached live tracking as
/// an unrecognised status and its close-out path could resolve that as "no
/// longer active" — showing the rider a cancelled screen for a running ride.
///
/// The wire values below are taken from what the app already reads. There is no
/// backend schema in this repo to check them against, so a status the client
/// has never referenced will still arrive as [RideStatus.unknown]; that member
/// is deliberate, not a fallback to be optimised away.
enum RideStatus {
  /// Looking for a driver. No driver on the ride yet.
  searching,

  /// A driver has taken the ride and is on the way to pickup.
  driverAssigned,

  /// The driver is waiting at the pickup point; the rider is not aboard yet.
  driverArrived,

  /// The rider is aboard and the trip is running.
  ongoing,

  completed,
  cancelled,

  /// Something the client does not know about. Treated as *live* — never as
  /// finished — because guessing "ended" on an unrecognised value is what
  /// stranded riders on a cancelled screen mid-ride.
  unknown;

  /// Wire values, grouped. Compared case-insensitively against `status`.
  static const _wire = <RideStatus, Set<String>>{
    RideStatus.searching: {'SEARCHING', 'PENDING', 'REQUESTED'},
    RideStatus.driverAssigned: {'DRIVER_ASSIGNED', 'ACCEPTED'},
    RideStatus.driverArrived: {'DRIVER_ARRIVED'},
    RideStatus.ongoing: {'ONGOING', 'IN_PROGRESS', 'STARTED'},
    RideStatus.completed: {'COMPLETED'},
    // Both spellings are in use.
    RideStatus.cancelled: {'CANCELLED', 'CANCELED'},
  };

  static RideStatus parse(String? raw) {
    final key = raw?.trim().toUpperCase();
    if (key == null || key.isEmpty) return RideStatus.unknown;
    for (final entry in _wire.entries) {
      if (entry.value.contains(key)) return entry.key;
    }
    return RideStatus.unknown;
  }

  /// The ride is over, one way or the other. Only these two end a ride —
  /// [unknown] explicitly does not.
  bool get isTerminal =>
      this == RideStatus.completed || this == RideStatus.cancelled;

  /// A driver is on the job: assigned, waiting at pickup, or driving.
  ///
  /// This is what decides whether the rider belongs on live tracking rather
  /// than the matching radar.
  bool get hasDriver =>
      this == RideStatus.driverAssigned ||
      this == RideStatus.driverArrived ||
      this == RideStatus.ongoing;

  /// The trip itself is under way — the rider is aboard, so the map should be
  /// routing to the drop, not the pickup.
  ///
  /// [driverArrived] is deliberately excluded: the driver is at the pickup
  /// point but the rider has not boarded.
  bool get isUnderway => this == RideStatus.ongoing;
}
