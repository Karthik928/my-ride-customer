// ignore_for_file: use_build_context_synchronously
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'package:myride/core/app_colors.dart';
import 'package:myride/services/places_service.dart';

// ══════════════════════════════════════════════════════════════════════════════
//  RESULT
// ══════════════════════════════════════════════════════════════════════════════

/// What [LocationPickerScreen] hands back to its caller.
class PickedPlace {
  final double lat;
  final double lng;
  final String address;

  const PickedPlace({
    required this.lat,
    required this.lng,
    required this.address,
  });
}

// ══════════════════════════════════════════════════════════════════════════════
//  LOCATION PICKER  —  drag the map, the pin stays put
// ══════════════════════════════════════════════════════════════════════════════

class LocationPickerScreen extends StatefulWidget {
  /// Where the camera opens. Falls back to the device position, then to a
  /// country-level view of India.
  final LatLng? initialTarget;

  /// Colours the pin and the copy for pickup vs. destination.
  final bool isPickup;

  /// Prefills the search box so the rider can refine what they already typed.
  final String? initialQuery;

  const LocationPickerScreen({
    super.key,
    this.initialTarget,
    this.isPickup = true,
    this.initialQuery,
  });

  @override
  State<LocationPickerScreen> createState() => _LocationPickerScreenState();
}

class _LocationPickerScreenState extends State<LocationPickerScreen>
    with TickerProviderStateMixin {
  static const LatLng _indiaCenter = LatLng(20.5937, 78.9629);

  final Completer<GoogleMapController> _mapCtrl = Completer();

  LatLng _target = _indiaCenter;
  String? _address;
  bool _resolving = false;
  bool _moving = false;
  bool _locating = false;
  bool _confirming = false;

  /// Guards against a slow reverse-geocode overwriting a newer one.
  int _geocodeEpoch = 0;

  /// The point the current label describes, so an idle on the same spot does
  /// not trigger a second lookup.
  LatLng? _lastResolved;

  // ── Search ────────────────────────────────────────────────────────────────
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  List<PlaceResult> _predictions = [];
  bool _searching = false;
  Timer? _searchDebounce;
  String? _sessionToken;

  // ── Pin lift animation ────────────────────────────────────────────────────
  late final AnimationController _liftCtrl;
  late final Animation<double> _lift;

  bool get _dark => Theme.of(context).brightness == Brightness.dark;

  Color get _accent => widget.isPickup ? AppColors.green : AppColors.error;

  @override
  void initState() {
    super.initState();

    _liftCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
    _lift = CurvedAnimation(parent: _liftCtrl, curve: Curves.easeOut);

    _searchFocus.addListener(() {
      if (mounted) setState(() {});
    });

    final seedQuery = widget.initialQuery?.trim() ?? '';
    if (seedQuery.length >= 3) _searchCtrl.text = seedQuery;

    if (widget.initialTarget != null) {
      _target = widget.initialTarget!;
      _resolveAddress(_target);
    } else {
      _seedFromDevice();
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _liftCtrl.dispose();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  // ── Seed camera from the device's last known fix (instant), then GPS ───────

  Future<void> _seedFromDevice() async {
    try {
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return;
      }
      final last = await Geolocator.getLastKnownPosition();
      if (!mounted) return;
      if (last != null) {
        await _moveTo(LatLng(last.latitude, last.longitude), zoom: 16.5);
      }
      final fresh = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 6),
        ),
      );
      if (!mounted) return;
      await _moveTo(LatLng(fresh.latitude, fresh.longitude), zoom: 16.5);
    } catch (e) {
      debugPrint('Picker seed error: $e');
    }
  }

  // ── Camera ────────────────────────────────────────────────────────────────

  Future<void> _moveTo(LatLng pos, {double zoom = 16.5}) async {
    _target = pos;
    if (!_mapCtrl.isCompleted) {
      // No camera yet, so no idle callback is coming — resolve it ourselves.
      _resolveAddress(pos);
      if (mounted) setState(() {});
      return;
    }
    final ctrl = await _mapCtrl.future;
    // onCameraIdle resolves the address once the animation settles.
    await ctrl.animateCamera(CameraUpdate.newLatLngZoom(pos, zoom));
  }

  void _onCameraMoveStarted() {
    if (_moving) return;
    _moving = true;
    _liftCtrl.forward();
    if (mounted) setState(() {});
  }

  void _onCameraMove(CameraPosition pos) => _target = pos.target;

  void _onCameraIdle() {
    if (_moving) {
      _moving = false;
      _liftCtrl.reverse();
      HapticFeedback.selectionClick();
      if (mounted) setState(() {});
    }
    _resolveAddress(_target);
  }

  // ── Reverse geocode ───────────────────────────────────────────────────────

  Future<void> _resolveAddress(LatLng pos) async {
    // The camera settling on a point we already labelled (e.g. the first idle
    // after opening) is not worth another round trip.
    final last = _lastResolved;
    if (last != null &&
        _address != null &&
        Geolocator.distanceBetween(
              last.latitude,
              last.longitude,
              pos.latitude,
              pos.longitude,
            ) <
            5) {
      return;
    }
    _lastResolved = pos;

    final epoch = ++_geocodeEpoch;
    if (mounted) {
      setState(() {
        _resolving = true;
        _address = null;
      });
    }

    String? label =
        await PlacesService.reverseGeocode(pos.latitude, pos.longitude);

    // Google gives the better label; the on-device geocoder is the safety net.
    if (label == null || label.trim().isEmpty) {
      try {
        final marks =
            await placemarkFromCoordinates(pos.latitude, pos.longitude);
        if (marks.isNotEmpty) {
          final p = marks.first;
          final parts = [p.name, p.subLocality, p.locality, p.postalCode]
              .where((s) => s != null && s.trim().isNotEmpty)
              .cast<String>()
              .toList();
          if (parts.isNotEmpty) label = parts.take(3).join(', ');
        }
      } catch (e) {
        debugPrint('Picker placemark error: $e');
      }
    }

    if (!mounted || epoch != _geocodeEpoch) return;
    setState(() {
      _address = (label != null && label.trim().isNotEmpty)
          ? label.trim()
          : 'Dropped pin · ${pos.latitude.toStringAsFixed(5)}, '
              '${pos.longitude.toStringAsFixed(5)}';
      _resolving = false;
    });
  }

  // ── My location ───────────────────────────────────────────────────────────

  Future<void> _recenterOnMe() async {
    if (_locating) return;
    setState(() => _locating = true);
    HapticFeedback.lightImpact();
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _snack('Turn on location services to use this');
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        _snack('Location permission denied');
        return;
      }

      Position? pos;
      try {
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 6),
          ),
        );
      } catch (_) {
        pos = await Geolocator.getLastKnownPosition();
      }
      if (!mounted || pos == null) return;
      await _moveTo(LatLng(pos.latitude, pos.longitude));
    } catch (e) {
      debugPrint('Picker recenter error: $e');
      if (mounted) _snack('Could not get your location');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  // ── Search ────────────────────────────────────────────────────────────────

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    final q = value.trim();
    if (q.length < 3) {
      setState(() {
        _predictions = [];
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);
    _sessionToken ??= PlacesService.newSessionToken();
    _searchDebounce = Timer(const Duration(milliseconds: 280), () async {
      final results = await PlacesService.autocomplete(
        q,
        sessionToken: _sessionToken,
        originLat: _target.latitude,
        originLng: _target.longitude,
      );
      if (!mounted) return;
      setState(() {
        _predictions = results;
        _searching = false;
      });
    });
  }

  Future<void> _onPredictionTap(PlaceResult p) async {
    HapticFeedback.selectionClick();
    _searchFocus.unfocus();
    setState(() {
      _searchCtrl.text = p.mainText;
      _predictions = [];
      _searching = false;
    });
    final token = _sessionToken ?? PlacesService.newSessionToken();
    _sessionToken = null;
    final ll = await PlacesService.getLatLng(p.placeId, sessionToken: token);
    if (!mounted) return;
    if (ll == null) {
      _snack('Could not open that place on the map');
      return;
    }
    await _moveTo(LatLng(ll.lat, ll.lng), zoom: 17);
  }

  // ── Confirm ───────────────────────────────────────────────────────────────

  void _confirm() {
    if (_confirming || _resolving) return;
    _confirming = true;
    HapticFeedback.mediumImpact();
    Navigator.pop(
      context,
      PickedPlace(
        lat: _target.latitude,
        lng: _target.longitude,
        address: _address ??
            '${_target.latitude.toStringAsFixed(5)}, '
                '${_target.longitude.toStringAsFixed(5)}',
      ),
    );
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        ),
      );
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  BUILD
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final topInset = media.padding.top + 74;
    final bottomInset = media.padding.bottom + 172;

    final surface = _dark ? AppColors.darkSurface : AppColors.lightSurface;
    final textPri =
        _dark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSec =
        _dark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
    final border = _dark ? AppColors.darkBorder : AppColors.lightBorder;

    return Scaffold(
      backgroundColor:
          _dark ? AppColors.darkScaffoldBg : AppColors.lightScaffoldBg,
      body: Stack(
        children: [
          // ── Map ────────────────────────────────────────────────────────────
          GoogleMap(
            initialCameraPosition: CameraPosition(
              target: _target,
              zoom: widget.initialTarget != null ? 16.5 : 5,
            ),
            // Keeps the camera target under the pin drawn in the same insets.
            padding: EdgeInsets.only(top: topInset, bottom: bottomInset),
            onMapCreated: (c) {
              if (!_mapCtrl.isCompleted) _mapCtrl.complete(c);
            },
            onCameraMoveStarted: _onCameraMoveStarted,
            onCameraMove: _onCameraMove,
            onCameraIdle: _onCameraIdle,
            onTap: (_) => _searchFocus.unfocus(),
            myLocationEnabled: true,
            myLocationButtonEnabled: false,
            zoomControlsEnabled: false,
            compassEnabled: false,
            mapToolbarEnabled: false,
            buildingsEnabled: true,
          ),

          // ── Centre pin ─────────────────────────────────────────────────────
          IgnorePointer(
            child: Padding(
              padding: EdgeInsets.only(top: topInset, bottom: bottomInset),
              child: Center(
                child: AnimatedBuilder(
                  animation: _lift,
                  builder: (_, __) => _CenterPin(
                    lift: _lift.value,
                    color: _accent,
                    label: _moving
                        ? null
                        : (widget.isPickup ? 'Pickup here' : 'Drop here'),
                  ),
                ),
              ),
            ),
          ),

          // ── Recenter FAB ───────────────────────────────────────────────────
          Positioned(
            right: 16,
            bottom: bottomInset + 12,
            child: _RoundButton(
              busy: _locating,
              icon: Icons.my_location_rounded,
              // Sits clear of the address card, which is shorter than the map
              // inset it reserves.
              bg: surface,
              fg: AppColors.green,
              border: border,
              onTap: _recenterOnMe,
            ),
          ),

          // ── Address + confirm ──────────────────────────────────────────────
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _buildBottomCard(surface, textPri, textSec, border, media),
          ),

          // ── Top bar + search (last, so its dropdown floats above) ──────────
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _buildTopBar(surface, textPri, textSec, border, media),
          ),
        ],
      ),
    );
  }

  // ── Top bar ───────────────────────────────────────────────────────────────

  Widget _buildTopBar(
    Color surface,
    Color textPri,
    Color textSec,
    Color border,
    MediaQueryData media,
  ) {
    final showResults = _searchFocus.hasFocus &&
        _searchCtrl.text.trim().length >= 3 &&
        (_predictions.isNotEmpty || _searching);

    return Padding(
      padding: EdgeInsets.fromLTRB(16, media.padding.top + 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _RoundButton(
                icon: Icons.arrow_back_rounded,
                bg: surface,
                fg: textPri,
                border: border,
                onTap: () => Navigator.pop(context),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Container(
                  height: 46,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: border),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.black.withAlpha(20),
                        blurRadius: 14,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.search_rounded, size: 18, color: textSec),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _searchCtrl,
                          focusNode: _searchFocus,
                          onChanged: _onSearchChanged,
                          textInputAction: TextInputAction.search,
                          style: TextStyle(
                            color: textPri,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w500,
                          ),
                          decoration: InputDecoration(
                            isCollapsed: true,
                            border: InputBorder.none,
                            hintText: 'Search to move the map',
                            hintStyle: TextStyle(
                              color: textSec.withAlpha(150),
                              fontSize: 14,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ),
                      ),
                      if (_searchCtrl.text.isNotEmpty)
                        GestureDetector(
                          onTap: () {
                            _searchCtrl.clear();
                            setState(() => _predictions = []);
                          },
                          child: Icon(
                            Icons.close_rounded,
                            size: 17,
                            color: textSec,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (showResults)
            Container(
              margin: const EdgeInsets.only(top: 8),
              constraints: BoxConstraints(maxHeight: media.size.height * 0.42),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: border),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.black.withAlpha(26),
                    blurRadius: 20,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: _searching && _predictions.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      child: Center(
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: _accent,
                          ),
                        ),
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: _predictions.length,
                      separatorBuilder: (_, __) => Container(
                        height: 1,
                        margin: const EdgeInsets.only(left: 48),
                        color: border,
                      ),
                      itemBuilder: (_, i) {
                        final p = _predictions[i];
                        return ListTile(
                          dense: true,
                          leading: Icon(
                            Icons.place_outlined,
                            size: 19,
                            color: textSec,
                          ),
                          title: Text(
                            p.mainText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: textPri,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: p.secondaryText.isEmpty
                              ? null
                              : Text(
                                  p.secondaryText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: textSec,
                                    fontSize: 12,
                                  ),
                                ),
                          onTap: () => _onPredictionTap(p),
                        );
                      },
                    ),
            ),
        ],
      ),
    );
  }

  // ── Bottom card ───────────────────────────────────────────────────────────

  Widget _buildBottomCard(
    Color surface,
    Color textPri,
    Color textSec,
    Color border,
    MediaQueryData media,
  ) {
    return Container(
      padding: EdgeInsets.fromLTRB(18, 16, 18, media.padding.bottom + 16),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        border: Border(top: BorderSide(color: border)),
        boxShadow: [
          BoxShadow(
            color: AppColors.black.withAlpha(28),
            blurRadius: 24,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.isPickup ? 'SET PICKUP POINT' : 'SET DROP POINT',
            style: TextStyle(
              color: textSec,
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.4,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: _accent.withAlpha(28),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(Icons.place_rounded, color: _accent, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _resolving
                    ? Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              height: 13,
                              decoration: BoxDecoration(
                                color: border,
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Container(
                              height: 11,
                              width: 140,
                              decoration: BoxDecoration(
                                color: border,
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                          ],
                        ),
                      )
                    : Text(
                        _address ?? 'Move the map to pick a point',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: textPri,
                          fontSize: 14.5,
                          height: 1.35,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                        ),
                      ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 52,
            child: ElevatedButton(
              onPressed: _resolving ? null : _confirm,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.brandPrimary,
                disabledBackgroundColor: AppColors.brandPrimary.withAlpha(90),
                foregroundColor: AppColors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: Text(
                widget.isPickup ? 'Confirm pickup' : 'Confirm destination',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  PIN
// ══════════════════════════════════════════════════════════════════════════════

class _CenterPin extends StatelessWidget {
  final double lift;
  final Color color;
  final String? label;

  const _CenterPin({required this.lift, required this.color, this.label});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedOpacity(
          opacity: label == null ? 0 : 1,
          duration: const Duration(milliseconds: 160),
          child: Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: AppColors.brandPrimary,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              label ?? '',
              style: const TextStyle(
                color: AppColors.white,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        Transform.translate(
          offset: Offset(0, -10 * lift),
          child: Icon(Icons.location_on_rounded, color: color, size: 44),
        ),
        // Ground shadow — shrinks as the pin lifts, which reads as height.
        Transform.translate(
          offset: const Offset(0, -6),
          child: Container(
            width: 12 - 4 * lift,
            height: 5 - 1.5 * lift,
            decoration: BoxDecoration(
              color: AppColors.black.withAlpha((60 - 25 * lift).round()),
              borderRadius: BorderRadius.circular(6),
            ),
          ),
        ),
      ],
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  ROUND BUTTON
// ══════════════════════════════════════════════════════════════════════════════

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final Color bg;
  final Color fg;
  final Color border;
  final VoidCallback onTap;
  final bool busy;

  const _RoundButton({
    required this.icon,
    required this.bg,
    required this.fg,
    required this.border,
    required this.onTap,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: bg,
      shape: CircleBorder(side: BorderSide(color: border)),
      elevation: 3,
      shadowColor: AppColors.black.withAlpha(40),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 46,
          height: 46,
          child: busy
              ? Center(
                  child: SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                  ),
                )
              : Icon(icon, color: fg, size: 20),
        ),
      ),
    );
  }
}
