import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api_exception.dart';
import '../core/app_colors.dart';
import '../core/screen_theme.dart';
import '../core/support_contacts.dart';
import '../models/emergency_contact_model.dart';
import '../models/sos_alert_model.dart';
import '../screens/emergency_contact_screen.dart';
import '../services/phone_caller.dart';
import '../services/profile_service.dart';
import '../services/sos_service.dart';
import '../services/storage_service.dart';
import 'share_trip_sheet.dart';

/// What the SOS sheet knows about the trip it was opened from.
class SosTripInfo {
  final String rideId;
  final String pickup;
  final String drop;
  final String driverName;
  final String driverPlate;

  /// False once the ride is over. The backend refuses an SOS without an active
  /// ride, so the sheet then offers only the phone numbers.
  final bool rideActive;

  /// Where the rider most likely is when the phone cannot get a fix of its
  /// own — the driver's live position, once the rider is on board.
  final double? fallbackLat;
  final double? fallbackLng;

  const SosTripInfo({
    required this.rideId,
    this.pickup = '',
    this.drop = '',
    this.driverName = '',
    this.driverPlate = '',
    this.rideActive = true,
    this.fallbackLat,
    this.fallbackLng,
  });
}

/// Opens the emergency sheet.
///
/// Sending an alert takes three deliberate steps, because a false alarm is not
/// free — it messages the rider's family on WhatsApp: opening this sheet,
/// holding the SOS button until its ring fills, and letting a short countdown
/// run out. Each can be abandoned, and nothing is sent before the last.
///
/// Drag-to-dismiss is off because a drag closes the sheet without asking. Back
/// and taps outside go through [PopScope] instead, which turns them into
/// "cancel the countdown" while one is running.
Future<void> showSosSheet(BuildContext context, SosTripInfo trip) {
  HapticFeedback.mediumImpact();
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.transparent,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: false,
    builder: (_) => _SosSheet(trip: trip),
  );
}

/// The countdown and sending screens sit on this. A step darker than
/// [AppColors.error] so white body text on it stays readable.
final Color _alarmRed = Color.lerp(AppColors.error, AppColors.black, 0.15)!;

enum _Phase { idle, countdown, sending, active, failed }

enum _ContactReach {
  none,
  calling,
  called,

  /// A text to them was opened, ready to send.
  texted,

  /// Neither a call nor a text could be started.
  failed,
}

class _SosSheet extends StatefulWidget {
  final SosTripInfo trip;

  const _SosSheet({required this.trip});

  @override
  State<_SosSheet> createState() => _SosSheetState();
}

class _SosSheetState extends State<_SosSheet>
    with SingleTickerProviderStateMixin {
  /// How long the button has to be held. Long enough that a brush or a pocket
  /// press never gets there, short enough not to feel like a wait.
  static const _holdDuration = Duration(milliseconds: 1500);

  /// The last chance to take it back. Nothing leaves the phone before this
  /// runs out, unless the rider asks for it with "Send now".
  static const _countdownSeconds = 5;

  /// What the control centre and the emergency contact read.
  static const _message = 'Emergency SOS Alert - I feel unsafe!';

  _Phase _phase = _Phase.idle;
  SosAlert? _alert;
  String? _error;

  /// How far the automatic call to the emergency contact got.
  _ContactReach _reach = _ContactReach.none;

  // ── Hold button ─────────────────────────────────────────────
  bool _holding = false;

  /// Replaces the line under the button after something happened — released
  /// too early, or a countdown cancelled.
  String? _holdHint;

  // ── Countdown ───────────────────────────────────────────────
  Timer? _countdownTimer;
  int _secondsLeft = _countdownSeconds;

  /// Drives only the ring. What actually fires the alert is [_countdownTimer].
  ///
  /// Created in [initState], not lazily: a sheet closed without ever counting
  /// down would otherwise build its ticker for the first time in [dispose].
  late final AnimationController _countdownRing;

  // ── Loaded in the background ────────────────────────────────
  EmergencyContact _contact = const EmergencyContact();
  late final Future<void> _contactLoad;

  SosLocation? _fix;
  bool _locating = true;
  late final Future<void> _locationLoad;

  // ── Inline notice ───────────────────────────────────────────
  /// A snackbar would open underneath this sheet, where no one can see it.
  String? _flash;
  Timer? _flashTimer;

  @override
  void initState() {
    super.initState();

    _countdownRing = AnimationController(
      vsync: this,
      duration: const Duration(seconds: _countdownSeconds),
    );

    // Started now, not when the alert goes out: the hold and the countdown are
    // time the GPS fix and the profile can use.
    _contactLoad = _loadEmergencyContact();
    _locationLoad = _locate();

    // A sheet reopened after an alert shows it; one reopened while an alert is
    // still going out waits on that same request. Neither offers a second.
    final rideId = widget.trip.rideId;
    final raised = SosService.active.value;
    final pending = SosService.inFlightFor(rideId);
    if (raised != null && raised.rideId == rideId) {
      _alert = raised;
      _phase = _Phase.active;
    } else if (pending != null) {
      _phase = _Phase.sending;
      _settle(pending);
    } else {
      // Not in memory — but the app may have restarted since one was raised.
      _restore();
    }
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _flashTimer?.cancel();
    _countdownRing.dispose();
    super.dispose();
  }

  // ══════════════════════════════════════════════════════════
  // LOADING
  // ══════════════════════════════════════════════════════════

  Future<void> _restore() async {
    final existing = await SosService.restore(widget.trip.rideId);
    // The rider may already have started something in the meantime.
    if (!mounted || existing == null || _phase != _Phase.idle) return;
    setState(() {
      _alert = existing;
      _phase = _Phase.active;
    });
  }

  /// Best effort — an alert without the contact still reaches the safety team.
  Future<void> _loadEmergencyContact() async {
    try {
      final token = await StorageService.getToken();
      if (token == null || token.isEmpty) return;

      final profile = await ProfileService.getProfile(token);
      if (!mounted || profile == null) return;

      setState(() => _contact = profile.emergencyContact);
    } catch (e) {
      debugPrint('SOS contact load error: $e');
    }
  }

  /// Fills [_fix] as soon as there is anything to fill it with — coordinates
  /// first, then the address once the geocoder answers. Never throws.
  Future<void> _locate() async {
    final position = await _currentPosition();
    final lat = position?.latitude ?? widget.trip.fallbackLat;
    final lng = position?.longitude ?? widget.trip.fallbackLng;

    if (!mounted) return;
    if (lat == null || lng == null) {
      setState(() => _locating = false);
      return;
    }
    setState(() => _fix = SosLocation(lat: lat, lng: lng));

    final address = await _addressFor(lat, lng);
    if (!mounted) return;
    setState(() {
      _locating = false;
      if (address.isNotEmpty) {
        _fix = SosLocation(lat: lat, lng: lng, address: address);
      }
    });
  }

  /// Current fix, or null. Never throws, never blocks for long.
  Future<Position?> _currentPosition() async {
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return null;
      }

      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 8),
        ),
      );
    } catch (e) {
      debugPrint('SOS location error: $e');
      // A stale fix still tells the control centre roughly where to look.
      try {
        return await Geolocator.getLastKnownPosition();
      } catch (_) {
        return null;
      }
    }
  }

  /// A human-readable address, or "" — the alert carries the coordinates
  /// either way, so this is never worth waiting on.
  Future<String> _addressFor(double lat, double lng) async {
    try {
      final marks = await placemarkFromCoordinates(lat, lng)
          .timeout(const Duration(seconds: 5));

      if (marks.isEmpty) return '';
      final p = marks.first;

      final parts = <String?>[
        p.name,
        p.subLocality,
        p.locality,
        p.administrativeArea,
      ].where((s) => s != null && s.trim().isNotEmpty).map((s) => s!.trim());

      return parts.take(3).join(', ');
    } catch (e) {
      debugPrint('SOS geocode error: $e');
      return '';
    }
  }

  // ══════════════════════════════════════════════════════════
  // COUNTDOWN
  // ══════════════════════════════════════════════════════════

  void _startCountdown() {
    if (_phase != _Phase.idle) return;

    HapticFeedback.heavyImpact();
    _countdownTimer =
        Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    _countdownRing.forward(from: 0);

    setState(() {
      _phase = _Phase.countdown;
      _secondsLeft = _countdownSeconds;
      _holding = false;
      _holdHint = null;
    });
  }

  /// Driven by a [Timer], not the ring's animation: animations stop with the
  /// frames when the screen goes off, and a countdown that has started must
  /// still end in an alert.
  void _tick() {
    if (!mounted || _phase != _Phase.countdown) return;

    if (_secondsLeft <= 1) {
      _send();
      return;
    }

    HapticFeedback.selectionClick();
    setState(() => _secondsLeft--);
  }

  void _cancelCountdown() {
    if (_phase != _Phase.countdown) return;
    _stopCountdown();
    HapticFeedback.lightImpact();
    setState(() {
      _phase = _Phase.idle;
      _holdHint = 'Cancelled — nothing was sent';
    });
  }

  void _stopCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _countdownRing.stop();
  }

  // ══════════════════════════════════════════════════════════
  // SENDING
  // ══════════════════════════════════════════════════════════

  Future<void> _send() async {
    _stopCountdown();
    if (_phase == _Phase.sending || _phase == _Phase.active) return;

    setState(() {
      _phase = _Phase.sending;
      _error = null;
    });

    // The hold and the countdown have usually given both of these time to
    // arrive. If not, a moment longer — but the alert never waits on them.
    await Future.wait([
      _contactLoad.timeout(const Duration(seconds: 2), onTimeout: () {}),
      _locationLoad.timeout(const Duration(seconds: 2), onTimeout: () {}),
    ]);

    // The rider's own phone line goes alongside the alert, not after it:
    // it needs no network and no session, and waiting on a slow request to
    // finish first would cost the seconds that matter.
    unawaited(_reachContact());

    final token = await StorageService.getToken();
    if (token == null || token.isEmpty) {
      _fail("You're signed out, so the alert couldn't be sent. "
          "Call 112 if you need help now.");
      return;
    }

    final fix = _fix;
    await _settle(
      SosService.createSosAlert(
        token: token,
        rideId: widget.trip.rideId,
        severity: SosSeverity.critical,
        lat: fix?.lat,
        lng: fix?.lng,
        address: fix?.address,
        message: _message,
        emergencyContact: _contact,
      ),
    );
  }

  Future<void> _settle(Future<SosAlert> request) async {
    try {
      final alert = await request;
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      setState(() {
        _alert = alert;
        _phase = _Phase.active;
      });
    } on SosException catch (e) {
      // The backend said no and said why — show exactly that.
      _fail(e.message);
    } on NoInternetException {
      _fail("You're offline, so the alert couldn't reach our safety team.");
    } on RequestTimeoutException {
      _fail("The network is too slow — the alert couldn't reach our "
          "safety team.");
    } catch (e) {
      debugPrint('SOS error: $e');
      _fail("Our safety team couldn't be reached.");
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    HapticFeedback.vibrate();
    setState(() {
      _phase = _Phase.failed;
      _error = message;
    });
  }

  /// Calls the emergency contact from the rider's phone; failing that, opens
  /// a text to them with the alert and a map link, ready to send.
  ///
  /// Once per sheet: "Try again" resends the alert, but a second automatic
  /// call on top of the first helps no one — the buttons are there for that.
  ///
  /// The text is opened, not sent. Sending an SMS without the rider tapping
  /// Send needs Android's SEND_SMS permission, which Google Play only allows
  /// for an app that is the phone's default messaging app.
  Future<void> _reachContact() async {
    if (_reach != _ContactReach.none) return;
    final phone = _contactPhone;
    if (phone.isEmpty) return;

    _setReach(_ContactReach.calling);
    if (await PhoneCaller.call(phone)) {
      _setReach(_ContactReach.called);
      return;
    }

    // No call: permission refused, no SIM, a tablet.
    var texted = false;
    try {
      texted = await launchUrl(
        SupportContacts.smsUriFor(phone, body: _sosText()),
      );
    } catch (e) {
      debugPrint('SOS text failed: $e');
    }
    _setReach(texted ? _ContactReach.texted : _ContactReach.failed);
  }

  /// Also runs after the sheet has closed — the call outlives it.
  void _setReach(_ContactReach reach) {
    if (mounted) {
      setState(() => _reach = reach);
    } else {
      _reach = reach;
    }
  }

  // ══════════════════════════════════════════════════════════
  // ACTIONS
  // ══════════════════════════════════════════════════════════

  /// The contact's number, from the profile or else from the alert — either
  /// may be the one that arrived.
  String get _contactPhone {
    if (_contact.phone.isNotEmpty) return _contact.phone;
    return _alert?.whatsApp.emergencyContact?.phone ?? '';
  }

  String get _contactName {
    if (_contact.name.isNotEmpty) return _contact.name;
    final fromAlert = _alert?.whatsApp.emergencyContact?.name ?? '';
    return fromAlert.isNotEmpty ? fromAlert : 'emergency contact';
  }

  /// "Father" reads better on a small button than a full name does.
  String get _contactShortLabel {
    if (_contact.relation.isNotEmpty) return _contact.relation;
    final first = _contactName.split(' ').first;
    return first.isEmpty ? 'Contact' : first;
  }

  bool get _canShare => widget.trip.rideActive && widget.trip.rideId.isNotEmpty;

  /// `tel:` opens the dialer with the number filled in — the call itself is
  /// still one more tap, so none of these can place a call by accident.
  void _call112() => _launch(
        SupportContacts.phoneUriFor(SupportContacts.emergencyServices),
        'the dialer',
      );

  void _callContact() =>
      _launch(SupportContacts.phoneUriFor(_contactPhone), 'the dialer');

  void _callSupport() => _launch(SupportContacts.supportPhoneUri, 'the dialer');

  /// The fallback that works with no mobile data: an SMS from the rider's own
  /// number, with a map link to where they are.
  void _textContact() => _launch(
        SupportContacts.smsUriFor(_contactPhone, body: _sosText()),
        'messages',
      );

  void _shareTrip() => showShareTripSheet(context, rideId: widget.trip.rideId);

  Future<void> _addContact() async {
    final saved = await Navigator.push<EmergencyContact>(
      context,
      MaterialPageRoute(builder: (_) => const EmergencyContactScreen()),
    );
    if (!mounted || saved == null) return;
    setState(() => _contact = saved);
  }

  void _copyReference(String reference) {
    Clipboard.setData(ClipboardData(text: reference));
    HapticFeedback.selectionClick();
    _showFlash('Reference copied');
  }

  /// No `canLaunchUrl` gate: it answers false for any scheme missing from the
  /// manifest's `<queries>`, which would hide a working dialer. Trying is what
  /// tells us.
  Future<void> _launch(Uri uri, String what) async {
    try {
      if (await launchUrl(uri)) return;
    } catch (e) {
      debugPrint('SOS launch error: $e');
    }
    _showFlash("Couldn't open $what");
  }

  void _showFlash(String message) {
    if (!mounted) return;
    _flashTimer?.cancel();
    setState(() => _flash = message);
    _flashTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _flash = null);
    });
  }

  /// Plain text, no emoji — it goes out from the rider's own number and has to
  /// read properly on any phone.
  String _sosText() {
    final trip = widget.trip;
    final location = _alert?.location ?? _fix;
    final message = _alert?.message ?? '';
    final driver = trip.driverPlate.isEmpty
        ? trip.driverName
        : '${trip.driverName} (${trip.driverPlate})';
    return [
      message.isNotEmpty ? message : _message,
      "I'm on a MyRide ride and need help.",
      if (location != null) 'My location: ${location.mapsUrl}',
      if (location != null && location.address.isNotEmpty) location.address,
      if (trip.driverName.isNotEmpty) 'Driver: $driver',
      if (trip.pickup.isNotEmpty) 'From: ${trip.pickup}',
      if (trip.drop.isNotEmpty) 'To: ${trip.drop}',
    ].join('\n');
  }

  // ══════════════════════════════════════════════════════════
  // BUILD
  // ══════════════════════════════════════════════════════════

  bool get _alarm => _phase == _Phase.countdown || _phase == _Phase.sending;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);

    return PopScope(
      // While the countdown runs, back and a tap outside mean "stop", not
      // "hide this and carry on sending". Once the alert is going out there is
      // nothing to stop, and the result has to be seen.
      canPop: !_alarm,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancelCountdown();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        constraints: BoxConstraints(maxHeight: media.size.height * 0.92),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: _alarm ? _alarmRed : context.screenSurface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: Stack(
          children: [
            SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                20,
                18,
                20,
                media.padding.bottom + 20,
              ),
              child: AnimatedSize(
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.topCenter,
                    children: [...previous, if (current != null) current],
                  ),
                  child: KeyedSubtree(
                    key: ValueKey(_phase),
                    child: switch (_phase) {
                      _Phase.idle => _idleView(),
                      _Phase.countdown => _countdownView(),
                      _Phase.sending => _sendingView(),
                      _Phase.active => _activeView(),
                      _Phase.failed => _failedView(),
                    },
                  ),
                ),
              ),
            ),
            Positioned(
              top: 12,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: _flash == null
                        ? const SizedBox.shrink()
                        : _flashPill(_flash!),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Idle: one button, and the other ways to get help ───────────

  Widget _idleView() {
    final rideActive = widget.trip.rideActive;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titleRow(
          'Emergency',
          rideActive
              ? "Help is one press away. We're here 24×7."
              : 'Your ride has ended',
        ),
        if (rideActive) ...[
          Center(
            child: _SosHoldButton(
              holdDuration: _holdDuration,
              onActivated: _startCountdown,
              onHoldChanged: (holding) => setState(() {
                _holding = holding;
                if (holding) _holdHint = null;
              }),
              onReleasedEarly: () => setState(
                () => _holdHint = 'Keep holding until the ring fills',
              ),
            ),
          ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: Text(
              _holdHint ??
                  (_holding ? 'Keep holding…' : 'Press and hold to send SOS'),
              key: ValueKey(_holdHint ?? _holding),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w900,
                color: _holding ? AppColors.redBright : context.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _contact.phone.isNotEmpty
                ? 'Alerts our safety team with your live location, and calls '
                    '${_contact.label} from your phone.'
                : 'Alerts our safety team with your live location.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: context.textMuted,
            ),
          ),
          const SizedBox(height: 14),
          Center(child: _locationPill()),
        ] else ...[
          const SizedBox(height: 8),
          _rideOverCard(),
        ],
        const SizedBox(height: 22),
        Divider(height: 1, color: context.screenBorder),
        const SizedBox(height: 18),
        _quickActions(include112: rideActive),
      ],
    );
  }

  Widget _rideOverCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.screenBackground,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'SOS alerts work during an active ride.',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: context.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            "If you're in danger now, call 112 for police, ambulance or fire.",
            style: TextStyle(
              fontSize: 12.5,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: context.textMuted,
            ),
          ),
          const SizedBox(height: 14),
          _ActionButton(
            label: 'Call 112',
            icon: Icons.local_police_rounded,
            background: AppColors.error,
            foreground: AppColors.white,
            onPressed: _call112,
          ),
        ],
      ),
    );
  }

  /// Every other way to get help, as one row of round buttons.
  Widget _quickActions({bool include112 = true}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (include112)
          _QuickAction(
            icon: Icons.local_police_rounded,
            label: 'Call 112',
            color: AppColors.error,
            onTap: _call112,
          ),
        if (_contactPhone.isNotEmpty)
          _QuickAction(
            icon: Icons.phone_in_talk_rounded,
            label: 'Call $_contactShortLabel',
            color: AppColors.brandBlueDark,
            onTap: _callContact,
          )
        else
          _QuickAction(
            icon: Icons.person_add_alt_1_rounded,
            label: 'Add contact',
            color: AppColors.brandBlueDark,
            onTap: _addContact,
          ),
        if (_canShare)
          _QuickAction(
            icon: Icons.share_location_rounded,
            label: 'Share trip',
            color: AppColors.indigo,
            onTap: _shareTrip,
          ),
        _QuickAction(
          icon: Icons.support_agent_rounded,
          label: 'Support',
          color: AppColors.green,
          onTap: _callSupport,
        ),
      ],
    );
  }

  // ── Countdown: last chance to cancel ───────────────────────────

  Widget _countdownView() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'SENDING SOS',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.white,
            fontSize: 12.5,
            fontWeight: FontWeight.w900,
            letterSpacing: 2,
          ),
        ),
        const SizedBox(height: 20),
        Center(
          child: Semantics(
            liveRegion: true,
            label: 'Sending SOS in $_secondsLeft seconds',
            excludeSemantics: true,
            child: SizedBox.square(
              dimension: 172,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  AnimatedBuilder(
                    animation: _countdownRing,
                    builder: (context, _) => CustomPaint(
                      size: const Size.square(172),
                      painter: _RingPainter(
                        progress: 1 - _countdownRing.value,
                        color: AppColors.white,
                        trackColor: AppColors.white24,
                        strokeWidth: 8,
                      ),
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        transitionBuilder: (child, animation) =>
                            ScaleTransition(
                          scale: Tween<double>(begin: 1.35, end: 1)
                              .animate(animation),
                          child: FadeTransition(
                            opacity: animation,
                            child: child,
                          ),
                        ),
                        child: Text(
                          '$_secondsLeft',
                          key: ValueKey(_secondsLeft),
                          style: const TextStyle(
                            color: AppColors.white,
                            fontSize: 64,
                            height: 1,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'seconds',
                        style: TextStyle(
                          color: AppColors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 22),
        const Text(
          'Alerting your safety network',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.white,
            fontSize: 20,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _contact.phone.isNotEmpty
              ? 'Our safety team gets your live location, and your phone '
                  'calls ${_contact.label}.'
              : 'Our safety team will get your live location.',
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: AppColors.white,
            fontSize: 13.5,
            height: 1.4,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 14),
        Center(child: _locationPill(onAlarm: true)),
        const SizedBox(height: 26),
        // Cancel is the big, bright one: the countdown exists for mistakes.
        _ActionButton(
          label: 'Cancel',
          icon: Icons.close_rounded,
          background: AppColors.white,
          foreground: _alarmRed,
          height: 56,
          onPressed: _cancelCountdown,
        ),
        const SizedBox(height: 10),
        _ActionButton(
          label: 'Send now',
          icon: Icons.send_rounded,
          background: AppColors.transparent,
          foreground: AppColors.white,
          borderColor: AppColors.white70,
          onPressed: _send,
        ),
        const SizedBox(height: 12),
        const Text(
          'Pressed by mistake? Tap Cancel — nothing is sent until the timer '
          'runs out.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.white,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  // ── Sending ─────────────────────────────────────────────────────

  Widget _sendingView() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 20),
        const Center(
          child: SizedBox.square(
            dimension: 64,
            child: CircularProgressIndicator(
              strokeWidth: 5,
              color: AppColors.white,
            ),
          ),
        ),
        const SizedBox(height: 26),
        const Text(
          'Alerting safety team…',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.white,
            fontSize: 20,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          switch (_reach) {
            _ContactReach.calling ||
            _ContactReach.called =>
              'Sharing your location and calling $_contactName.',
            _ContactReach.texted =>
              'Sharing your location. A text to $_contactName is ready — '
                  'tap Send.',
            _ => 'Sharing your location with our control centre.',
          },
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: AppColors.white,
            fontSize: 13.5,
            height: 1.4,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 28),
        _ActionButton(
          label: 'Call 112 now',
          icon: Icons.local_police_rounded,
          background: AppColors.transparent,
          foreground: AppColors.white,
          borderColor: AppColors.white70,
          onPressed: _call112,
        ),
        const SizedBox(height: 4),
      ],
    );
  }

  // ── Active: what happened, and what to do next ──────────────────

  Widget _activeView() {
    final alert = _alert!;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _activeBanner(alert),
        const SizedBox(height: 18),
        _sectionLabel("WHO'S BEEN ALERTED"),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: context.screenBackground,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            children: [
              const _StatusRow(
                icon: Icons.shield_rounded,
                color: AppColors.green,
                title: 'MyRide safety team',
                subtitle: 'Alert received — monitoring your ride',
                trailing: _doneIcon,
              ),
              _rowDivider(),
              _contactStatus(alert),
              _rowDivider(),
              _locationStatus(alert),
            ],
          ),
        ),
        const SizedBox(height: 20),
        _quickActions(),
        const SizedBox(height: 14),
        Text(
          "Sent by mistake? Tell the safety team when they call and they'll "
          'close the alert.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12,
            height: 1.4,
            fontWeight: FontWeight.w600,
            color: context.textMuted,
          ),
        ),
      ],
    );
  }

  Widget _activeBanner(SosAlert alert) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 8, 6, 18),
      decoration: BoxDecoration(
        color: _alarmRed,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const _PulsingDot(),
              const SizedBox(width: 8),
              const Text(
                'SOS ACTIVE',
                style: TextStyle(
                  color: AppColors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.6,
                ),
              ),
              const Spacer(),
              _closeButton(color: AppColors.white),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Safety team alerted',
                  style: TextStyle(
                    color: AppColors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'They have your location and will reach out shortly. Keep '
                  'your phone with you and, if you can, stay somewhere busy '
                  'and well lit.',
                  style: TextStyle(
                    color: AppColors.white,
                    fontSize: 13.5,
                    height: 1.4,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (alert.alertId.isNotEmpty) _referenceChip(alert.alertId),
                    Text(
                      'Raised at ${DateFormat('h:mm a').format(alert.raisedAt)}',
                      style: const TextStyle(
                        color: AppColors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _referenceChip(String reference) {
    return Semantics(
      button: true,
      label: 'Reference $reference. Tap to copy',
      excludeSemantics: true,
      child: Material(
        color: AppColors.white24,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _copyReference(reference),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Ref $reference',
                  style: const TextStyle(
                    color: AppColors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.3,
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(
                  Icons.copy_rounded,
                  size: 14,
                  color: AppColors.white,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _contactStatus(SosAlert alert) {
    final delivery = alert.whatsApp.emergencyContact;

    if (delivery == null && _contact.isEmpty) {
      return _StatusRow(
        icon: Icons.person_add_alt_1_rounded,
        color: AppColors.brandBlueDark,
        title: 'No emergency contact',
        subtitle: "Add one so they're alerted too",
        trailing: TextButton(
          onPressed: _addContact,
          child: const Text(
            'Add',
            style: TextStyle(fontWeight: FontWeight.w900),
          ),
        ),
      );
    }

    final title = _contact.isNotEmpty ? _contact.label : _contactName;
    final onWhatsApp = delivery?.success == true;
    final called = _reach == _ContactReach.called;

    if (onWhatsApp || called) {
      return _StatusRow(
        icon: Icons.person_rounded,
        color: AppColors.green,
        title: title,
        subtitle: [
          if (onWhatsApp) 'Alerted on WhatsApp',
          if (called)
            onWhatsApp ? 'called from your phone' : 'Called from your phone',
        ].join(' · '),
        trailing: _doneIcon,
      );
    }

    // Saved but not reached — the message failed, the alert went out before
    // the contact had loaded, or the call couldn't be placed. Either way the
    // rider has to do it, and the buttons are right there.
    return _StatusRow(
      icon: Icons.person_rounded,
      color: AppColors.amber,
      title: title,
      subtitle: switch (_reach) {
        _ContactReach.texted => 'Text ready on your phone — make sure it sent',
        _ContactReach.calling => 'Calling from your phone…',
        _ => delivery == null
            ? "Wasn't alerted — let them know yourself"
            : "WhatsApp didn't go through — let them know yourself",
      },
      trailing: _contactPhone.isEmpty
          ? const Icon(
              Icons.error_outline_rounded,
              color: AppColors.amber,
              size: 22,
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _roundIconButton(Icons.call_rounded, 'Call', _callContact),
                const SizedBox(width: 6),
                _roundIconButton(Icons.sms_rounded, 'Text', _textContact),
              ],
            ),
    );
  }

  Widget _locationStatus(SosAlert alert) {
    final location = alert.location;
    if (location == null) {
      return const _StatusRow(
        icon: Icons.location_disabled_rounded,
        color: AppColors.amber,
        title: 'Location not shared',
        subtitle: "GPS wasn't available — tell the team where you are when "
            'they call',
        trailing: Icon(
          Icons.error_outline_rounded,
          color: AppColors.amber,
          size: 22,
        ),
      );
    }
    return _StatusRow(
      icon: Icons.location_on_rounded,
      color: AppColors.green,
      title: 'Location shared',
      subtitle: location.label,
      trailing: _doneIcon,
    );
  }

  // ── Failed ──────────────────────────────────────────────────────

  Widget _failedView() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titleRow('SOS not sent', "Don't wait — use one of the options below"),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.soft(AppColors.error, lightAlpha: .08),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.info_outline_rounded,
                color: AppColors.error,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _error ?? "Our safety team couldn't be reached.",
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    fontWeight: FontWeight.w700,
                    color: context.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        // The phone line doesn't depend on the network — say when it worked.
        if (_reach == _ContactReach.called ||
            _reach == _ContactReach.texted) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              const Icon(
                Icons.check_circle_rounded,
                color: AppColors.green,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _reach == _ContactReach.called
                      ? 'We called $_contactName from your phone.'
                      : 'A text to $_contactName is ready on your phone — '
                          'make sure it sent.',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: context.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        _ActionButton(
          label: 'Try again',
          icon: Icons.refresh_rounded,
          background: AppColors.error,
          foreground: AppColors.white,
          onPressed: _send,
        ),
        const SizedBox(height: 10),
        _ActionButton(
          label: 'Call 112',
          icon: Icons.local_police_rounded,
          background: AppColors.transparent,
          foreground: AppColors.error,
          borderColor: AppColors.error,
          onPressed: _call112,
        ),
        if (_contactPhone.isNotEmpty) ...[
          const SizedBox(height: 10),
          _ActionButton(
            label: 'Text my location to $_contactName',
            icon: Icons.sms_rounded,
            background: AppColors.transparent,
            foreground: context.textPrimary,
            borderColor: context.screenBorder,
            onPressed: _textContact,
          ),
          const SizedBox(height: 6),
          Text(
            'Sent from your own number — works without mobile data.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: context.textMuted,
            ),
          ),
        ],
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: _callSupport,
          icon: const Icon(Icons.support_agent_rounded, size: 18),
          label: const Text(
            'Call MyRide support',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );
  }

  // ── Pieces ──────────────────────────────────────────────────────

  static const Widget _doneIcon = Padding(
    padding: EdgeInsets.only(right: 4),
    child: Icon(Icons.check_circle_rounded, color: AppColors.green, size: 22),
  );

  Widget _titleRow(String title, String subtitle) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.3,
                    color: context.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: context.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
        _closeButton(),
      ],
    );
  }

  Widget _closeButton({Color? color}) {
    return IconButton(
      onPressed: () => Navigator.maybePop(context),
      tooltip: 'Close',
      icon: Icon(Icons.close_rounded, color: color ?? context.textMuted),
    );
  }

  Widget _sectionLabel(String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w900,
        letterSpacing: 1.1,
        color: context.textMuted,
      ),
    );
  }

  Widget _rowDivider() => Divider(
        height: 1,
        indent: 62,
        endIndent: 14,
        color: context.screenBorder,
      );

  /// Where the alert will say the rider is, as it stands right now.
  Widget _locationPill({bool onAlarm = false}) {
    final fix = _fix;
    final String text;
    if (fix != null) {
      text = fix.label;
    } else if (_locating) {
      text = 'Finding your location…';
    } else {
      text = "Location unavailable — we'll still alert the team";
    }

    final textColor = onAlarm ? AppColors.white : context.textSecondary;
    final iconColor = onAlarm
        ? AppColors.white
        : (fix != null ? AppColors.green : AppColors.amber);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: onAlarm ? AppColors.white24 : context.screenBackground,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (fix == null && _locating)
            SizedBox.square(
              dimension: 12,
              child:
                  CircularProgressIndicator(strokeWidth: 1.8, color: textColor),
            )
          else
            Icon(
              fix != null
                  ? Icons.my_location_rounded
                  : Icons.location_disabled_rounded,
              size: 15,
              color: iconColor,
            ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: textColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _roundIconButton(IconData icon, String tooltip, VoidCallback onTap) {
    return IconButton(
      onPressed: onTap,
      tooltip: tooltip,
      style: IconButton.styleFrom(
        backgroundColor: AppColors.brandBlueDark.withValues(alpha: .12),
        minimumSize: const Size.square(40),
      ),
      icon: Icon(icon, size: 19, color: AppColors.brandBlueDark),
    );
  }

  Widget _flashPill(String message) {
    return Container(
      key: ValueKey(message),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.slateDark900,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [
          BoxShadow(
            color: AppColors.overlayBlack20,
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Text(
        message,
        style: const TextStyle(
          color: AppColors.white,
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════
// HOLD-TO-SEND BUTTON
// ══════════════════════════════════════════════════════════════

/// The SOS button: nothing happens on a tap, only when it has been held for
/// [holdDuration] and the ring around it has filled.
///
/// Letting go early, sliding a finger off it, or a second finger landing all
/// drain the ring again — the gestures a pocket or a stumble produce never get
/// through.
///
/// Screen readers get [onActivated] as the button's tap action instead: a
/// timed hold is hard to perform through TalkBack or VoiceOver, and the
/// countdown that follows is still there to catch a mistake.
class _SosHoldButton extends StatefulWidget {
  final Duration holdDuration;
  final VoidCallback onActivated;
  final ValueChanged<bool> onHoldChanged;
  final VoidCallback onReleasedEarly;

  const _SosHoldButton({
    required this.holdDuration,
    required this.onActivated,
    required this.onHoldChanged,
    required this.onReleasedEarly,
  });

  @override
  State<_SosHoldButton> createState() => _SosHoldButtonState();
}

class _SosHoldButtonState extends State<_SosHoldButton>
    with TickerProviderStateMixin {
  static const _buttonSize = 132.0;
  static const _ringSize = _buttonSize + 20;
  static const _haloSize = _buttonSize + 72;

  /// How far a finger may wander before the press stops counting as a hold —
  /// generous enough for a shaking hand, small enough that a scroll never
  /// becomes an SOS.
  static const _moveSlop = 32.0;

  late final AnimationController _hold = AnimationController(
    vsync: this,
    duration: widget.holdDuration,
    reverseDuration: const Duration(milliseconds: 260),
  )..addStatusListener(_onHoldStatus);

  late final AnimationController _halo = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2000),
  )..repeat();

  int? _pointer;
  Offset _downAt = Offset.zero;

  @override
  void dispose() {
    _hold.dispose();
    _halo.dispose();
    super.dispose();
  }

  void _onHoldStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _pointer = null;
    _hold.value = 0;
    widget.onHoldChanged(false);
    widget.onActivated();
  }

  void _down(PointerDownEvent event) {
    // A second finger while one is already holding is not a second hold —
    // and a palm or a pocket is exactly several fingers at once.
    if (_pointer != null) {
      _release();
      return;
    }
    _pointer = event.pointer;
    _downAt = event.position;
    HapticFeedback.lightImpact();
    widget.onHoldChanged(true);
    _hold.forward();
  }

  void _move(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    if ((event.position - _downAt).distance > _moveSlop) _release();
  }

  void _up(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _release();
  }

  void _release() {
    if (_pointer == null) return;
    _pointer = null;
    if (_hold.isCompleted) return;

    // A plain tap lands here too, and gets the same nudge: someone tapping
    // SOS needs to learn it has to be held.
    widget.onHoldChanged(false);
    HapticFeedback.selectionClick();
    widget.onReleasedEarly();
    _hold.reverse();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Send SOS',
      hint: 'Starts a short countdown before the alert is sent',
      onTap: widget.onActivated,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: _haloSize,
        child: AnimatedBuilder(
          animation: Listenable.merge([_hold, _halo]),
          builder: (context, _) {
            final progress = _hold.value;
            return Stack(
              alignment: Alignment.center,
              children: [
                // Calm pulse while idle; it stops once a finger is down so the
                // ring filling is the only thing moving.
                if (progress == 0)
                  CustomPaint(
                    size: const Size.square(_haloSize),
                    painter: _HaloPainter(
                      progress: _halo.value,
                      color: AppColors.redBright,
                      innerRadius: _buttonSize / 2,
                    ),
                  ),
                CustomPaint(
                  size: const Size.square(_ringSize),
                  painter: _RingPainter(
                    progress: progress,
                    color: AppColors.redBright,
                    trackColor: progress > 0
                        ? AppColors.redBright.withValues(alpha: .18)
                        : AppColors.transparent,
                    strokeWidth: 6,
                  ),
                ),
                Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: _down,
                  onPointerMove: _move,
                  onPointerUp: _up,
                  onPointerCancel: _up,
                  child: Transform.scale(
                    scale: 1 - 0.06 * progress,
                    child: Container(
                      width: _buttonSize,
                      height: _buttonSize,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [AppColors.redBright, AppColors.error],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.redBright
                                .withValues(alpha: .40 - .15 * progress),
                            blurRadius: 24,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Text(
                            'SOS',
                            style: TextStyle(
                              color: AppColors.white,
                              fontSize: 34,
                              height: 1,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 3,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            progress > 0 ? 'HOLDING' : 'HOLD',
                            style: const TextStyle(
                              color: AppColors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════
// SMALL PIECES
// ══════════════════════════════════════════════════════════════

/// A round tinted button with a label under it — one of a row.
class _QuickAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _QuickAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: Column(
              children: [
                Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    color: context.soft(color, lightAlpha: .10, darkAlpha: .20),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, color: color, size: 24),
                ),
                const SizedBox(height: 8),
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.25,
                    fontWeight: FontWeight.w700,
                    color: context.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final Widget trailing;

  const _StatusRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: color.withValues(alpha: .13),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: context.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    fontWeight: FontWeight.w600,
                    color: context.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          trailing,
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color background;
  final Color foreground;
  final Color? borderColor;
  final double height;
  final VoidCallback onPressed;

  const _ActionButton({
    required this.label,
    required this.icon,
    required this.background,
    required this.foreground,
    required this.onPressed,
    this.borderColor,
    this.height = 52,
  });

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: borderColor == null
          ? BorderSide.none
          : BorderSide(color: borderColor!, width: 1.4),
    );

    return Semantics(
      button: true,
      child: SizedBox(
        height: height,
        child: Material(
          color: background,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 20, color: foreground),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: foreground,
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A white dot with a ring breathing out of it — the "live" marker on an
/// active alert.
class _PulsingDot extends StatefulWidget {
  const _PulsingDot();

  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  )..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 18,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          final t = _ctrl.value;
          return Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 8 + 10 * t,
                height: 8 + 10 * t,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.white.withValues(alpha: .55 * (1 - t)),
                ),
              ),
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.white,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// An arc from twelve o'clock, clockwise, [progress] of the way round.
class _RingPainter extends CustomPainter {
  final double progress;
  final Color color;
  final Color trackColor;
  final double strokeWidth;

  const _RingPainter({
    required this.progress,
    required this.color,
    required this.trackColor,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(strokeWidth / 2);

    if (trackColor.a > 0) {
      canvas.drawOval(
        rect,
        Paint()
          ..color = trackColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth,
      );
    }

    if (progress <= 0) return;
    canvas.drawArc(
      rect,
      -math.pi / 2,
      2 * math.pi * progress.clamp(0.0, 1.0),
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = strokeWidth,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress ||
      old.color != color ||
      old.trackColor != trackColor ||
      old.strokeWidth != strokeWidth;
}

/// Two soft rings spreading out from the button, half a cycle apart.
class _HaloPainter extends CustomPainter {
  final double progress;
  final Color color;
  final double innerRadius;

  const _HaloPainter({
    required this.progress,
    required this.color,
    required this.innerRadius,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final outer = size.shortestSide / 2;

    for (final offset in const [0.0, 0.5]) {
      final t = (progress + offset) % 1.0;
      canvas.drawCircle(
        center,
        innerRadius + (outer - innerRadius) * t,
        Paint()..color = color.withValues(alpha: .22 * (1 - t)),
      );
    }
  }

  @override
  bool shouldRepaint(_HaloPainter old) => old.progress != progress;
}
