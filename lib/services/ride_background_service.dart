import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/env.dart';
import '../models/ride_status.dart';
import 'storage_service.dart';

/// What the background service was doing when it sent an event.
enum RideBackgroundEventType {
  /// A poll came back and ride state moved.
  update,

  /// The ride reached a terminal status, or dropped out of the active list.
  /// The service has stopped.
  ended,

  /// The service gave up — session expired, or the link stayed down.
  error,

  /// Something the Dart side does not recognise. Never treated as an ending,
  /// for the same reason [RideStatus.unknown] is not: guessing "finished" on an
  /// unrecognised value is how a rider ends up on the wrong screen.
  unknown,
}

/// One ride update from the Android service.
///
/// Field names mirror `RideSnapshot.toMap()` on the Kotlin side. Everything is
/// optional: a snapshot taken while the ride was still searching has no driver
/// on it, and that is a normal answer rather than a malformed one.
@immutable
class RideBackgroundEvent {
  final RideBackgroundEventType type;
  final String rideId;
  final RideStatus status;

  /// CITY / INTERCITY / PARCEL / RENTAL, as the backend spells it.
  final String category;
  final String pickupStatus;
  final String otp;
  final String driverName;
  final String driverPhone;
  final String vehicleName;
  final String vehicleNumber;
  final double driverLat;
  final double driverLng;
  final double bearing;
  final String pickupAddress;
  final String dropAddress;
  final String cancellationReason;

  /// `distance` on the ride record: the **whole-trip** road distance in km,
  /// fixed at booking. Not a live remaining-distance readout — the tracking
  /// screen's "To Drop" figure is a Google Directions call, not this.
  final double tripDistanceKm;

  /// `duration`: whole-trip minutes, fixed at booking. Same caveat as
  /// [tripDistanceKm].
  final double tripDurationMinutes;

  /// `driverPickupDistance` in km.
  ///
  /// Handle with care. In a captured payload this read 0.276 km while the
  /// driver's own `currentDriverLocation` sat 1.2 m from the pickup coordinate
  /// — so it is either road-network distance or is not recomputed per position
  /// update. Read [driverLocationAge] before presenting it as current.
  final double driverPickupDistanceKm;

  final double estimatedFare;

  /// Zero until the ride completes — the backend sends `null` before that.
  final double finalFare;

  /// The backend's own pre-formatted amount, e.g. `"1429"`. No currency symbol.
  final String fareDisplay;

  final String pickupCity;

  /// Often empty: it was `null` on a captured INTERCITY ride whose
  /// `pickupCity` was set, so never assume it is populated.
  final String dropCity;

  /// How many pickups after the first the service saw the driver reach — see
  /// `StopProgress`. 0 on a single-pickup ride.
  final int pickupsReached;

  /// How old `currentDriverLocation` was when the server answered, or null when
  /// it could not be determined.
  ///
  /// Measured against the server's own clock rather than the handset's, so a
  /// device with a skewed clock does not mark every position stale.
  final Duration? driverLocationAge;

  /// Why the service stopped, when [type] is [RideBackgroundEventType.ended]:
  /// `completed`, `cancelled`, or `no_active_ride`.
  final String? endedReason;

  /// When the service observed this, as device wall-clock. Null on an error
  /// event, which carries no observation.
  final DateTime? observedAt;

  const RideBackgroundEvent({
    required this.type,
    this.rideId = '',
    this.status = RideStatus.unknown,
    this.category = '',
    this.pickupStatus = '',
    this.otp = '',
    this.driverName = '',
    this.driverPhone = '',
    this.vehicleName = '',
    this.vehicleNumber = '',
    this.driverLat = 0,
    this.driverLng = 0,
    this.bearing = 0,
    this.pickupAddress = '',
    this.dropAddress = '',
    this.cancellationReason = '',
    this.tripDistanceKm = 0,
    this.tripDurationMinutes = 0,
    this.driverPickupDistanceKm = 0,
    this.estimatedFare = 0,
    this.finalFare = 0,
    this.fareDisplay = '',
    this.pickupCity = '',
    this.dropCity = '',
    this.pickupsReached = 0,
    this.driverLocationAge,
    this.endedReason,
    this.observedAt,
  });

  bool get hasDriverLocation => driverLat != 0 || driverLng != 0;

  /// The driver position is too old to present as where they are now.
  ///
  /// Mirrors `RideSnapshot.STALE_AFTER_MS` on the Kotlin side. An unknown age
  /// is deliberately not stale — see the note there.
  static const staleAfter = Duration(seconds: 45);

  bool get isDriverLocationStale {
    final age = driverLocationAge;
    return age != null && age >= staleAfter;
  }

  static RideBackgroundEvent? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);

    double dbl(String key) {
      final v = map[key];
      if (v is num) return v.toDouble();
      return double.tryParse(v?.toString() ?? '') ?? 0;
    }

    String str(String key) => map[key]?.toString() ?? '';

    final millis = map['observedAt'];
    final ageMs = map['driverLocationAgeMs'];

    assert(_warnOnUnmirroredKeys(map));

    return RideBackgroundEvent(
      type: _typeOf(map['event']?.toString()),
      rideId: str('rideId'),
      status: RideStatus.parse(str('status')),
      category: str('category'),
      pickupStatus: str('pickupStatus'),
      otp: str('otp'),
      driverName: str('driverName'),
      driverPhone: str('driverPhone'),
      vehicleName: str('vehicleName'),
      vehicleNumber: str('vehicleNumber'),
      driverLat: dbl('driverLat'),
      driverLng: dbl('driverLng'),
      bearing: dbl('bearing'),
      pickupAddress: str('pickupAddress'),
      dropAddress: str('dropAddress'),
      cancellationReason: str('cancellationReason'),
      tripDistanceKm: dbl('tripDistanceKm'),
      tripDurationMinutes: dbl('tripDurationMinutes'),
      driverPickupDistanceKm: dbl('driverPickupDistanceKm'),
      estimatedFare: dbl('estimatedFare'),
      finalFare: dbl('finalFare'),
      fareDisplay: str('fareDisplay'),
      pickupCity: str('pickupCity'),
      dropCity: str('dropCity'),
      pickupsReached: dbl('pickupsReached').toInt(),
      // Negative is the Kotlin side's "could not work it out".
      driverLocationAge: ageMs is int && ageMs >= 0
          ? Duration(milliseconds: ageMs)
          : null,
      endedReason: map['endedReason']?.toString(),
      observedAt: millis is int && millis > 0
          ? DateTime.fromMillisecondsSinceEpoch(millis)
          : null,
    );
  }

  /// Every key `RideSnapshot.toMap()` sends, so a field added on the Kotlin side
  /// and forgotten here is caught instead of silently disappearing.
  ///
  /// The two models are hand-kept in sync with nothing enforcing it, and the
  /// failure is invisible: an unmirrored field simply never arrives. This makes
  /// it loud in debug builds and costs nothing in release, where `assert` is
  /// stripped.
  static const _mirroredKeys = <String>{
    'rideId', 'status', 'category', 'pickupStatus', 'otp',
    'driverName', 'driverPhone', 'vehicleName', 'vehicleNumber',
    'driverLat', 'driverLng', 'bearing',
    'pickupAddress', 'dropAddress', 'cancellationReason',
    'tripDistanceKm', 'tripDurationMinutes', 'driverPickupDistanceKm',
    'estimatedFare', 'finalFare', 'fareDisplay',
    'pickupCity', 'dropCity', 'pickupsReached',
    'driverLocationUpdatedAt', 'driverLocationAgeMs',
    'observedAt',
    // Added by the event hub and the snapshot reader, not by toMap().
    'event', 'endedReason', 'reason',
  };

  static bool _warnOnUnmirroredKeys(Map<String, dynamic> map) {
    final unknown = map.keys.toSet().difference(_mirroredKeys);
    if (unknown.isNotEmpty) {
      debugPrint(
        '[RideBackground] platform sent fields this model drops: '
        '${unknown.join(', ')} — add them to RideBackgroundEvent.fromMap.',
      );
    }
    return true;
  }

  static RideBackgroundEventType _typeOf(String? raw) {
    switch (raw) {
      case 'update':
        return RideBackgroundEventType.update;
      case 'ended':
        return RideBackgroundEventType.ended;
      case 'error':
        return RideBackgroundEventType.error;
      default:
        return RideBackgroundEventType.unknown;
    }
  }
}

/// How a start attempt went. Mirrors `RideServiceController.StartOutcome`.
enum RideServiceStartOutcome {
  /// The foreground service is running.
  started,

  /// Android refused the foreground start and the degraded WorkManager poll
  /// took over. Ride state still updates, just slower and with no notification.
  fellBack,

  /// Nothing was armed, so nothing started.
  notArmed,

  /// The platform side is not there at all — iOS, or a build without the
  /// service. Callers treat this as "carry on in Dart".
  unavailable,
}

/// Dart half of the Android ride foreground service.
///
/// The service exists because every ride screen deliberately stops polling when
/// the app is backgrounded (see the `didChangeAppLifecycleState` handlers in
/// `live_tracking_screen` and `driver_matching_screen`) — which is right for
/// battery, but means a ride that changes phase while the rider is in another
/// app goes unnoticed until they come back.
///
/// Android only. Every call is a no-op elsewhere.
class RideBackgroundService {
  RideBackgroundService._();

  static const MethodChannel _method =
      MethodChannel('com.karthik.myride/ride_background');
  static const EventChannel _events =
      EventChannel('com.karthik.myride/ride_background_events');

  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  /// The raw platform stream, created once.
  ///
  /// Only the channel stream is cached — each call to [events] derives a fresh
  /// view of it. Caching the *derived* stream instead would break the second
  /// ride of a session: a stream flattened with `asBroadcastStream` is done once
  /// its last listener cancels, so after both ride screens were disposed the
  /// next one would subscribe to something already closed and never hear a
  /// thing. A broadcast channel stream, by contrast, re-sends its `listen` to
  /// the platform whenever it goes from no listeners back to one.
  static Stream<dynamic>? _raw;

  /// Ride updates pushed from the service while the app is backgrounded.
  ///
  /// Broadcast, so the matching screen and the tracking screen can both listen
  /// across a navigation without tearing the platform stream down in between.
  static Stream<RideBackgroundEvent> get events {
    if (!isSupported) return const Stream<RideBackgroundEvent>.empty();
    final raw = _raw ??= _events.receiveBroadcastStream();
    return raw
        .map(RideBackgroundEvent.fromMap)
        .where((e) => e != null)
        .cast<RideBackgroundEvent>();
  }

  /// Hands the service what it needs, **while the app is still in the
  /// foreground**.
  ///
  /// This is the half that makes the later start reliable. Reading the auth
  /// token is asynchronous, and an await between `AppLifecycleState.paused` and
  /// `startForegroundService()` is enough to push the start outside the window
  /// where Android still counts the app as foreground — which is exactly what
  /// throws `ForegroundServiceStartNotAllowedException` on Android 12+. Doing
  /// the async work here means [start] is a single synchronous hop.
  ///
  /// Safe to call repeatedly; the last call wins — except [pickupsReached],
  /// which the service never lowers for the same ride.
  ///
  /// [pickupsReached] is how many pickups after the first this side has seen
  /// the driver reach, so the service's notification starts on the same leg
  /// the tracking screen was showing.
  static Future<bool> arm({
    required String rideId,
    int pickupsReached = 0,
  }) async {
    if (!isSupported) return false;

    final token = await StorageService.getToken();
    if (token == null || token.isEmpty) return false;

    try {
      final ok = await _method.invokeMethod<bool>('arm', {
        'baseUrl': Env.baseUrl,
        'token': token,
        'rideId': rideId,
        'pickupsReached': pickupsReached,
      });
      return ok ?? false;
    } on PlatformException catch (e) {
      debugPrint('[RideBackground] arm failed: ${e.message}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Forgets the armed session and stops anything running.
  ///
  /// Called when the ride ends, and on logout — a parked token must not outlive
  /// the session it came from.
  static Future<void> disarm() async {
    if (!isSupported) return;
    try {
      await _method.invokeMethod<bool>('disarm');
    } on PlatformException catch (e) {
      debugPrint('[RideBackground] disarm failed: ${e.message}');
    } on MissingPluginException {
      // Nothing to disarm.
    }
  }

  /// Starts the foreground service. Call from the lifecycle handler with no
  /// awaits in front of it — see [arm].
  static Future<RideServiceStartOutcome> start() async {
    if (!isSupported) return RideServiceStartOutcome.unavailable;
    try {
      final outcome = await _method.invokeMethod<String>('start');
      switch (outcome) {
        case 'STARTED':
          return RideServiceStartOutcome.started;
        case 'FELL_BACK':
          return RideServiceStartOutcome.fellBack;
        case 'NOT_ARMED':
          return RideServiceStartOutcome.notArmed;
        default:
          return RideServiceStartOutcome.unavailable;
      }
    } on PlatformException catch (e) {
      debugPrint('[RideBackground] start failed: ${e.message}');
      return RideServiceStartOutcome.unavailable;
    } on MissingPluginException {
      return RideServiceStartOutcome.unavailable;
    }
  }

  /// Stops the service, leaving the session armed so the next background
  /// transition can start it again without re-reading the token.
  static Future<void> stop() async {
    if (!isSupported) return;
    try {
      await _method.invokeMethod<bool>('stop');
    } on PlatformException catch (e) {
      debugPrint('[RideBackground] stop failed: ${e.message}');
    } on MissingPluginException {
      // Nothing to stop.
    }
  }

  /// The last thing the service saw, read on resume.
  ///
  /// The [events] stream is the live path, but it only delivers while the
  /// engine is alive to receive. This covers the case where the engine was torn
  /// down and rebuilt: the screen starts from the state the notification was
  /// showing rather than from nothing.
  static Future<RideBackgroundEvent?> readSnapshot() async {
    if (!isSupported) return null;
    try {
      final raw = await _method.invokeMethod<Map<Object?, Object?>>(
        'readSnapshot',
      );
      if (raw == null) return null;

      // A stored snapshot has no `event` key — it is an observation, not a
      // notification. An `endedReason` is what makes it a terminal one.
      final map = Map<String, dynamic>.from(raw);
      map['event'] = map['endedReason'] != null ? 'ended' : 'update';
      return RideBackgroundEvent.fromMap(map);
    } on PlatformException catch (e) {
      debugPrint('[RideBackground] readSnapshot failed: ${e.message}');
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Drops the stored snapshot once it has been applied, so a later resume does
  /// not re-apply a ride that finished long ago.
  static Future<void> clearSnapshot() async {
    if (!isSupported) return;
    try {
      await _method.invokeMethod<bool>('clearSnapshot');
    } on PlatformException catch (e) {
      debugPrint('[RideBackground] clearSnapshot failed: ${e.message}');
    } on MissingPluginException {
      // Nothing stored.
    }
  }
}
