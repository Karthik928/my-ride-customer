import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../core/app_colors.dart';
import '../models/parcel_models.dart';
import '../services/api_service.dart';
import '../services/city_service.dart';
import '../services/places_service.dart';
import '../services/storage_service.dart';
import 'parcel_details_screen.dart';

// ══════════════════════════════════════════════════════════════════════════════
//  DESIGN TOKENS — mirrors _T in home_screen.dart / search_screen.dart
// ══════════════════════════════════════════════════════════════════════════════

abstract final class _T {
  static bool _dark = false;

  static void configure(BuildContext context) {
    _dark = Theme.of(context).brightness == Brightness.dark;
  }

  static Color get bg =>
      _dark ? AppColors.darkScaffoldBg : AppColors.lightScaffoldBg;
  static Color get surface =>
      _dark ? AppColors.darkSurface : AppColors.lightSurface;
  static Color get surfaceElev =>
      _dark ? AppColors.darkSurfaceAlt : AppColors.lightSurfaceAlt;
  static Color get border =>
      _dark ? AppColors.darkBorder : AppColors.lightBorder;
  static Color get textPri =>
      _dark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
  static Color get textSec =>
      _dark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
  static Color get textHint =>
      _dark ? AppColors.darkTextMuted : AppColors.lightTextMuted;

  static const Color green = AppColors.green;
  static const Color drop = AppColors.routeOrange;
  static const Color red = AppColors.error;

  static const double r12 = 12;
  static const double r14 = 14;
  static const double r18 = 18;
  static const double r24 = 24;

  static List<BoxShadow> get shadowSm => [
        BoxShadow(
          color: AppColors.black.withAlpha(12),
          blurRadius: 10,
          offset: const Offset(0, 2),
        ),
      ];

  static List<BoxShadow> get shadowLg => [
        BoxShadow(
          color: AppColors.black.withAlpha(20),
          blurRadius: 22,
          offset: const Offset(0, 8),
        ),
      ];
}

// ══════════════════════════════════════════════════════════════════════════════
//  PARCEL SCREEN  — pickup + drop, each with an address and a contact
// ══════════════════════════════════════════════════════════════════════════════

class ParcelScreen extends StatefulWidget {
  final double? currentLat;
  final double? currentLng;
  final String? currentAddress;

  const ParcelScreen({
    super.key,
    this.currentLat,
    this.currentLng,
    this.currentAddress,
  });

  @override
  State<ParcelScreen> createState() => _ParcelScreenState();
}

class _ParcelScreenState extends State<ParcelScreen> {
  ParcelPoint? _pickup;
  ParcelPoint? _drop;
  bool _switching = false;

  // ── Serviceability ────────────────────────────────────────────────────────
  // Parcel is an intra-city product: both ends must sit in the same serviced
  // city. Epochs discard a lookup whose point has since been changed.
  PointCity? _pickupCity;
  PointCity? _dropCity;
  bool _checkingPickupCity = false;
  bool _checkingDropCity = false;
  int _pickupCityEpoch = 0;
  int _dropCityEpoch = 0;

  @override
  void initState() {
    super.initState();
    final lat = widget.currentLat;
    final lng = widget.currentLng;
    if (lat != null && lng != null) {
      _pickup = ParcelPoint(
        lat: lat,
        lng: lng,
        address: widget.currentAddress?.trim().isNotEmpty == true
            ? widget.currentAddress!.trim()
            : 'Current location',
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _resolveCity(isPickup: true);
      });
    }
  }

  // ── City resolution ───────────────────────────────────────────────────────

  Future<void> _resolveCity({required bool isPickup}) async {
    final point = isPickup ? _pickup : _drop;
    if (point == null) return;

    final epoch = isPickup ? ++_pickupCityEpoch : ++_dropCityEpoch;
    setState(() {
      if (isPickup) {
        _checkingPickupCity = true;
      } else {
        _checkingDropCity = true;
      }
    });

    final result = await CityService.resolvePoint(point.lat, point.lng);
    if (!mounted) return;
    // A newer lookup (or a switch) superseded this one.
    if (isPickup ? epoch != _pickupCityEpoch : epoch != _dropCityEpoch) return;

    final current = isPickup ? _pickup : _drop;
    if (current == null) return;

    setState(() {
      final updated = current.copyWith(
        cityId: result.city?.id ?? '',
        cityName: result.label,
      );
      if (isPickup) {
        _pickup = updated;
        _pickupCity = result;
        _checkingPickupCity = false;
      } else {
        _drop = updated;
        _dropCity = result;
        _checkingDropCity = false;
      }
    });
  }

  bool get _checkingCity => _checkingPickupCity || _checkingDropCity;

  /// Why this booking cannot proceed, or null when it can.
  ///
  /// A point whose city could not be reverse geocoded at all is treated as
  /// unknown rather than unserviceable — a geocoding hiccup should not block a
  /// valid booking, and the fare estimate still has the final say.
  String? get _serviceIssue {
    final pickupCity = _pickupCity;
    final dropCity = _dropCity;

    if (_pickup != null &&
        pickupCity != null &&
        pickupCity.resolved &&
        !pickupCity.serviceable) {
      return 'Service not available in ${pickupCity.label}. '
          'Pick up from a city we serve.';
    }
    if (_drop != null &&
        dropCity != null &&
        dropCity.resolved &&
        !dropCity.serviceable) {
      return 'Service not available in ${dropCity.label}. '
          'Choose a drop inside a city we serve.';
    }
    if (pickupCity?.serviceable == true &&
        dropCity?.serviceable == true &&
        pickupCity!.city!.id != dropCity!.city!.id) {
      return 'Service not available between ${pickupCity.label} and '
          '${dropCity.label}. Parcel delivery works within one city only.';
    }
    return null;
  }

  // ── Address + details flow ────────────────────────────────────────────────

  /// Address search → details sheet. Editing an existing point with [skipSearch]
  /// jumps straight to the details sheet.
  Future<void> _editPoint({
    required bool isPickup,
    bool skipSearch = false,
  }) async {
    HapticFeedback.lightImpact();
    var point = isPickup ? _pickup : _drop;

    if (!skipSearch || point == null) {
      final picked = await showModalBottomSheet<ParcelPoint>(
        context: context,
        isScrollControlled: true,
        backgroundColor: AppColors.transparent,
        builder: (_) => _AddressSearchSheet(
          title: isPickup ? 'Pickup from' : 'Drop to',
        ),
      );
      if (picked == null || !mounted) return;
      // Keep the contact already captured for this slot when only the address
      // is being changed.
      point = point == null
          ? picked
          : picked.copyWith(
              contactName: point.contactName,
              contactPhone: point.contactPhone,
              houseInfo: point.houseInfo,
            );
    }

    if (!mounted) return;
    final detailed = await showModalBottomSheet<ParcelPoint>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.transparent,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => _PointDetailsSheet(
        title: isPickup ? 'Add pickup details' : 'Add delivery details',
        confirmLabel:
            isPickup ? 'Confirm pickup details' : 'Confirm drop details',
        point: point!,
        accent: isPickup ? _T.green : _T.drop,
      ),
    );
    if (detailed == null || !mounted) return;

    setState(() {
      if (isPickup) {
        _pickup = detailed;
      } else {
        _drop = detailed;
      }
    });
    _resolveCity(isPickup: isPickup);
  }

  void _switchPoints() {
    if (_switching) return;
    HapticFeedback.lightImpact();
    setState(() {
      _switching = true;
      final tmp = _pickup;
      _pickup = _drop;
      _drop = tmp;

      // The cities travel with their points; bump both epochs so any lookup
      // still in flight lands on the slot it was started for and is dropped.
      final tmpCity = _pickupCity;
      _pickupCity = _dropCity;
      _dropCity = tmpCity;
      _pickupCityEpoch++;
      _dropCityEpoch++;
      _checkingPickupCity = false;
      _checkingDropCity = false;
    });
    Future.delayed(const Duration(milliseconds: 240), () {
      if (mounted) setState(() => _switching = false);
    });
  }

  bool get _canContinue =>
      _pickup != null &&
      _drop != null &&
      _pickup!.hasContact &&
      _drop!.hasContact &&
      !_checkingCity &&
      _serviceIssue == null;

  void _continue() {
    if (!_canContinue) return;
    HapticFeedback.mediumImpact();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ParcelDetailsScreen(
          pickup: _pickup!,
          drop: _drop!,
        ),
      ),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    _T.configure(context);

    return Scaffold(
      backgroundColor: _T.bg,
      body: Column(
        children: [
          _buildHeader(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
              children: [
                _buildRouteCard(),
                _buildServiceBanner(),
                const SizedBox(height: 22),
                _buildHowItWorks(),
              ],
            ),
          ),
          _buildFooter(),
        ],
      ),
    );
  }

  /// Navy full-bleed bar — the same header the rest of the app uses.
  Widget _buildHeader() {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: AppColors.brandPrimary,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(20)),
      ),
      padding: EdgeInsets.fromLTRB(
        14,
        MediaQuery.of(context).padding.top + 10,
        14,
        20,
      ),
      child: SizedBox(
        height: 42,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Semantics(
              label: 'Go back',
              button: true,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Material(
                  color: AppColors.white.withAlpha(26),
                  shape: CircleBorder(
                    side: BorderSide(color: AppColors.white.withAlpha(46)),
                  ),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => Navigator.maybePop(context),
                    child: const SizedBox(
                      width: 42,
                      height: 42,
                      child: Icon(
                        Icons.arrow_back_ios_new_rounded,
                        color: AppColors.white,
                        size: 15,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const Text(
              'Parcel',
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppColors.white,
                fontSize: 19,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
                height: 1.2,
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: AppColors.white24,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  'Within city',
                  style: TextStyle(
                    color: AppColors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Route card ────────────────────────────────────────────────────────────

  /// Both ends of the booking on one surface: the pickup row, a hairline
  /// carrying the swap control, then the drop row.
  Widget _buildRouteCard() {
    return Container(
      decoration: BoxDecoration(
        color: _T.surface,
        borderRadius: BorderRadius.circular(_T.r18),
        border: Border.all(color: _T.border),
        boxShadow: _T.shadowSm,
      ),
      child: Column(
        children: [
          _buildPointRow(isPickup: true),
          _buildSpineDivider(),
          _buildPointRow(isPickup: false),
        ],
      ),
    );
  }

  Widget _buildPointRow({required bool isPickup}) {
    final point = isPickup ? _pickup : _drop;
    final accent = isPickup ? _T.green : _T.drop;
    final label = isPickup ? 'Pickup' : 'Drop';
    final radius = BorderRadius.vertical(
      top: isPickup ? Radius.circular(_T.r18) : Radius.zero,
      bottom: isPickup ? Radius.zero : Radius.circular(_T.r18),
    );

    return Semantics(
      label:
          point == null ? 'Set $label address' : '$label: ${point.fullAddress}',
      button: true,
      child: Material(
        color: AppColors.transparent,
        borderRadius: radius,
        child: InkWell(
          onTap: () => _editPoint(isPickup: isPickup),
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 14, 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: _RouteNode(color: accent, square: !isPickup),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label.toUpperCase(),
                        style: TextStyle(
                          color: accent,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.4,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        point?.fullAddress ??
                            (isPickup
                                ? 'Where should we collect it?'
                                : 'Where is it going?'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: point == null ? _T.textHint : _T.textPri,
                          fontSize: 14.5,
                          height: 1.35,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (point != null) _buildContactLine(point, isPickup),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  point == null ? Icons.search_rounded : Icons.edit_outlined,
                  size: 19,
                  color: _T.textHint,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The contact captured for one end. Tapping it goes straight to the details
  /// sheet, skipping the address search the surrounding row opens.
  Widget _buildContactLine(ParcelPoint point, bool isPickup) {
    final missing = !point.hasContact;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _editPoint(isPickup: isPickup, skipSearch: true),
        child: Row(
          children: [
            Icon(
              missing
                  ? Icons.error_outline_rounded
                  : Icons.person_outline_rounded,
              size: 15,
              color: missing ? _T.red : _T.textSec,
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                missing
                    ? 'Add contact details'
                    : '${point.contactName} · ${point.contactPhone}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: missing ? _T.red : _T.textSec,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Hairline between the two ends. The dashed stub on the left continues the
  /// route spine between the markers; the swap control sits on the right.
  Widget _buildSpineDivider() {
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 14),
      child: Row(
        children: [
          SizedBox(
            width: 20,
            child: Center(child: _DashedSpine(color: _T.border)),
          ),
          const SizedBox(width: 14),
          Expanded(child: Container(height: 1, color: _T.border)),
          const SizedBox(width: 10),
          _buildSwapButton(),
        ],
      ),
    );
  }

  Widget _buildSwapButton() {
    final enabled = _pickup != null && _drop != null;
    return Semantics(
      label: 'Swap pickup and drop',
      button: true,
      enabled: enabled,
      child: Opacity(
        opacity: enabled ? 1 : 0.4,
        child: Material(
          color: _T.surfaceElev,
          clipBehavior: Clip.antiAlias,
          shape: CircleBorder(side: BorderSide(color: _T.border)),
          child: InkWell(
            onTap: enabled ? _switchPoints : null,
            child: SizedBox(
              width: 34,
              height: 34,
              child: Center(
                child: AnimatedRotation(
                  turns: _switching ? 0.5 : 0,
                  duration: const Duration(milliseconds: 240),
                  child: Icon(
                    Icons.swap_vert_rounded,
                    size: 18,
                    color: _T.textPri,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Serviceability feedback: a spinner while the city is being resolved, then
  /// the blocking reason when there is one.
  Widget _buildServiceBanner() {
    if (_checkingCity) {
      return Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            Text(
              'Checking availability…',
              style: TextStyle(color: _T.textSec, fontSize: 13),
            ),
          ],
        ),
      );
    }

    final issue = _serviceIssue;
    if (issue == null) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.errorSoft,
        borderRadius: BorderRadius.circular(_T.r14),
        border: Border.all(color: _T.red.withAlpha(60)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline_rounded, color: _T.red, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              issue,
              style: const TextStyle(
                color: AppColors.lightTextPrimary,
                fontSize: 13.5,
                height: 1.35,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── How it works ──────────────────────────────────────────────────────────

  /// Three-step primer, in place of the old illustrated banner — it answers the
  /// question a first-time sender actually has.
  Widget _buildHowItWorks() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 2),
      decoration: BoxDecoration(
        color: _T.surfaceElev,
        borderRadius: BorderRadius.circular(_T.r18),
        border: Border.all(color: _T.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'HOW IT WORKS',
            style: TextStyle(
              color: _T.textHint,
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.4,
            ),
          ),
          const SizedBox(height: 14),
          _buildStep(
            1,
            'Set both ends',
            'Pickup and drop addresses, each with someone to contact.',
          ),
          _buildStep(
            2,
            'Choose a vehicle',
            'Compare fares and pay however you like.',
          ),
          _buildStep(
            3,
            'Follow it live',
            'Track the rider from collection through to delivery.',
          ),
        ],
      ),
    );
  }

  Widget _buildStep(int number, String title, String body) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: AppColors.brandPrimary,
              shape: BoxShape.circle,
            ),
            child: Text(
              '$number',
              style: const TextStyle(
                color: AppColors.white,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: _T.textPri,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: TextStyle(
                    color: _T.textSec,
                    fontSize: 12.5,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFooter() {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                onPressed: _canContinue ? _continue : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.brandPrimary,
                  disabledBackgroundColor: _T.surfaceElev,
                  foregroundColor: AppColors.white,
                  disabledForegroundColor: _T.textHint,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(_T.r14),
                  ),
                ),
                child: const Text(
                  'Continue',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'By continuing, you agree to our T&Cs.\n'
              'Prohibited items cannot be shipped.',
              textAlign: TextAlign.center,
              style: TextStyle(color: _T.textHint, fontSize: 12, height: 1.4),
            ),
          ],
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  ADDRESS SEARCH SHEET
// ══════════════════════════════════════════════════════════════════════════════

class _AddressSearchSheet extends StatefulWidget {
  final String title;

  const _AddressSearchSheet({required this.title});

  @override
  State<_AddressSearchSheet> createState() => _AddressSearchSheetState();
}

class _AddressSearchSheetState extends State<_AddressSearchSheet> {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();

  List<PlaceResult> _predictions = [];
  bool _searching = false;
  bool _locating = false;
  Timer? _debounce;
  String? _sessionToken;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    if (value.trim().length < 3) {
      setState(() {
        _predictions = [];
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);
    _sessionToken ??= PlacesService.newSessionToken();
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final results = await PlacesService.autocomplete(
        value.trim(),
        sessionToken: _sessionToken,
      );
      if (!mounted) return;
      setState(() {
        _predictions = results;
        _searching = false;
      });
    });
  }

  Future<void> _pickPrediction(PlaceResult p) async {
    HapticFeedback.selectionClick();
    final token = _sessionToken ?? PlacesService.newSessionToken();
    _sessionToken = null;
    setState(() => _searching = true);

    final ll = await PlacesService.getLatLng(p.placeId, sessionToken: token) ??
        await PlacesService.geocodeAddress(p.fullText);
    if (!mounted) return;
    setState(() => _searching = false);

    if (ll == null) {
      _snack('Could not locate that address. Try another one.');
      return;
    }
    Navigator.pop(
      context,
      ParcelPoint(lat: ll.lat, lng: ll.lng, address: p.fullText),
    );
  }

  Future<void> _useCurrentLocation() async {
    if (_locating) return;
    HapticFeedback.lightImpact();
    setState(() => _locating = true);
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (mounted) _snack('Location permission denied');
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      final address = await PlacesService.reverseGeocode(
        pos.latitude,
        pos.longitude,
      );
      if (!mounted) return;
      Navigator.pop(
        context,
        ParcelPoint(
          lat: pos.latitude,
          lng: pos.longitude,
          address: address ?? 'Current location',
        ),
      );
    } catch (_) {
      if (mounted) _snack('Could not get your location');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    _T.configure(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        height: MediaQuery.of(context).size.height * 0.88,
        decoration: BoxDecoration(
          color: _T.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(_T.r24)),
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  const SizedBox(width: 40),
                  Expanded(
                    child: Text(
                      widget.title,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: _T.textPri,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close_rounded, color: _T.textPri),
                    tooltip: 'Close',
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _ctrl,
                focusNode: _focus,
                onChanged: _onChanged,
                textInputAction: TextInputAction.search,
                style: TextStyle(color: _T.textPri, fontSize: 15),
                decoration: InputDecoration(
                  hintText: 'Search address',
                  hintStyle: TextStyle(color: _T.textHint),
                  prefixIcon: Icon(Icons.search_rounded, color: _T.textHint),
                  filled: true,
                  fillColor: _T.surfaceElev,
                  contentPadding: const EdgeInsets.symmetric(vertical: 4),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(26),
                    borderSide: BorderSide(color: _T.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(26),
                    borderSide: BorderSide(color: _T.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(26),
                    borderSide: const BorderSide(color: AppColors.blueDeep),
                  ),
                ),
              ),
            ),
            if (_searching) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.only(top: 8),
                children: [
                  if (_predictions.isEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                      child: Text(
                        'SUGGESTIONS',
                        style: TextStyle(
                          color: _T.textHint,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.4,
                        ),
                      ),
                    ),
                    ListTile(
                      onTap: _locating ? null : _useCurrentLocation,
                      leading: _locating
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.near_me_rounded,
                              color: AppColors.blueDeep),
                      title: Text(
                        'Your current location',
                        style: TextStyle(
                          color: _T.textPri,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                  ..._predictions.map(
                    (p) => ListTile(
                      onTap: () => _pickPrediction(p),
                      leading:
                          Icon(Icons.location_on_outlined, color: _T.textHint),
                      title: Text(
                        p.mainText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _T.textPri,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      subtitle: Text(
                        p.secondaryText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: _T.textSec, fontSize: 12.5),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  POINT DETAILS SHEET  — map + contact for one end of the booking
// ══════════════════════════════════════════════════════════════════════════════

class _PointDetailsSheet extends StatefulWidget {
  final String title;
  final String confirmLabel;
  final ParcelPoint point;
  final Color accent;

  const _PointDetailsSheet({
    required this.title,
    required this.confirmLabel,
    required this.point,
    required this.accent,
  });

  @override
  State<_PointDetailsSheet> createState() => _PointDetailsSheetState();
}

class _PointDetailsSheetState extends State<_PointDetailsSheet> {
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _houseCtrl = TextEditingController();

  late double _lat;
  late double _lng;
  late String _address;

  bool _useMyContact = false;
  bool _loadingProfile = false;
  bool _resolvingAddress = false;
  Timer? _cameraDebounce;

  @override
  void initState() {
    super.initState();
    _lat = widget.point.lat;
    _lng = widget.point.lng;
    _address = widget.point.address;
    _nameCtrl.text = widget.point.contactName;
    _phoneCtrl.text = widget.point.contactPhone;
    _houseCtrl.text = widget.point.houseInfo;
  }

  @override
  void dispose() {
    _cameraDebounce?.cancel();
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _houseCtrl.dispose();
    super.dispose();
  }

  bool get _valid =>
      _nameCtrl.text.trim().isNotEmpty && _phoneCtrl.text.trim().length >= 10;

  /// Dragging the map re-points the marker; the label follows on idle.
  void _onCameraMove(CameraPosition pos) {
    _lat = pos.target.latitude;
    _lng = pos.target.longitude;
  }

  void _onCameraIdle() {
    _cameraDebounce?.cancel();
    _cameraDebounce = Timer(const Duration(milliseconds: 350), () async {
      if (!mounted) return;
      setState(() => _resolvingAddress = true);
      final addr = await PlacesService.reverseGeocode(_lat, _lng);
      if (!mounted) return;
      setState(() {
        if (addr != null) _address = addr;
        _resolvingAddress = false;
      });
    });
  }

  Future<void> _toggleMyContact(bool? value) async {
    final on = value ?? false;
    setState(() => _useMyContact = on);
    if (!on) return;

    setState(() => _loadingProfile = true);
    try {
      final token = await StorageService.getToken();
      String name = '';
      String phone = await StorageService.getPhone() ?? '';
      if (token != null && token.isNotEmpty) {
        final res = await ApiService.getProfile(token);
        if (res['success'] == true && res['data'] is Map) {
          final data = Map<String, dynamic>.from(res['data'] as Map);
          name = data['name']?.toString() ?? '';
          final p = data['phone']?.toString() ?? '';
          if (p.isNotEmpty) phone = p;
        }
      }
      if (!mounted) return;
      setState(() {
        if (name.isNotEmpty) _nameCtrl.text = name;
        if (phone.isNotEmpty) _phoneCtrl.text = _digits(phone);
        _loadingProfile = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingProfile = false);
    }
  }

  /// Backend expects a bare 10-digit number; strip +91 / spaces / dashes.
  String _digits(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    return digits.length > 10 ? digits.substring(digits.length - 10) : digits;
  }

  void _confirm() {
    if (!_valid) return;
    HapticFeedback.mediumImpact();
    Navigator.pop(
      context,
      widget.point.copyWith(
        lat: _lat,
        lng: _lng,
        address: _address,
        contactName: _nameCtrl.text.trim(),
        contactPhone: _digits(_phoneCtrl.text),
        houseInfo: _houseCtrl.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    _T.configure(context);
    final size = MediaQuery.of(context).size;

    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        height: size.height * 0.92,
        decoration: BoxDecoration(
          color: _T.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(_T.r24)),
        ),
        child: Column(
          children: [
            // ── Title bar ──
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 6),
              child: Row(
                children: [
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.title,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: _T.textPri,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                ],
              ),
            ),
            // ── Map ──
            SizedBox(
              height: size.height * 0.28,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  GoogleMap(
                    initialCameraPosition: CameraPosition(
                      target: LatLng(_lat, _lng),
                      zoom: 16.5,
                    ),
                    onCameraMove: _onCameraMove,
                    onCameraIdle: _onCameraIdle,
                    myLocationButtonEnabled: false,
                    zoomControlsEnabled: false,
                    mapToolbarEnabled: false,
                  ),
                  // Centre pin — the map moves under it.
                  Padding(
                    padding: const EdgeInsets.only(bottom: 28),
                    child: Icon(
                      Icons.location_on_rounded,
                      size: 40,
                      color: widget.accent,
                    ),
                  ),
                  Positioned(
                    left: 12,
                    right: 12,
                    top: 12,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: _T.surface,
                        borderRadius: BorderRadius.circular(_T.r12),
                        boxShadow: _T.shadowLg,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              _address,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  TextStyle(color: _T.textPri, fontSize: 13.5),
                            ),
                          ),
                          if (_resolvingAddress)
                            const SizedBox(
                              width: 14,
                              height: 14,
                              child:
                                  CircularProgressIndicator(strokeWidth: 1.8),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // ── Form ──
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                children: [
                  _field(
                    controller: _nameCtrl,
                    label: 'Name*',
                    icon: Icons.person_outline_rounded,
                    onChanged: (_) => setState(() {}),
                  ),
                  Row(
                    children: [
                      Checkbox(
                        value: _useMyContact,
                        onChanged: _loadingProfile ? null : _toggleMyContact,
                      ),
                      Expanded(
                        child: Text(
                          'Use my contact for this booking',
                          style: TextStyle(color: _T.textPri, fontSize: 14),
                        ),
                      ),
                      if (_loadingProfile)
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                    ],
                  ),
                  _field(
                    controller: _phoneCtrl,
                    label: 'Phone Number*',
                    icon: Icons.phone_outlined,
                    keyboardType: TextInputType.phone,
                    maxLength: 10,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (_) => setState(() {}),
                  ),
                  _field(
                    controller: _houseCtrl,
                    label: 'Floor/Door No, Building',
                    icon: Icons.apartment_rounded,
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    height: 52,
                    child: ElevatedButton(
                      onPressed: _valid ? _confirm : null,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.brandPrimary,
                        disabledBackgroundColor: _T.surfaceElev,
                        foregroundColor: AppColors.white,
                        disabledForegroundColor: _T.textHint,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(_T.r14),
                        ),
                      ),
                      child: Text(
                        widget.confirmLabel,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    TextInputType? keyboardType,
    int? maxLength,
    List<TextInputFormatter>? inputFormatters,
    ValueChanged<String>? onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: TextField(
        controller: controller,
        keyboardType: keyboardType,
        maxLength: maxLength,
        inputFormatters: inputFormatters,
        onChanged: onChanged,
        style: TextStyle(color: _T.textPri, fontSize: 15),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: TextStyle(color: _T.textHint),
          counterText: '',
          prefixIcon: Icon(icon, color: _T.textHint, size: 20),
          enabledBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: _T.border),
          ),
          focusedBorder: const UnderlineInputBorder(
            borderSide: BorderSide(color: AppColors.blueDeep),
          ),
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  SMALL WIDGETS
// ══════════════════════════════════════════════════════════════════════════════

/// Marker for one end of the route. Pickup is a ring, drop a rounded square —
/// the shape alone tells the two apart when the colours are hard to read.
class _RouteNode extends StatelessWidget {
  final Color color;
  final bool square;

  const _RouteNode({required this.color, this.square = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        color: color,
        shape: square ? BoxShape.rectangle : BoxShape.circle,
        borderRadius: square ? BorderRadius.circular(6) : null,
      ),
      child: Center(
        child: Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            color: AppColors.white,
            shape: square ? BoxShape.rectangle : BoxShape.circle,
            borderRadius: square ? BorderRadius.circular(1.5) : null,
          ),
        ),
      ),
    );
  }
}

/// The dashed run of the route spine between the two markers.
class _DashedSpine extends StatelessWidget {
  /// Length of the spine run between the two markers.
  static const double _height = 22;

  final Color color;

  const _DashedSpine({required this.color});

  @override
  Widget build(BuildContext context) {
    const dash = 3.0;
    const gap = 3.0;
    final count = (_height / (dash + gap)).floor().clamp(1, 12);
    return SizedBox(
      width: 2,
      height: _height,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: List.generate(
          count,
          (_) => SizedBox(
            width: 2,
            height: dash,
            child: ColoredBox(color: color),
          ),
        ),
      ),
    );
  }
}
