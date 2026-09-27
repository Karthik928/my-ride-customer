import 'ride_status.dart';

/// Why the rider called a ride off, as picked in the cancel sheet.
///
/// [code] is what the backend is sent — stable and never shown. [label] is
/// what the rider reads, and is free to be reworded; it must never be sent,
/// or two wordings of one reason would reach the backend as two reasons.
///
/// A reason offered both before and after a driver is assigned (found another
/// ride) is one member with one code, so it counts the same either way.
enum CancelReason {
  // ── Before a driver is assigned ─────────────────────────────
  waitTooLong('WAIT_TOO_LONG', 'Wait time too long / ETA too high'),
  fareTooHigh('FARE_TOO_HIGH', 'Price/fare too high'),
  changedMind('CHANGED_MIND', 'Changed my mind / no longer need the ride'),
  wrongPickupOrVehicle(
    'WRONG_PICKUP_OR_VEHICLE',
    'Entered wrong pickup location or vehicle type',
  ),

  // ── After a driver has accepted ─────────────────────────────
  driverDelayed('DRIVER_DELAYED', 'Driver is taking too long / too far away'),
  driverAskedToCancel('DRIVER_ASKED_TO_CANCEL', 'Driver asked me to cancel'),
  wrongPickupLocation('WRONG_PICKUP_LOCATION', 'Wrong pickup location'),
  changeOfPlans('CHANGE_OF_PLANS', 'Change of plans'),
  safetyConcern('SAFETY_CONCERN', 'Safety concern'),

  // ── Both ────────────────────────────────────────────────────
  foundAnotherRide('FOUND_ANOTHER_RIDE', 'Found another ride'),

  /// Free text. Its [code] is never sent — the rider's own words are, see
  /// [toWire].
  other('OTHER', 'Other');

  const CancelReason(this.code, this.label);

  final String code;
  final String label;

  /// Offered while the ride is still being matched, in display order.
  static const List<CancelReason> beforeDriver = [
    waitTooLong,
    fareTooHigh,
    changedMind,
    foundAnotherRide,
    wrongPickupOrVehicle,
    other,
  ];

  /// Offered once a driver has accepted and before pickup, in display order.
  static const List<CancelReason> afterDriver = [
    driverDelayed,
    driverAskedToCancel,
    wrongPickupLocation,
    foundAnotherRide,
    changeOfPlans,
    safetyConcern,
    other,
  ];

  /// Whether a ride in [status] is still waiting for a driver.
  ///
  /// Only [RideStatus.searching] is. Everything else — a status this build
  /// does not recognise included — is treated as having a driver: offering
  /// "Safety concern" where it does not apply is harmless, withholding it
  /// where it does is not.
  static bool isBeforeDriver(RideStatus status) =>
      status == RideStatus.searching;

  /// The reasons to offer for a ride currently in [status].
  static List<CancelReason> forStatus(RideStatus status) =>
      isBeforeDriver(status) ? beforeDriver : afterDriver;

  /// What goes in the cancel request's `reason` field: the [code], or for
  /// [other] the rider's own words, trimmed.
  String toWire({String otherText = ''}) =>
      this == other ? otherText.trim() : code;

  /// A stored `cancellationReason`, as the rider should read it.
  ///
  /// The backend hands back whatever it was sent, so a reason picked in the
  /// sheet returns as its code. Anything that is not one of ours — free text,
  /// a driver's or the system's own reason — is shown as it came.
  static String describe(String raw) {
    final value = raw.trim();
    for (final reason in values) {
      if (reason.code == value) return reason.label;
    }
    return raw;
  }
}
