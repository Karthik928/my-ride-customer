import 'dart:async';

import 'package:flutter/widgets.dart';

import '../models/ride_status.dart';
import '../services/ride_background_service.dart';

/// Glue between a ride screen and the Android foreground service.
///
/// Both ride screens already own a `WidgetsBindingObserver` and already stop
/// their own polling on background. This holds the part that is the same for
/// each of them — when to arm, when to start, when to stop, and what to do with
/// what the service saw — so neither screen grows a second copy of the policy.
///
/// The policy itself:
///
///  * **Arm** as soon as a live ride id is known, while the app is in the
///    foreground. Nothing starts; this only parks the credentials.
///  * **Start** on `paused` / `detached`, if a ride is still live.
///  * **Stop** on `resumed` — Flutter takes the ride back, and the screen
///    restarts its own poll timer as it always has.
///  * **Disarm** when the ride ends or the screen goes away.
class RideBackgroundBinding {
  /// Whether a ride is live enough to be worth keeping a service up for.
  /// Checked synchronously at the moment of backgrounding, so it must not do
  /// any work — read a field, nothing more.
  final bool Function() isRideLive;

  /// Fired for every update the service pushes while the app is away, and once
  /// more on resume if a stored snapshot was waiting. Always called with the
  /// screen still mounted — the binding checks [isDisposed] first.
  final void Function(RideBackgroundEvent event)? onEvent;

  RideBackgroundBinding({
    required this.isRideLive,
    this.onEvent,
  });

  StreamSubscription<RideBackgroundEvent>? _subscription;
  bool _armed = false;
  bool _disposed = false;
  bool _handedOff = false;
  String _rideId = '';
  int _pickupsReached = 0;

  bool get isDisposed => _disposed;

  /// True once the service has been given a token and a ride to watch.
  bool get isArmed => _armed;

  /// Begins listening for service events. Call from `initState`.
  void attach() {
    if (!RideBackgroundService.isSupported || _subscription != null) return;
    _subscription = RideBackgroundService.events.listen(
      (event) {
        if (_disposed) return;
        onEvent?.call(event);
      },
      onError: (Object e) => debugPrint('[RideBackground] event stream: $e'),
    );
  }

  /// Arms the service for [rideId].
  ///
  /// Call this from the foreground the moment a ride id is known — not from the
  /// lifecycle handler. The token read inside is asynchronous, and doing it at
  /// backgrounding time is what makes an Android 12+ foreground start get
  /// refused. See [RideBackgroundService.arm].
  ///
  /// [pickupsReached] is how far the screen has seen the driver get through
  /// the ride's extra pickups; see [RideBackgroundService.arm].
  ///
  /// Re-arming with the same id and count is a no-op, so it is safe to call on
  /// every poll tick.
  Future<void> armFor(String rideId, {int pickupsReached = 0}) async {
    if (!RideBackgroundService.isSupported) return;
    if (rideId.isEmpty) return;
    if (_armed && _rideId == rideId && _pickupsReached == pickupsReached) {
      return;
    }

    final ok = await RideBackgroundService.arm(
      rideId: rideId,
      pickupsReached: pickupsReached,
    );
    if (_disposed) return;
    _armed = ok;
    _rideId = ok ? rideId : '';
    _pickupsReached = ok ? pickupsReached : 0;
  }

  /// Hand this the screen's `didChangeAppLifecycleState` argument.
  ///
  /// Deliberately not `async`, and there is no `await` before the start call:
  /// a suspension here would push `startForegroundService()` past the window in
  /// which Android still counts the app as foregrounded.
  ///
  /// `inactive` is ignored, matching what the screens already do — it fires
  /// transiently for the notification shade and a task switcher preview, and
  /// starting a service for those would churn.
  void handleLifecycle(AppLifecycleState state) {
    if (!RideBackgroundService.isSupported || _disposed) return;

    switch (state) {
      case AppLifecycleState.resumed:
        _stopAndDrain();

      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
        if (!_armed || !isRideLive()) return;
        unawaited(
          RideBackgroundService.start().then((outcome) {
            if (outcome == RideServiceStartOutcome.fellBack) {
              debugPrint(
                '[RideBackground] foreground start refused; '
                'degraded polling took over.',
              );
            }
          }),
        );

      case AppLifecycleState.inactive:
        return;
    }
  }

  /// Stops the service and applies whatever it saw while the app was away.
  void _stopAndDrain() {
    unawaited(RideBackgroundService.stop());
    unawaited(consumeSnapshot());
  }

  /// Reads the stored snapshot, hands it to [onEvent], and clears it.
  ///
  /// The live [RideBackgroundService.events] stream covers the usual case; this
  /// is for when the engine was torn down while the service ran and missed
  /// those events entirely.
  Future<RideBackgroundEvent?> consumeSnapshot() async {
    if (!RideBackgroundService.isSupported) return null;

    final snapshot = await RideBackgroundService.readSnapshot();
    if (snapshot == null) return null;

    // Clearing unconditionally: an unapplied snapshot is worth less than the
    // fresh poll the screen is about to run anyway, and leaving it behind risks
    // re-applying a finished ride on some later resume.
    await RideBackgroundService.clearSnapshot();

    if (_disposed) return snapshot;
    onEvent?.call(snapshot);
    return snapshot;
  }

  /// The ride is over. Stops the service and forgets the token.
  Future<void> end() async {
    _armed = false;
    _rideId = '';
    _pickupsReached = 0;
    await RideBackgroundService.disarm();
  }

  /// Passes the armed session to the screen that comes next, instead of
  /// tearing it down.
  ///
  /// This is what the matching screen does when a driver is found: it navigates
  /// to live tracking and is disposed on the way, but the ride is still running
  /// and the next screen arms for the same id. Without this, [dispose] would
  /// disarm in the gap between the two — a gap the next screen can only close
  /// after a network round trip.
  void handOff() {
    _handedOff = true;
  }

  /// Call from `dispose`.
  ///
  /// Disarms rather than only unsubscribing: a screen going away with a token
  /// still parked on the native side would leave a service able to start for a
  /// ride nothing is watching any more. [handOff] is the exception — there, the
  /// next screen owns the same ride.
  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    _subscription = null;
    if (!_handedOff) {
      unawaited(RideBackgroundService.disarm());
    }
    _armed = false;
    _rideId = '';
    _pickupsReached = 0;
  }
}

/// Whether a status is worth keeping the service alive for.
///
/// Mirrors the reading the rest of the app takes: only [RideStatus.completed]
/// and [RideStatus.cancelled] end a ride, and [RideStatus.unknown] is live.
bool rideNeedsBackgroundService(RideStatus status) => !status.isTerminal;
