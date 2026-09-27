// ignore_for_file: use_build_context_synchronously
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import '../core/active_ride_guard.dart';
import '../core/app_colors.dart';
import '../core/env.dart';
import '../core/screen_theme.dart';
import '../core/vehicle_art.dart';
import '../models/ride_stop.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../services/vehicle_catalog.dart';
import 'intercity_screen.dart';
// Only used by the disabled mid-booking top-up (_openWallet, below).
// import 'wallet_screen.dart';

// ══════════════════════════════════════════════════════════════════════════════
//  DESIGN TOKENS  —  semantic/brand accents only (NOT theme-dependent)
//  Everything that IS theme-dependent is read via context.* (ScreenThemeX)
// ══════════════════════════════════════════════════════════════════════════════

abstract final class _A {
  // Brand
  static const Color blue = AppColors.brandPrimary; // accent = brand navy

  // Semantics
  static const Color green = AppColors.green;
  static const Color red = AppColors.error;
  static const Color redLight = AppColors.errorSoft;
  static const Color redDark = AppColors.errorSurfaceDark;
  static const Color amber = AppColors.amber;
  static const Color amberLight = AppColors.amberSoft;
  static const Color amberDark = AppColors.amberSurfaceDark;
  static const Color orange = AppColors.routeOrange;
  static const Color purple = AppColors.purple;

  // Map pin colours
  static const Color pinPickup = AppColors.green;
  static const Color pinDrop = AppColors.error;

  // Elevation shadows
  static List<BoxShadow> shadowMd = [
    const BoxShadow(
      color: AppColors.overlayBlack07,
      blurRadius: 14,
      offset: Offset(0, 4),
    ),
  ];
  static List<BoxShadow> shadowBlue = [
    BoxShadow(
      color: blue.withValues(alpha: 0.28),
      blurRadius: 18,
      offset: const Offset(0, 6),
    ),
  ];

  // Radii
  static const double r8 = 8;
  static const double r12 = 12;
  static const double r14 = 14;
  static const double r20 = 20;
}

// ── Theme-aware helpers (need BuildContext) ───────────────────────────────────
// These replace the old _T.blueLight, _T.redLight, etc. surface tints
// that need to differ between light and dark mode.

extension _ThemeHelpers on BuildContext {
  /// Tinted surface for selected ride tile / payment row
  Color get selectedSurface => soft(_A.blue, lightAlpha: 0.08, darkAlpha: 0.20);

  /// Error surface
  Color errorSurface(bool isAmber) => isDarkMode
      ? (isAmber ? _A.amberDark : _A.redDark)
      : (isAmber ? _A.amberLight : _A.redLight);

  Color amberSurface() => isDarkMode ? _A.amberDark : _A.amberLight;

  /// Tinted surface for anything wallet-related (balance chips, split rows)
  Color get walletSurface => soft(_A.green, lightAlpha: 0.10, darkAlpha: 0.22);
}

// ══════════════════════════════════════════════════════════════════════════════
//  MONEY FORMATTING
// ══════════════════════════════════════════════════════════════════════════════

final NumberFormat _inrWhole =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
final NumberFormat _inrPaise =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);

/// `₹1,223` for whole rupees, `₹1,223.50` when a wallet balance carries paise.
String _money(num value) {
  final v = value.toDouble();
  return v == v.roundToDouble() ? _inrWhole.format(v) : _inrPaise.format(v);
}

// ══════════════════════════════════════════════════════════════════════════════
//  PAYMENT METHODS
// ══════════════════════════════════════════════════════════════════════════════

/// The payment codes the ride API accepts, with the presentation each one gets.
abstract final class _Pay {
  static const String cash = 'CASH';
  //static const String online = 'ONLINE';
  static const String wallet = 'WALLET';

  static String label(String code) => switch (code) {
        wallet => 'MyRide Wallet',
        //online => 'Online',
        _ => 'Cash',
      };

  /// Short form used inside a split line ("₹100 wallet · ₹150 cash").
  static String shortLabel(String code) => switch (code) {
        wallet => 'wallet',
       // online => 'online',
        _ => 'cash',
      };

  static IconData icon(String code) => switch (code) {
        wallet => Icons.account_balance_wallet_rounded,
        //online => Icons.qr_code_2_rounded,
        _ => Icons.payments_rounded,
      };

  static Color color(String code) => switch (code) {
        wallet => _A.blue,
        //online => _A.purple,
        _ => _A.green,
      };
}

/// What the rider pays with.
///
/// The wallet is a switch rather than a third method competing with cash and
/// online: [useWallet] is opt-in and starts off, so a balance is only spent
/// when the rider asks for it. [method] is always CASH or ONLINE and settles
/// the fare — or whatever the wallet does not cover of it.
class _PaymentSelection {
  final bool useWallet;
  final String method;

  const _PaymentSelection({
    this.useWallet = false,
    this.method = _Pay.cash,
  });

  _PaymentSelection copyWith({bool? useWallet, String? method}) =>
      _PaymentSelection(
        useWallet: useWallet ?? this.useWallet,
        method: method ?? this.method,
      );
}

/// Outcome of the payment sheet. Only a method can be picked while wallet
/// top-up is switched off — see the ADD MONEY note in wallet_screen.dart. The
/// second outcome, the rider asking to top up first, is commented out below.
sealed class _PaymentSheetResult {
  const _PaymentSheetResult();
}

class _PaymentChosen extends _PaymentSheetResult {
  final _PaymentSelection selection;
  const _PaymentChosen(this.selection);
}

// class _AddMoneyRequested extends _PaymentSheetResult {
//   const _AddMoneyRequested();
// }

// ══════════════════════════════════════════════════════════════════════════════
//  POLYLINE DECODER
// ══════════════════════════════════════════════════════════════════════════════

List<LatLng> _decodePolyline(String encoded) {
  final List<LatLng> points = [];
  int index = 0;
  final int len = encoded.length;
  int lat = 0, lng = 0;
  while (index < len) {
    int b, shift = 0, result = 0;
    do {
      b = encoded.codeUnitAt(index++) - 63;
      result |= (b & 0x1F) << shift;
      shift += 5;
    } while (b >= 0x20);
    lat += ((result & 1) != 0 ? ~(result >> 1) : (result >> 1));
    shift = 0;
    result = 0;
    do {
      b = encoded.codeUnitAt(index++) - 63;
      result |= (b & 0x1F) << shift;
      shift += 5;
    } while (b >= 0x20);
    lng += ((result & 1) != 0 ? ~(result >> 1) : (result >> 1));
    points.add(LatLng(lat / 1e5, lng / 1e5));
  }
  return points;
}

// ══════════════════════════════════════════════════════════════════════════════
//  DIRECTIONS SERVICE
// ══════════════════════════════════════════════════════════════════════════════

class _DirectionsResult {
  final List<LatLng> polylinePoints;
  final LatLngBounds bounds;
  const _DirectionsResult({required this.polylinePoints, required this.bounds});
}

/// [waypoints] are stops between origin and destination, visited in order —
/// a second pickup, for now.
Future<_DirectionsResult?> _fetchDirections({
  required double originLat,
  required double originLng,
  required double destLat,
  required double destLng,
  List<LatLng> waypoints = const [],
}) async {
  final uri = Uri.parse('https://maps.googleapis.com/maps/api/directions/json')
      .replace(queryParameters: {
    'origin': '$originLat,$originLng',
    'destination': '$destLat,$destLng',
    if (waypoints.isNotEmpty)
      'waypoints':
          waypoints.map((w) => '${w.latitude},${w.longitude}').join('|'),
    'key': Env.googleMapsKey,
    'mode': 'driving',
    'language': 'en',
  });
  try {
    final resp = await http.get(uri).timeout(const Duration(seconds: 12));
    if (resp.statusCode != 200) return null;
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    if ((data['status'] as String?) != 'OK') return null;
    final routes = data['routes'] as List;
    if (routes.isEmpty) return null;
    final route = routes.first as Map<String, dynamic>;
    final encoded = (route['overview_polyline']
        as Map<String, dynamic>)['points'] as String;
    final points = _decodePolyline(encoded);
    final ne = route['bounds']['northeast'] as Map<String, dynamic>;
    final sw = route['bounds']['southwest'] as Map<String, dynamic>;
    return _DirectionsResult(
      polylinePoints: points,
      bounds: LatLngBounds(
        southwest: LatLng(
            (sw['lat'] as num).toDouble(), (sw['lng'] as num).toDouble()),
        northeast: LatLng(
            (ne['lat'] as num).toDouble(), (ne['lng'] as num).toDouble()),
      ),
    );
  } catch (e) {
    debugPrint('Directions error: $e');
    return null;
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  CUSTOM PIN MARKER
// ══════════════════════════════════════════════════════════════════════════════

Future<BitmapDescriptor> _buildPinMarker(Color color,
    {double devicePixelRatio = 3.0}) async {
  const double w = 44, h = 58;
  final double s = devicePixelRatio;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, w * s, h * s));
  canvas.scale(s);
  final cx = w / 2, r = 18.0, cy = r + 2;
  canvas.drawCircle(
      Offset(cx + 1.2, cy + 1.2), r, Paint()..color = AppColors.overlayBlack20);
  canvas.drawCircle(Offset(cx, cy), r, Paint()..color = color);
  canvas.drawCircle(Offset(cx, cy), r * 0.42, Paint()..color = AppColors.white);
  final path = Path()
    ..moveTo(cx - 5.5, cy + r - 5)
    ..quadraticBezierTo(cx, h - 3, cx, h - 1)
    ..quadraticBezierTo(cx, h - 3, cx + 5.5, cy + r - 5)
    ..close();
  canvas.drawPath(path, Paint()..color = color);
  final picture = recorder.endRecording();
  final img = await picture.toImage((w * s).toInt(), (h * s).toInt());
  final bd = await img.toByteData(format: ui.ImageByteFormat.png);
  return BitmapDescriptor.bytes(bd!.buffer.asUint8List(), width: w, height: h);
}

// ══════════════════════════════════════════════════════════════════════════════
//  ROUTE MAP VIEW
// ══════════════════════════════════════════════════════════════════════════════

class _RouteMapView extends StatefulWidget {
  final double pickupLat, pickupLng, dropLat, dropLng;
  final String pickupLabel, dropLabel;

  /// The rider's second pickup, collected after the first — null for a plain
  /// pickup-to-drop ride.
  final RideStop? pickup2;
  final VoidCallback onBack;
  final VoidCallback? onPickupTap;
  final VoidCallback? onDropTap;
  final double bottomPadding;

  const _RouteMapView({
    required this.pickupLat,
    required this.pickupLng,
    required this.dropLat,
    required this.dropLng,
    required this.pickupLabel,
    required this.dropLabel,
    this.pickup2,
    required this.onBack,
    this.onPickupTap,
    this.onDropTap,
    required this.bottomPadding,
  });

  @override
  State<_RouteMapView> createState() => _RouteMapViewState();
}

class _RouteMapViewState extends State<_RouteMapView> {
  GoogleMapController? _ctrl;
  Set<Marker> _markers = {};
  Set<Polyline> _polylines = {};
  _DirectionsResult? _route;
  bool _mapReady = false;
  bool _routeLoaded = false;

  @override
  void initState() {
    super.initState();
    _loadRoute();
  }

  Future<void> _loadRoute() async {
    final dpr = ui.PlatformDispatcher.instance.views.first.devicePixelRatio;
    final pickup2 = widget.pickup2;
    final results = await Future.wait([
      _fetchDirections(
        originLat: widget.pickupLat,
        originLng: widget.pickupLng,
        destLat: widget.dropLat,
        destLng: widget.dropLng,
        waypoints: [if (pickup2 != null) LatLng(pickup2.lat, pickup2.lng)],
      ),
      _buildPinMarker(_A.pinPickup, devicePixelRatio: dpr),
      _buildPinMarker(_A.pinDrop, devicePixelRatio: dpr),
    ]);
    if (!mounted) return;

    final directions = results[0] as _DirectionsResult?;
    final pickupIcon = results[1] as BitmapDescriptor;
    final dropIcon = results[2] as BitmapDescriptor;

    final markers = <Marker>{
      Marker(
        markerId: const MarkerId('pickup'),
        position: LatLng(widget.pickupLat, widget.pickupLng),
        icon: pickupIcon,
        anchor: const Offset(0.5, 1.0),
        zIndexInt: 2,
        infoWindow: InfoWindow(
          title: pickup2 == null ? 'Pickup' : 'Pickup 1',
          snippet: widget.pickupLabel,
        ),
      ),
      if (pickup2 != null)
        Marker(
          markerId: const MarkerId('pickup2'),
          position: LatLng(pickup2.lat, pickup2.lng),
          icon: pickupIcon,
          anchor: const Offset(0.5, 1.0),
          zIndexInt: 2,
          infoWindow: InfoWindow(title: 'Pickup 2', snippet: pickup2.address),
        ),
      Marker(
        markerId: const MarkerId('drop'),
        position: LatLng(widget.dropLat, widget.dropLng),
        icon: dropIcon,
        anchor: const Offset(0.5, 1.0),
        zIndexInt: 2,
        infoWindow: InfoWindow(title: 'Drop', snippet: widget.dropLabel),
      ),
    };

    final polylines = <Polyline>{};
    if (directions != null) {
      polylines.add(Polyline(
        polylineId: const PolylineId('shadow'),
        points: directions.polylinePoints,
        color: AppColors.overlayBlack10,
        width: 9,
        startCap: Cap.roundCap,
        endCap: Cap.roundCap,
      ));
      polylines.add(Polyline(
        polylineId: const PolylineId('route'),
        points: directions.polylinePoints,
        color: _A.blue,
        width: 5,
        startCap: Cap.roundCap,
        endCap: Cap.roundCap,
        jointType: JointType.round,
      ));
    }

    setState(() {
      _markers = markers;
      _polylines = polylines;
      _route = directions;
      _routeLoaded = true;
    });
    _fitBounds();
  }

  /// Minimum lat/lng span (degrees) the fit-bounds camera should show, so
  /// pickup/drop pairs that are very close together (a short hop) don't get
  /// zoomed in so tight that the pins sit flush against the UI overlays.
  static const double _minSpanDeg = 0.006; // ≈ 650m at the equator

  LatLngBounds _paddedBounds(LatLngBounds b) {
    final latSpan = b.northeast.latitude - b.southwest.latitude;
    final lngSpan = b.northeast.longitude - b.southwest.longitude;
    var swLat = b.southwest.latitude;
    var neLat = b.northeast.latitude;
    var swLng = b.southwest.longitude;
    var neLng = b.northeast.longitude;
    if (latSpan < _minSpanDeg) {
      final pad = (_minSpanDeg - latSpan) / 2;
      swLat -= pad;
      neLat += pad;
    }
    if (lngSpan < _minSpanDeg) {
      final pad = (_minSpanDeg - lngSpan) / 2;
      swLng -= pad;
      neLng += pad;
    }
    return LatLngBounds(
      southwest: LatLng(swLat, swLng),
      northeast: LatLng(neLat, neLng),
    );
  }

  void _fitBounds() {
    final ctrl = _ctrl;
    if (ctrl == null) return;
    // No route to fit — frame every stop instead.
    final pickup2 = widget.pickup2;
    final lats = [
      widget.pickupLat,
      widget.dropLat,
      if (pickup2 != null) pickup2.lat,
    ];
    final lngs = [
      widget.pickupLng,
      widget.dropLng,
      if (pickup2 != null) pickup2.lng,
    ];
    final rawBounds = _route != null
        ? _route!.bounds
        : LatLngBounds(
            southwest: LatLng(lats.reduce(math.min), lngs.reduce(math.min)),
            northeast: LatLng(lats.reduce(math.max), lngs.reduce(math.max)),
          );
    final bounds = _paddedBounds(rawBounds);
    // The GoogleMap widget already reserves top/bottom space for the overlay
    // card and the draggable sheet via its `padding`, so this only needs a
    // small inner margin — no manual scrollBy compensation required.
    ctrl.animateCamera(CameraUpdate.newLatLngBounds(bounds, 48));
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        GoogleMap(
          initialCameraPosition: CameraPosition(
            target: LatLng(
              (widget.pickupLat + widget.dropLat) / 2,
              (widget.pickupLng + widget.dropLng) / 2,
            ),
            zoom: 11,
          ),
          markers: _markers,
          polylines: _polylines,
          mapType: MapType.normal,
          // Replaces the deprecated controller.setMapStyle(); GoogleMap.style
          // also reapplies correctly when the theme changes and this rebuilds.
          style: context.isDarkMode ? _kMapStyleDark : _kMapStyleLight,
          zoomControlsEnabled: false,
          myLocationEnabled: false,
          myLocationButtonEnabled: false,
          compassEnabled: false,
          mapToolbarEnabled: false,
          rotateGesturesEnabled: false,
          tiltGesturesEnabled: false,
          // Reserves room for the top overlay card and the draggable sheet
          // so newLatLngBounds fits the route in the space actually visible
          // to the user, regardless of route length.
          padding: EdgeInsets.fromLTRB(
            0,
            // The card grows by one row for a second pickup.
            MediaQuery.of(context).padding.top +
                (widget.pickup2 == null ? 130 : 158),
            0,
            widget.bottomPadding + 16,
          ),
          onMapCreated: (c) {
            _ctrl = c;
            setState(() => _mapReady = true);
            Future.delayed(const Duration(milliseconds: 500), _fitBounds);
          },
        ),

        // Loading overlay
        if (!_mapReady || !_routeLoaded)
          ClipRect(
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8),
              child: Container(
                color: context.screenBackground.withValues(alpha: 0.55),
                child: Center(
                  child: SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: _A.blue,
                    ),
                  ),
                ),
              ),
            ),
          ),

        // Top overlay
        Positioned(
          top: MediaQuery.of(context).padding.top + 10,
          left: 12,
          right: 12,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _CircleBtn(icon: Icons.arrow_back_rounded, onTap: widget.onBack),
              const SizedBox(width: 10),
              Expanded(
                child: _LocationOverlayCard(
                  pickup: widget.pickupLabel,
                  pickup2: widget.pickup2?.address,
                  drop: widget.dropLabel,
                  onPickupTap: widget.onPickupTap,
                  onDropTap: widget.onDropTap,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }
}

// ── Circle icon button ────────────────────────────────────────────────────────

class _CircleBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _CircleBtn({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            color: context.screenSurface,
            shape: BoxShape.circle,
            boxShadow: _A.shadowMd,
          ),
          child: Icon(icon, size: 18, color: context.textPrimary),
        ),
      );
}

// ── Location overlay card ─────────────────────────────────────────────────────

class _LocationOverlayCard extends StatelessWidget {
  final String pickup, drop;

  /// Second pickup's address, shown between the two — null when there is none.
  final String? pickup2;
  final VoidCallback? onPickupTap, onDropTap;

  const _LocationOverlayCard({
    required this.pickup,
    required this.drop,
    this.pickup2,
    this.onPickupTap,
    this.onDropTap,
  });

  @override
  Widget build(BuildContext context) {
    final pickup2 = this.pickup2;
    final pickupDot = Container(
      width: 9,
      height: 9,
      decoration:
          const BoxDecoration(color: _A.pinPickup, shape: BoxShape.circle),
    );
    final track = Container(
      width: 1.5,
      height: 18,
      color: context.screenBorder,
    );
    final divider = Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Divider(height: 1, color: context.screenBorder),
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: BorderRadius.circular(_A.r12),
        boxShadow: _A.shadowMd,
      ),
      child: Row(
        children: [
          // Dot track
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const SizedBox(height: 2),
              pickupDot,
              track,
              if (pickup2 != null) ...[pickupDot, track],
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                    color: _A.pinDrop, borderRadius: BorderRadius.circular(2)),
              ),
            ],
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  onTap: onPickupTap,
                  child: Text(
                    pickup.isEmpty ? 'Pickup location' : pickup,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: context.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      height: 1.3,
                    ),
                  ),
                ),
                divider,
                if (pickup2 != null) ...[
                  GestureDetector(
                    onTap: onPickupTap,
                    child: Text(
                      pickup2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        height: 1.3,
                      ),
                    ),
                  ),
                  divider,
                ],
                GestureDetector(
                  onTap: onDropTap,
                  child: Text(
                    drop.isEmpty ? 'Drop location' : drop,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: context.textSecondary,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      height: 1.3,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  MAP STYLES
// ══════════════════════════════════════════════════════════════════════════════

const String _kMapStyleLight = '''
[
  {"featureType":"all","elementType":"labels.icon","stylers":[{"visibility":"off"}]},
  {"featureType":"poi","stylers":[{"visibility":"off"}]},
  {"featureType":"transit","stylers":[{"visibility":"off"}]},
  {"featureType":"road","elementType":"geometry.fill","stylers":[{"color":"#ffffff"}]},
  {"featureType":"road.arterial","elementType":"geometry.fill","stylers":[{"color":"#f8fafc"}]},
  {"featureType":"road.highway","elementType":"geometry.fill","stylers":[{"color":"#f1f5f9"}]},
  {"featureType":"road.highway","elementType":"geometry.stroke","stylers":[{"color":"#e2e8f0"}]},
  {"featureType":"landscape","elementType":"geometry","stylers":[{"color":"#f8fafc"}]},
  {"featureType":"landscape.man_made","elementType":"geometry","stylers":[{"color":"#f1f5f9"}]},
  {"featureType":"water","elementType":"geometry","stylers":[{"color":"#bfdbfe"}]},
  {"featureType":"water","elementType":"labels.text.fill","stylers":[{"color":"#93c5fd"}]},
  {"featureType":"administrative.locality","elementType":"labels.text.fill","stylers":[{"color":"#374151"}]},
  {"featureType":"administrative.locality","elementType":"labels.text.stroke","stylers":[{"color":"#ffffff"}]},
  {"featureType":"road","elementType":"labels.text.fill","stylers":[{"color":"#6b7280"}]},
  {"featureType":"road","elementType":"labels.text.stroke","stylers":[{"color":"#ffffff"}]}
]
''';

const String _kMapStyleDark = '''
[
  {"featureType":"all","elementType":"labels.icon","stylers":[{"visibility":"off"}]},
  {"featureType":"poi","stylers":[{"visibility":"off"}]},
  {"featureType":"transit","stylers":[{"visibility":"off"}]},
  {"featureType":"all","elementType":"geometry","stylers":[{"color":"#1e293b"}]},
  {"featureType":"road","elementType":"geometry.fill","stylers":[{"color":"#0f172a"}]},
  {"featureType":"road.arterial","elementType":"geometry.fill","stylers":[{"color":"#1e293b"}]},
  {"featureType":"road.highway","elementType":"geometry.fill","stylers":[{"color":"#334155"}]},
  {"featureType":"road.highway","elementType":"geometry.stroke","stylers":[{"color":"#475569"}]},
  {"featureType":"landscape","elementType":"geometry","stylers":[{"color":"#0f172a"}]},
  {"featureType":"water","elementType":"geometry","stylers":[{"color":"#0c2d4e"}]},
  {"featureType":"water","elementType":"labels.text.fill","stylers":[{"color":"#1e4976"}]},
  {"featureType":"administrative.locality","elementType":"labels.text.fill","stylers":[{"color":"#94a3b8"}]},
  {"featureType":"administrative.locality","elementType":"labels.text.stroke","stylers":[{"color":"#0f172a"}]},
  {"featureType":"road","elementType":"labels.text.fill","stylers":[{"color":"#64748b"}]},
  {"featureType":"road","elementType":"labels.text.stroke","stylers":[{"color":"#0f172a"}]}
]
''';

// ══════════════════════════════════════════════════════════════════════════════
//  VEHICLE HELPERS
// ══════════════════════════════════════════════════════════════════════════════

IconData _vehicleIcon(String name) {
  final n = name.toLowerCase();
  if (n.contains('bike') || n.contains('moto')) {
    return Icons.two_wheeler_rounded;
  }
  if (n.contains('scoot')) return Icons.electric_scooter_rounded;
  if (n.contains('auto')) return Icons.electric_rickshaw_rounded;
  if (n.contains('suv') || n.contains('innova') || n.contains('thar')) {
    return Icons.airport_shuttle_rounded;
  }
  if (n.contains('van') || n.contains('tavera')) {
    return Icons.directions_bus_rounded;
  }
  if (n.contains('premier') || n.contains('cab') || n.contains('ola')) {
    return Icons.local_taxi_rounded;
  }
  return Icons.directions_car_rounded;
}

String _vehicleDesc(String name) {
  final n = name.toLowerCase();
  if (n.contains('bike') || n.contains('moto')) return 'Fast bike rides';
  if (n.contains('scoot')) return 'Eco-friendly scooty rides';
  if (n.contains('auto priority')) return 'Priority auto rides';
  if (n.contains('auto')) return 'Affordable auto rides';
  if (n.contains('suv')) return 'Spacious SUV rides';
  if (n.contains('sedan')) return 'Comfortable sedan rides';
  if (n.contains('premier')) return 'Premium cab experience';
  return 'Comfortable rides';
}

// ══════════════════════════════════════════════════════════════════════════════
//  RIDE MODEL
// ══════════════════════════════════════════════════════════════════════════════

/// How far the rider's wallet goes on one fare.
///
/// The backend prices this per vehicle inside `walletInfo`, because the split
/// depends on the fare: the same balance covers a bike outright and only part
/// of an SUV. [deducted] and [remaining] are always derived from one another
/// here, so the UI can never show a split that doesn't add up to the fare.
class _WalletInfo {
  /// Account balance — the same number on every option of one estimate.
  final double balance;

  /// Whether the backend will accept WALLET for this fare at all.
  final bool canUseWallet;

  /// What the wallet covers of this fare.
  final double deducted;

  /// What is left for the secondary method (0 when the wallet covers it all).
  final double remaining;

  const _WalletInfo({
    required this.balance,
    required this.canUseWallet,
    required this.deducted,
    required this.remaining,
  });

  /// [fare] is this option's total, used to derive the split when the backend
  /// leaves it out (an older build, or a `walletInfo` that only reports the
  /// balance). [fallbackBalance] is the estimate's `customerWalletBalance`.
  factory _WalletInfo.fromJson(
    Map<String, dynamic>? json, {
    required num fare,
    double fallbackBalance = 0,
  }) {
    final total = math.max(0.0, fare.toDouble());
    final balance =
        (json?['walletBalance'] as num?)?.toDouble() ?? fallbackBalance;
    // No `walletInfo` at all → wallet is offered whenever there is money in it.
    final canUse = json == null ? balance > 0 : json['canUseWallet'] == true;

    if (!canUse || balance <= 0 || total <= 0) {
      return _WalletInfo(
        balance: balance,
        canUseWallet: false,
        deducted: 0,
        remaining: total,
      );
    }

    // Trust the backend's figure, but never let it exceed the balance or the
    // fare, and fall back to the obvious min() when it is absent or zero.
    final quoted = (json?['walletDeducted'] as num?)?.toDouble() ?? 0;
    final usable = math.min(balance, total);
    final deducted = quoted > 0 ? math.min(quoted, usable) : usable;

    return _WalletInfo(
      balance: balance,
      canUseWallet: true,
      deducted: deducted,
      remaining: math.max(0, total - deducted),
    );
  }

  /// Wallet clears the whole fare — no second method needed.
  bool get coversFullFare => canUseWallet && deducted > 0 && remaining <= 0;

  /// Wallet covers part of the fare; the rest needs cash or an online payment.
  bool get isPartial => canUseWallet && deducted > 0 && remaining > 0;
}

class _RideOption {
  final String vehicleId, vehicleName;

  /// What the rider sees — the backend's `displayName` ("SUV - AC"), or
  /// [vehicleName] in title case when a response leaves it out.
  /// [vehicleName] stays the key for icons, art and matching.
  final String displayName;
  final int capacity, estimatedFare;
  final String currency;
  final bool isSurge;
  final double surgeMultiplier;

  /// Fare before the insurance fee — `estimatedFare` minus [insuranceFee].
  final num rideFare;
  final num insuranceFee, subscriptionDiscount;
  final String insuranceLabel;
  final num insuranceCoverage;
  final bool insuranceIncluded;

  /// Raw `priceBreakup`, rendered line by line in the fare-details sheet.
  final Map<String, dynamic> breakup;

  final _WalletInfo wallet;

  const _RideOption({
    required this.vehicleId,
    required this.vehicleName,
    required this.displayName,
    required this.capacity,
    required this.estimatedFare,
    required this.currency,
    required this.isSurge,
    required this.surgeMultiplier,
    required this.rideFare,
    required this.insuranceFee,
    required this.subscriptionDiscount,
    required this.insuranceLabel,
    required this.insuranceCoverage,
    required this.insuranceIncluded,
    required this.breakup,
    required this.wallet,
  });

  factory _RideOption.fromJson(
    Map<String, dynamic> json, {
    double walletBalance = 0,
  }) {
    final breakup = json['priceBreakup'] as Map<String, dynamic>? ?? {};
    final surge = (breakup['surgeMultiplier'] as num?)?.toDouble() ?? 1.0;
    final fare = (json['estimatedFare'] as num?)?.toInt() ?? 0;
    final insurance = json['insurance'] as Map<String, dynamic>? ?? const {};
    final insuranceFee = (json['insuranceFee'] as num?) ??
        (insurance['amount'] as num?) ??
        (breakup['insuranceFee'] as num?) ??
        0;
    final vehicleName = json['vehicleName']?.toString() ?? 'Ride';
    final displayName = json['displayName']?.toString().trim() ?? '';

    return _RideOption(
      vehicleId: json['vehicleId']?.toString() ?? '',
      vehicleName: vehicleName,
      displayName:
          displayName.isNotEmpty ? displayName : _titleCase(vehicleName),
      capacity: (json['capacity'] as num?)?.toInt() ?? 4,
      estimatedFare: fare,
      currency: json['currency']?.toString() ?? 'INR',
      isSurge: surge > 1.0,
      surgeMultiplier: surge,
      rideFare: (json['rideFare'] as num?) ??
          (breakup['rideFare'] as num?) ??
          (fare - insuranceFee),
      insuranceFee: insuranceFee,
      subscriptionDiscount: (json['subscriptionDiscount'] as num?) ??
          (breakup['subscriptionDiscount'] as num?) ??
          0,
      insuranceLabel: insurance['label']?.toString() ?? 'Trip insurance',
      insuranceCoverage: (insurance['coverageAmount'] as num?) ?? 0,
      insuranceIncluded: insurance['included'] == true || insuranceFee > 0,
      breakup: breakup,
      wallet: _WalletInfo.fromJson(
        json['walletInfo'] as Map<String, dynamic>?,
        fare: fare,
        fallbackBalance: walletBalance,
      ),
    );
  }

  static String _titleCase(String name) {
    if (name.isEmpty) return 'Ride';
    return name[0].toUpperCase() + name.substring(1).toLowerCase();
  }

  int get baseFare =>
      isSurge ? (estimatedFare / surgeMultiplier).round() : estimatedFare;
}

// ══════════════════════════════════════════════════════════════════════════════
//  VIEW FARE ESTIMATE SCREEN
// ══════════════════════════════════════════════════════════════════════════════

class ViewFareEstimateScreen extends StatefulWidget {
  const ViewFareEstimateScreen({super.key});

  @override
  State<ViewFareEstimateScreen> createState() => _ViewFareEstimateScreenState();
}

class _ViewFareEstimateScreenState extends State<ViewFareEstimateScreen>
    with SingleTickerProviderStateMixin {
  String _pickup = '', _drop = '';
  double _pickupLat = 0, _pickupLng = 0;
  double _dropLat = 0, _dropLng = 0;

  /// Second pickup from the search screen — null for a single-pickup ride.
  RideStop? _pickup2;

  /// Every pickup in the order the driver collects them.
  List<RideStop> get _pickups => [
        RideStop(lat: _pickupLat, lng: _pickupLng, address: _pickup),
        if (_pickup2 != null) _pickup2!,
      ];

  bool _initialized = false;
  bool _loading = true;
  String? _errorMessage;
  List<_RideOption> _rides = [];
  int _selectedIndex = 0;
  double _distance = 0, _duration = 0;
  bool _confirming = false;

  /// Fires when the backend stops honouring the fares on screen
  /// (`validForSeconds` after they arrived), so a rider who lingers here
  /// never books on an expired price.
  Timer? _fareExpiry;

  late AnimationController _shimmerCtrl;
  late Animation<double> _shimmerAnim;
  final DraggableScrollableController _sheetCtrl =
      DraggableScrollableController();

  _PaymentSelection _payment = const _PaymentSelection();

  /// Account balance from the estimate — kept for the picker's "Balance ₹x"
  /// line, which has to read the same before any option is selected.
  double _walletBalance = 0;

  // Vehicle the rider tapped on home, if any. Name first, then the broader
  // type; neither matching leaves the default selection alone.
  String? _preferredVehicleName;
  String? _preferredVehicleType;

  @override
  void initState() {
    super.initState();
    _shimmerCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
    _shimmerAnim =
        CurvedAnimation(parent: _shimmerCtrl, curve: Curves.easeInOut);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final args =
        ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
    if (args != null) {
      _pickup = args['pickup']?.toString() ?? '';
      _drop = args['drop']?.toString() ?? '';
      _pickupLat = (args['pickupLat'] as num?)?.toDouble() ?? 0;
      _pickupLng = (args['pickupLng'] as num?)?.toDouble() ?? 0;
      _dropLat = (args['dropLat'] as num?)?.toDouble() ?? 0;
      _dropLng = (args['dropLng'] as num?)?.toDouble() ?? 0;
      final pickup2Lat = (args['pickup2Lat'] as num?)?.toDouble();
      final pickup2Lng = (args['pickup2Lng'] as num?)?.toDouble();
      if (pickup2Lat != null && pickup2Lng != null) {
        _pickup2 = RideStop(
          lat: pickup2Lat,
          lng: pickup2Lng,
          address: args['pickup2']?.toString() ?? '',
        );
      }
      _preferredVehicleName = args['preferredVehicleName']?.toString();
      _preferredVehicleType = args['preferredVehicleType']?.toString();
    }
    _fetchFares();
  }

  /// Index of the ride the rider asked for on home: the exact vehicle name
  /// first, then any vehicle of the same type (BIKE → TWO_WHEELER), and 0 —
  /// the existing default — when the route offers neither.
  int _preferredIndex(List<_RideOption> rides) {
    if (rides.isEmpty) return 0;

    final name = _preferredVehicleName?.trim().toUpperCase() ?? '';
    if (name.isNotEmpty) {
      final i = rides.indexWhere((r) => r.vehicleName.toUpperCase() == name);
      if (i >= 0) return i;
    }

    final type = _preferredVehicleType?.trim().toUpperCase() ?? '';
    if (type.isNotEmpty) {
      final i = rides.indexWhere(
        (r) =>
            VehicleCatalog.typeFor(
              vehicleId: r.vehicleId,
              vehicleName: r.vehicleName,
            ).toUpperCase() ==
            type,
      );
      if (i >= 0) return i;
    }

    return 0;
  }

  /// [keepSelection] re-picks the same vehicle after the reload instead of
  /// falling back to the rider's home-screen preference — used when the rider
  /// tops the wallet up mid-booking and comes back to a re-priced list.
  Future<void> _fetchFares({bool keepSelection = false}) async {
    if (!mounted) return;
    _fareExpiry?.cancel(); // these fares are being replaced anyway
    final previousVehicleId = keepSelection && _rides.isNotEmpty
        ? _rides[_selectedIndex].vehicleId
        : null;
    setState(() {
      _loading = true;
      _errorMessage = null;
      _rides = [];
    });

    final token = await StorageService.getToken();
    if (token == null || token.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = 'Session expired. Please log in again.';
      });
      return;
    }

    try {
      final res = await ApiService.estimateCityFare(
        token: token,
        pickups: _pickups,
        drop: RideStop(lat: _dropLat, lng: _dropLng, address: _drop),
      );
      if (!mounted) return;
      if (res['success'] == true) {
        final data = res['data'];
        final walletBalance =
            (res['customerWalletBalance'] as num?)?.toDouble() ?? 0;
        final rides = (data is List ? data : <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .map((j) => _RideOption.fromJson(j, walletBalance: walletBalance))
            .toList()
          ..sort((a, b) {
            final capCompare = a.capacity.compareTo(b.capacity);
            if (capCompare != 0) return capCompare;
            return a.estimatedFare.compareTo(b.estimatedFare);
          });

        var index = _preferredIndex(rides);
        if (previousVehicleId != null) {
          final i = rides.indexWhere((r) => r.vehicleId == previousVehicleId);
          if (i >= 0) index = i;
        }

        setState(() {
          _rides = rides;
          _walletBalance = walletBalance;
          _distance = (res['distance'] as num?)?.toDouble() ?? 0;
          _duration = (res['duration'] as num?)?.toDouble() ?? 0;
          _selectedIndex = index;
          _loading = false;
        });
        // A re-priced list can invalidate a wallet choice made against the
        // previous fares (balance spent elsewhere, wallet disallowed here).
        _normalizePayment();
        _scheduleFareExpiry(res['validForSeconds']);
      } else {
        final raw = res['message']?.toString() ?? 'Service unavailable';
        setState(() {
          _loading = false;
          _errorMessage =
              raw.isNotEmpty ? raw[0].toUpperCase() + raw.substring(1) : raw;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = 'Network error. Please check your connection.';
      });
    }
  }

  // ── Fare expiry ────────────────────────────────────────────────────────────

  /// Counted from when the fares arrived rather than from the response's
  /// `expiresAt`, so a phone clock that is off can't shorten or stretch it.
  void _scheduleFareExpiry(Object? validForSeconds) {
    final seconds = validForSeconds is num ? validForSeconds.toInt() : 0;
    if (seconds <= 0) return;
    _fareExpiry = Timer(Duration(seconds: seconds), _onFaresExpired);
  }

  /// Re-prices the list once the quote runs out, keeping the rider's vehicle
  /// selected.
  Future<void> _onFaresExpired() async {
    if (!mounted) return;
    // A booking already sent went out on the live quote — let it settle. It
    // either leaves this screen or fails, and then this runs again.
    if (_confirming) {
      _fareExpiry = Timer(const Duration(seconds: 5), _onFaresExpired);
      return;
    }
    await _fetchFares(keepSelection: true);
    if (mounted && _errorMessage == null && _rides.isNotEmpty) {
      _showSnack('Fares updated to the latest prices');
    }
  }

  // ── Wallet helpers ─────────────────────────────────────────────────────────

  _RideOption? get _selectedRide =>
      _rides.isEmpty ? null : _rides[_selectedIndex];

  /// Wallet split for the ride currently selected. Falls back to a
  /// balance-only view while the list is still loading, so the payment sheet
  /// can be opened at any time without a null check at every call site.
  _WalletInfo get _wallet =>
      _selectedRide?.wallet ??
      _WalletInfo(
        balance: _walletBalance,
        canUseWallet: _walletBalance > 0,
        deducted: 0,
        remaining: 0,
      );

  /// True when the current selection actually settles part of the fare from
  /// the wallet — i.e. the toggle is on *and* the backend allows it here.
  bool get _walletApplies => _payment.useWallet && _wallet.canUseWallet;

  /// Switches the wallet back off when the newly selected ride can't honour
  /// it, so the footer never promises a deduction the booking call won't make.
  void _normalizePayment() {
    if (!mounted) return;
    if (_payment.useWallet && !_wallet.canUseWallet) {
      setState(() => _payment = _payment.copyWith(useWallet: false));
      _showSnack(
        'Wallet isn\'t available for this ride. Paying by '
        '${_Pay.label(_payment.method).toLowerCase()} instead.',
      );
    }
  }

  Future<void> _onConfirmRide() async {
    if (_confirming || _rides.isEmpty) return;
    HapticFeedback.mediumImpact();
    setState(() => _confirming = true);

    final r = _rides[_selectedIndex];
    final wallet = r.wallet;
    final useWallet = _payment.useWallet && wallet.canUseWallet;
    // Only a shortfall needs a second method; a wallet that clears the fare
    // is sent on its own, and the backend answers with paymentStatus PAID.
    final needsSecondary = useWallet && wallet.remaining > 0;

    final token = await StorageService.getToken();
    if (token == null || token.isEmpty) {
      if (!mounted) return;
      setState(() => _confirming = false);
      _showSnack('Session expired. Please log in again.', isError: true);
      return;
    }

    if (!mounted) return;

    // Never a second trip on top of one already under way.
    if (!await ActiveRideGuard.confirmCanBook(context, token: token)) {
      if (mounted) setState(() => _confirming = false);
      return;
    }
    if (!mounted) return;

    try {
      final res = await ApiService.createRide(
        token: token,
        vehicleId: r.vehicleId,
        pickupLat: _pickupLat,
        pickupLng: _pickupLng,
        dropLat: _dropLat,
        dropLng: _dropLng,
        paymentMethod: useWallet ? _Pay.wallet : _payment.method,
        secondaryPaymentMethod: needsSecondary ? _payment.method : null,
        // The same pickups the fare above was estimated on.
        pickupPoints: [for (final p in _pickups) p.toPickupPoint()],
      );
      if (!mounted) return;
      if (res['success'] == true) {
        final d = res['data'] as Map<String, dynamic>?;
        // Prefer what the backend actually charged over the local estimate —
        // the wallet may have moved between the estimate and the booking.
        final walletDeducted =
            (d?['walletAmountDeducted'] as num?)?.toDouble() ??
                (useWallet ? wallet.deducted : 0);
        final remainingToPay =
            (d?['remainingAmountToPay'] as num?)?.toDouble() ??
                (useWallet ? wallet.remaining : r.estimatedFare.toDouble());
        final method = d?['paymentMethod']?.toString() ??
            (useWallet ? _Pay.wallet : _payment.method);
        final secondary =
            d?['secondaryPaymentMethod']?.toString() ?? _payment.method;

        if (walletDeducted > 0) {
          _showSnack(
            remainingToPay > 0
                ? '${_money(walletDeducted)} paid from wallet · '
                    '${_money(remainingToPay)} due in '
                    '${_Pay.shortLabel(secondary)}'
                : '${_money(walletDeducted)} paid from your wallet',
          );
        }

        // The ride is created — this screen must not be reachable behind the
        // matching radar any more. Its Confirm button is still live and its
        // fares are now stale, and once the 5-minute search auto-cancels,
        // driver matching's PopScope lets a back gesture through as a plain pop
        // (canPop flips to true on `_autoCancelled`), which landed the rider
        // right back on that button and let them book a second ride against a
        // stale quote.
        //
        // Same mechanism the matching → tracking hop already uses: keep
        // everything up to and including '/home' and drop the booking flow.
        // Not `route.isFirst` — after a fresh login the first route is
        // '/login', not '/home'.
        Navigator.pushNamedAndRemoveUntil(
            context, '/driver-matching', ModalRoute.withName('/home'),
            arguments: {
          'rideId': d?['rideId']?.toString() ?? d?['_id']?.toString() ?? '',
          'otp': d?['otp']?.toString() ?? '',
          'amount': d?['fare'] ?? d?['estimatedFare'] ?? r.estimatedFare,
          'vehicleName': r.displayName,
          'vehicleId': r.vehicleId,
          // Tip functionality removed — the matching screen no longer offers
          // tip amounts, so it no longer needs the seat count.
          // // Drives which tip amounts the matching screen offers — bigger cabs
          // // get a bigger set.
          // 'capacity': r.capacity,
          'pickup': _pickup,
          'drop': _drop,
          'pickupLat': _pickupLat,
          'pickupLng': _pickupLng,
          'dropLat': _dropLat,
          'dropLng': _dropLng,
          // Every pickup, in the shape the ride was booked with.
          'pickupPoints': [for (final p in _pickups) p.toPickupPoint()],
          'paymentMethod': method,
          'secondaryPaymentMethod':
              needsSecondary || d?['secondaryPaymentMethod'] != null
                  ? secondary
                  : null,
          'paymentStatus': d?['paymentStatus']?.toString() ?? '',
          'walletAmountDeducted': walletDeducted,
          'remainingAmountToPay': remainingToPay,
        });
      } else {
        final msg = res['message']?.toString() ?? 'Could not create ride.';
        _showSnack(msg, isError: true);
        // A wallet that was spent elsewhere between the estimate and this tap
        // needs fresh numbers, not a retry against the stale split.
        final lower = msg.toLowerCase();
        if (lower.contains('wallet') || lower.contains('balance')) {
          await _fetchFares(keepSelection: true);
        }
      }
    } catch (_) {
      if (mounted) {
        _showSnack('Unexpected error. Please try again.', isError: true);
      }
    } finally {
      if (mounted) setState(() => _confirming = false);
    }
  }

  // ── Top up mid-booking — disabled ────────────────────────────────────────
  // Opens the wallet so the rider can top up, then re-prices the list — the
  // new balance changes every option's wallet split.
  // Future<void> _openWallet() async {
  //   await Navigator.push(
  //     context,
  //     MaterialPageRoute(
  //       builder: (_) => const WalletScreen(showBackButton: true),
  //     ),
  //   );
  //   if (!mounted) return;
  //   await _fetchFares(keepSelection: true);
  //   if (!mounted) return;
  //   // Money just added is almost certainly meant for this ride — this is the
  //   // one place switching the wallet on for the rider is defensible, since
  //   // they just walked over to the wallet to top it up.
  //   if (_wallet.canUseWallet && !_payment.useWallet) {
  //     setState(() => _payment = _payment.copyWith(useWallet: true));
  //   }
  // }

  String _fmtDuration(double minutes) {
    if (minutes <= 0) return '—';
    if (minutes < 60) return '${minutes.round()} min';
    final h = (minutes / 60).floor();
    final rem = (minutes % 60).round();
    return rem > 0 ? '${h}h ${rem}m' : '${h}h';
  }

  String _fmtDistance(double km) {
    if (km <= 0) return '—';
    return km < 1 ? '${(km * 1000).round()}m' : '${km.toStringAsFixed(1)} km';
  }

  // NEW
  /// Formats a clock time [minutesFromNow] minutes from now (12-hour, am/pm).
  String _timeAfter(int minutesFromNow) {
    final t = DateTime.now().add(Duration(minutes: minutesFromNow));
    final h = t.hour > 12 ? t.hour - 12 : (t.hour == 0 ? 12 : t.hour);
    final min = t.minute.toString().padLeft(2, '0');
    final ampm = t.hour >= 12 ? 'pm' : 'am';
    return '$h:$min $ampm';
  }

  void _switchToIntercity() {
    HapticFeedback.mediumImpact();
    // Keeps everything up to and including '/home' — see the note on the same
    // change in intercity_rides_screen. `route.isFirst` is '/login' on a
    // fresh-login stack, not '/home'.
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(
        builder: (_) => IntercityScreen(
          currentLat: _pickupLat,
          currentLng: _pickupLng,
          currentAddress: _pickup,
          initialDropLat: _dropLat,
          initialDropLng: _dropLng,
          initialDropAddress: _drop,
        ),
      ),
      ModalRoute.withName('/home'),
    );
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg,
            style: const TextStyle(
                color: AppColors.white, fontWeight: FontWeight.w600)),
        backgroundColor: isError ? _A.red : context.textPrimary,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(_A.r12)),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  void _selectRide(int i) {
    if (i == _selectedIndex) return;
    HapticFeedback.selectionClick();
    setState(() => _selectedIndex = i);
    // A different fare means a different wallet split — and, on an option the
    // backend won't take wallet for, no split at all.
    _normalizePayment();
  }

  // ── Fare details — disabled (see FARE BREAKUP at the foot of this file) ──
//   void _showFareBreakup() {
//     final ride = _selectedRide;
//     if (ride == null) return;
//     HapticFeedback.lightImpact();
//     showModalBottomSheet<void>(
//       context: context,
//       backgroundColor: context.screenSurface,
//       isScrollControlled: true,
//       shape: const RoundedRectangleBorder(
//         borderRadius: BorderRadius.vertical(top: Radius.circular(_A.r20)),
//       ),
//       builder: (_) => _FareBreakupSheet(
//         ride: ride,
//         walletApplied: _walletApplies ? ride.wallet.deducted : 0,
//         secondaryLabel: _Pay.label(_payment.method),
//       ),
//     );
//   }

  @override
  Widget build(BuildContext context) {
    SystemChrome.setSystemUIOverlayStyle(
      context.isDarkMode
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
    );

    return Scaffold(
      backgroundColor: AppColors.transparent,
      body: Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: Builder(builder: (ctx) {
                final screenH = MediaQuery.of(ctx).size.height;
                // initial sheet size is 0.50 → map gets top 50% minus overlay card
                final sheetH = screenH * 0.50;
                return _RouteMapView(
                  pickupLat: _pickupLat,
                  pickupLng: _pickupLng,
                  dropLat: _dropLat,
                  dropLng: _dropLng,
                  pickupLabel: _pickup,
                  dropLabel: _drop,
                  pickup2: _pickup2,
                  bottomPadding: sheetH, // NEW
                  onBack: () => Navigator.pop(context),
                  onPickupTap: () => Navigator.pop(context),
                  onDropTap: () => Navigator.pop(context),
                );
              }),
            ),
          ),
          NotificationListener<DraggableScrollableNotification>(
            child: DraggableScrollableSheet(
              controller: _sheetCtrl,
              initialChildSize: 0.50,
              minChildSize: 0.38,
              maxChildSize: 0.85,
              snap: true,
              snapSizes: const [0.50, 0.65, 0.85],
              builder: (ctx, scrollCtrl) => _BottomSheet(
                scrollController: scrollCtrl,
                loading: _loading,
                errorMessage: _errorMessage,
                rides: _rides,
                selectedIndex: _selectedIndex,
                distance: _distance,
                duration: _duration,
                confirming: _confirming,
                payment: _payment,
                walletApplies: _walletApplies,
                walletBalance: _walletBalance,
                shimmerAnim: _shimmerAnim,
                onSelectRide: _selectRide,
                onConfirm: _onConfirmRide,
                onRetry: _fetchFares,
                onBack: () => Navigator.pop(context),
                onSwitchToIntercity: _switchToIntercity,
                onPaymentTap: _showPaymentPicker,
                // onFareDetailsTap: _showFareBreakup,
                fmtDuration: _fmtDuration,
                fmtDistance: _fmtDistance,
                arrivalTime: _timeAfter,
              ),
            ),
            onNotification: (_) => false,
          ),
        ],
      ),
    );
  }

  Future<void> _showPaymentPicker() async {
    HapticFeedback.lightImpact();
    final ride = _selectedRide;
    final result = await showModalBottomSheet<_PaymentSheetResult>(
      context: context,
      backgroundColor: context.screenSurface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(_A.r20)),
      ),
      builder: (_) => _PaymentPickerSheet(
        current: _payment,
        wallet: _wallet,
        fare: ride?.estimatedFare ?? 0,
      ),
    );
    if (!mounted || result == null) return;

    switch (result) {
      case _PaymentChosen(:final selection):
        HapticFeedback.selectionClick();
        setState(() => _payment = selection);
      // case _AddMoneyRequested():
      //   await _openWallet();
    }
  }

  @override
  void dispose() {
    _fareExpiry?.cancel();
    _shimmerCtrl.dispose();
    _sheetCtrl.dispose();
    super.dispose();
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  BOTTOM SHEET WIDGET
// ══════════════════════════════════════════════════════════════════════════════

class _BottomSheet extends StatelessWidget {
  final ScrollController scrollController;
  final bool loading;
  final String? errorMessage;
  final List<_RideOption> rides;
  final int selectedIndex;
  final double distance, duration;
  final bool confirming;

  /// What the rider pays with, and — when [walletApplies] — how much of the
  /// selected fare the wallet takes off it.
  final _PaymentSelection payment;
  final bool walletApplies;
  final double walletBalance;

  final Animation<double> shimmerAnim;
  final void Function(int) onSelectRide;
  final VoidCallback onConfirm,
      onRetry,
      onBack,
      onSwitchToIntercity,
      onPaymentTap;
  // Fare details disabled — see FARE BREAKUP at the foot of this file.
  // final VoidCallback onFareDetailsTap;
  final String Function(double) fmtDuration, fmtDistance;
  final String Function(int) arrivalTime;

  const _BottomSheet({
    required this.scrollController,
    required this.loading,
    required this.errorMessage,
    required this.rides,
    required this.selectedIndex,
    required this.distance,
    required this.duration,
    required this.confirming,
    required this.payment,
    required this.walletApplies,
    required this.walletBalance,
    required this.shimmerAnim,
    required this.onSelectRide,
    required this.onConfirm,
    required this.onRetry,
    required this.onBack,
    required this.onSwitchToIntercity,
    required this.onPaymentTap,
    // required this.onFareDetailsTap,
    required this.fmtDuration,
    required this.fmtDistance,
    required this.arrivalTime,
  });

  // NEW
  @override
  Widget build(BuildContext context) {
    final showFooter = !loading && errorMessage == null && rides.isNotEmpty;
    return Container(
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(_A.r20)),
        boxShadow: const [
          BoxShadow(
            color: AppColors.overlayBlack13,
            blurRadius: 28,
            offset: Offset(0, -6),
          ),
        ],
      ),
      child: Column(
        children: [
          Expanded(
            child: CustomScrollView(
              controller: scrollController,
              physics: const ClampingScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(child: _buildHeader(context)),
                if (showFooter)
                  SliverToBoxAdapter(child: _buildRouteInfo(context)),
                if (loading)
                  SliverToBoxAdapter(child: _buildShimmer(context))
                else if (errorMessage != null)
                  SliverToBoxAdapter(child: _buildError(context))
                else
                  SliverList(
                    delegate: SliverChildBuilderDelegate(
                      // NEW
                      (_, i) => _RideTile(
                        ride: rides[i],
                        isSelected: selectedIndex == i,
                        etaMinutes: 1 + i * 2,
                        dropTime: arrivalTime(1 + i * 2 + duration.round()),
                        onTap: () => onSelectRide(i),
                        isFirst: i == 0,
                        // onFareDetailsTap: onFareDetailsTap,
                      ),
                      childCount: rides.length,
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 8)),
              ],
            ),
          ),
          // Fixed footer — stays pinned to the bottom of the sheet,
          // independent of the scrollable ride list above it.
          if (showFooter)
            Container(
              decoration: BoxDecoration(
                color: context.screenSurface,
                border: Border(
                  top: BorderSide(color: context.screenBorder, width: 1),
                ),
              ),
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).padding.bottom + 8,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildPaymentBar(context),
                  _buildConfirmButton(context),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          margin: const EdgeInsets.only(top: 10, bottom: 10),
          width: 38,
          height: 4,
          decoration: BoxDecoration(
            color: context.screenBorder,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
          child: Row(
            children: [
              Text(
                'Choose a ride',
                style: TextStyle(
                  color: context.textPrimary,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
              ),
              const Spacer(),
              if (!loading && errorMessage == null && rides.isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: context.soft(_A.blue),
                    borderRadius: BorderRadius.circular(_A.r8),
                  ),
                  child: Text(
                    '${rides.length} options',
                    style: const TextStyle(
                      color: _A.blue,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRouteInfo(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: context.screenSurfaceAlt,
        borderRadius: BorderRadius.circular(_A.r12),
        border: Border.all(color: context.screenBorder),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _RouteInfoChip(
            icon: Icons.route_rounded,
            value: fmtDistance(distance),
            label: 'Distance',
            color: _A.blue,
          ),
          Container(width: 1, height: 28, color: context.screenBorder),
          _RouteInfoChip(
            icon: Icons.access_time_rounded,
            value: fmtDuration(duration),
            label: 'Est. Time',
            color: _A.green,
          ),
          Container(width: 1, height: 28, color: context.screenBorder),
          _RouteInfoChip(
            icon: Icons.local_offer_rounded,
            value: 'Available',
            label: 'Offers',
            color: _A.amber,
          ),
        ],
      ),
    );
  }

  Widget _buildPaymentBar(BuildContext context) {
    final ride = rides.isNotEmpty ? rides[selectedIndex] : null;
    final wallet = ride?.wallet;
    final applied = walletApplies && wallet != null;

    // Line 2 — what the rider is paying with. The wallet is a toggle on top of
    // the method now, so it is named only when it is actually switched on.
    final String title;
    if (applied && wallet.remaining > 0) {
      title = 'Wallet + ${_Pay.label(payment.method)}';
    } else if (applied) {
      title = _Pay.label(_Pay.wallet);
    } else {
      title = _Pay.label(payment.method);
    }

    // Line 3 — the split in plain terms, or a nudge when there is an unused
    // balance sitting in the wallet. This is the one place the split is
    // spelled out, so it says what the rider actually hands over. Null keeps
    // the bar at two lines.
    String? note;
    Color noteColor = _A.green;
    IconData noteIcon = Icons.check_circle_rounded;
    if (applied && wallet.coversFullFare) {
      note = 'Paid from wallet — nothing to pay the driver';
    } else if (applied && wallet.isPartial) {
      note = '${_money(wallet.deducted)} wallet + '
          '${_money(wallet.remaining)} ${_Pay.shortLabel(payment.method)}';
      noteIcon = Icons.call_split_rounded;
    } else if (!payment.useWallet &&
        (wallet?.canUseWallet ?? walletBalance > 0)) {
      // A nudge, not a statement of what is happening — the wallet stays off
      // until the rider switches it on in the picker.
      note = 'Tap to use your ${_money(wallet?.balance ?? walletBalance)} '
          'wallet balance';
      noteColor = _A.blue;
      noteIcon = Icons.account_balance_wallet_rounded;
    }

    final accent = _Pay.color(applied ? _Pay.wallet : payment.method);

    return GestureDetector(
      onTap: onPaymentTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: context.screenSurfaceAlt,
          borderRadius: BorderRadius.circular(_A.r12),
          border: Border.all(
            color: applied
                ? _A.blue.withValues(alpha: 0.45)
                : context.screenBorder,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: context.soft(accent, lightAlpha: 0.12, darkAlpha: 0.24),
                borderRadius: BorderRadius.circular(_A.r8),
              ),
              child: Icon(
                _Pay.icon(applied ? _Pay.wallet : payment.method),
                size: 17,
                color: accent,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Payment',
                      style: TextStyle(
                          color: context.textMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.w500)),
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: context.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w700)),
                  if (note != null) ...[
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Icon(noteIcon, size: 11, color: noteColor),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            note,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: noteColor,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: context.screenBorder,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text('Change',
                  style: TextStyle(
                      color: context.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildConfirmButton(BuildContext context) {
    final r = rides.isNotEmpty ? rides[selectedIndex] : null;
    final label = r != null
        ? 'Confirm ${r.displayName}  •  ${_money(r.estimatedFare)}'
        : 'Confirm Ride';

    // The split is spelled out once, in the payment bar directly above this
    // button; repeating it here only made the two lines compete. The button
    // states the trip total — what the ride costs, however it is settled.
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: GestureDetector(
        onTap: confirming ? null : onConfirm,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 56,
          decoration: BoxDecoration(
            gradient: confirming
                ? null
                : const LinearGradient(
                    colors: AppColors.brandGradient,
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
            color: confirming ? AppColors.brandPrimary : null,
            borderRadius: BorderRadius.circular(16),
            boxShadow: confirming ? [] : _A.shadowBlue,
          ),
          child: Center(
            child: confirming
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                        strokeWidth: 2.5, color: AppColors.white),
                  )
                : Text(
                    label,
                    style: const TextStyle(
                      color: AppColors.white,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.2,
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildShimmer(BuildContext context) {
    return AnimatedBuilder(
      animation: shimmerAnim,
      builder: (_, __) {
        // Shimmer between surfaceAlt and surface
        final shimmerColor = Color.lerp(
          context.screenSurfaceAlt,
          context.screenBorder,
          shimmerAnim.value,
        )!;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Column(
            children: List.generate(
              4,
              (i) => Container(
                margin: const EdgeInsets.only(bottom: 10),
                height: 82,
                decoration: BoxDecoration(
                  color: shimmerColor,
                  borderRadius: BorderRadius.circular(_A.r14),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildError(BuildContext context) {
    final msg = errorMessage ?? 'An unexpected error occurred.';
    final lower = msg.toLowerCase();
    // Backend rejected this as a CITY-category fare because the trip crosses
    // the city boundary — the rider needs the Intercity flow instead, not a
    // retry (a retry on the same route fails the same way every time).
    final isOutsideCity = lower.contains('intercity');
    final isNoSvc = !isOutsideCity &&
        (lower.contains('not available') ||
            lower.contains('service') ||
            lower.contains('area'));
    final isAuth = !isOutsideCity &&
        (lower.contains('session') || lower.contains('log in'));

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: isOutsideCity
                  ? context.selectedSurface
                  : context.errorSurface(isNoSvc),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isOutsideCity
                  ? Icons.alt_route_rounded
                  : isNoSvc
                      ? Icons.location_off_rounded
                      : isAuth
                          ? Icons.lock_outline_rounded
                          : Icons.error_outline_rounded,
              color: isOutsideCity
                  ? _A.blue
                  : isNoSvc
                      ? _A.amber
                      : _A.red,
              size: 30,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            isOutsideCity
                ? 'Trip Goes Beyond City Limits'
                : isNoSvc
                    ? 'Area Not Covered'
                    : isAuth
                        ? 'Session Expired'
                        : 'Something Went Wrong',
            style: TextStyle(
              color: context.textPrimary,
              fontSize: 17,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            msg,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: context.textSecondary,
              fontSize: 13.5,
              height: 1.55,
            ),
          ),
          const SizedBox(height: 22),
          if (isOutsideCity) ...[
            _SwitchServiceButton(
              label: 'Switch to Intercity',
              icon: Icons.alt_route_rounded,
              onTap: onSwitchToIntercity,
            ),
            const SizedBox(height: 10),
            _ErrButton(
              label: 'Go Back',
              icon: Icons.arrow_back_rounded,
              filled: false,
              onTap: onBack,
            ),
          ] else
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _ErrButton(
                  label: 'Go Back',
                  icon: Icons.arrow_back_rounded,
                  filled: false,
                  onTap: onBack,
                ),
                if (!isNoSvc && !isAuth) ...[
                  const SizedBox(width: 12),
                  _ErrButton(
                    label: 'Retry',
                    icon: Icons.refresh_rounded,
                    filled: true,
                    onTap: onRetry,
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

// ── Switch-service button — full-width CTA offered when a fare estimate is
// rejected because the trip belongs to the other ride category ────────────

class _SwitchServiceButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  const _SwitchServiceButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        height: 52,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: AppColors.brandGradient,
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
          borderRadius: BorderRadius.circular(_A.r12),
          boxShadow: _A.shadowBlue,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: AppColors.white),
            const SizedBox(width: 8),
            Text(
              label,
              style: const TextStyle(
                color: AppColors.white,
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Route info chip ───────────────────────────────────────────────────────────

class _RouteInfoChip extends StatelessWidget {
  final IconData icon;
  final String value, label;
  final Color color;

  const _RouteInfoChip({
    required this.icon,
    required this.value,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 6),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(value,
                style: TextStyle(
                    color: color,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2)),
            Text(label,
                style: TextStyle(
                    color: context.textMuted,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500)),
          ],
        ),
      ],
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  RIDE TILE
// ══════════════════════════════════════════════════════════════════════════════

// NEW
class _RideTile extends StatelessWidget {
  final _RideOption ride;
  final bool isSelected, isFirst;
  final int etaMinutes;
  final String dropTime;
  final VoidCallback onTap;

  // Opened the fare breakup — disabled, see FARE BREAKUP at the foot of this
  // file. The tile's price is now plain text, and tapping anywhere on the tile
  // just selects the vehicle.
  // final VoidCallback onFareDetailsTap;

  const _RideTile({
    required this.ride,
    required this.isSelected,
    required this.etaMinutes,
    required this.dropTime,
    required this.onTap,
    required this.isFirst,
    // required this.onFareDetailsTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        margin: const EdgeInsets.fromLTRB(14, 0, 14, 8),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: isSelected ? context.selectedSurface : context.screenSurface,
          borderRadius: BorderRadius.circular(_A.r14),
          border: Border.all(
            color: isSelected ? _A.blue : context.screenBorder,
            width: isSelected ? 1.8 : 1.0,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Vehicle artwork (icon fallback)
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 54,
              height: 50,
              decoration: BoxDecoration(
                color: isSelected
                    ? context.soft(_A.blue)
                    : context.screenSurfaceAlt,
                borderRadius: BorderRadius.circular(_A.r12),
              ),
              child: Center(
                child: VehicleArt(
                  vehicleName: ride.vehicleName,
                  fallbackIcon: _vehicleIcon(ride.vehicleName),
                  iconColor: isSelected ? _A.blue : context.textPrimary,
                  size: 44,
                  iconSize: 26,
                  padding: 3,
                ),
              ),
            ),
            const SizedBox(width: 14),

            // Name / desc / meta
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        ride.displayName,
                        style: TextStyle(
                          color: context.textPrimary,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(width: 6),
                      _Pill(
                        icon: Icons.person_rounded,
                        label: '${ride.capacity}',
                        bg: context.screenSurfaceAlt,
                        fg: context.textSecondary,
                      ),
                      const SizedBox(width: 5),
                      if (isFirst)
                        _Pill(
                          label: '⚡ Fastest',
                          bg: context.amberSurface(),
                          fg: _A.amber,
                        ),
                    ],
                  ),
                  if (ride.isSurge) ...[
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Icon(Icons.trending_up_rounded,
                            size: 11, color: _A.orange),
                        const SizedBox(width: 3),
                        Expanded(
                          child: Text(
                            'Prices are high due to increased demand',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: _A.orange,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 3),
                  Text(
                    _vehicleDesc(ride.vehicleName),
                    style: TextStyle(
                      color: context.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Icon(Icons.access_time_rounded,
                          size: 11, color: context.textMuted),
                      const SizedBox(width: 3),
                      // NEW
                      // NEW
                      Expanded(
                        child: Text(
                          '$etaMinutes min away  ·  Drop off $dropTime',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: context.textSecondary,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),

            // Fare
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // The price used to double as the way into the fare breakup on
                // the selected tile. With that disabled it is plain text, and
                // the tile's own tap handler selects the ride.
                Text(
                  _money(ride.estimatedFare),
                  style: TextStyle(
                    color: context.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.3,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ── Pill badge ────────────────────────────────────────────────────────────────

class _Pill extends StatelessWidget {
  final IconData? icon;
  final String label;
  final Color bg, fg;

  const _Pill(
      {this.icon, required this.label, required this.bg, required this.fg});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 9, color: fg),
            const SizedBox(width: 2),
          ],
          Text(label,
              style: TextStyle(
                  color: fg, fontSize: 10, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

// ── Error button ──────────────────────────────────────────────────────────────

class _ErrButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool filled;
  final VoidCallback onTap;

  const _ErrButton({
    required this.label,
    required this.icon,
    required this.filled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
          decoration: BoxDecoration(
            color: filled ? context.textPrimary : context.screenSurface,
            borderRadius: BorderRadius.circular(_A.r12),
            border: filled
                ? null
                : Border.all(color: context.screenBorder, width: 1.5),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon,
                  size: 15,
                  color: filled ? context.screenSurface : context.textPrimary),
              const SizedBox(width: 7),
              Text(label,
                  style: TextStyle(
                      color:
                          filled ? context.screenSurface : context.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      );
}

// ══════════════════════════════════════════════════════════════════════════════
//  PAYMENT PICKER
// ══════════════════════════════════════════════════════════════════════════════

class _PaymentPickerSheet extends StatefulWidget {
  final _PaymentSelection current;

  /// Wallet split for the fare being booked — decides whether the wallet row
  /// is offered, and whether picking it needs a second method underneath.
  final _WalletInfo wallet;
  final num fare;

  const _PaymentPickerSheet({
    required this.current,
    required this.wallet,
    required this.fare,
  });

  @override
  State<_PaymentPickerSheet> createState() => _PaymentPickerSheetState();
}

class _PaymentPickerSheetState extends State<_PaymentPickerSheet> {
  late _PaymentSelection _sel = widget.current;

  _WalletInfo get _w => widget.wallet;

  /// The toggle as it actually applies: switched on, and allowed on this fare.
  bool get _walletOn => _sel.useWallet && _w.canUseWallet;

  /// Wallet is on but does not clear the fare, so [_PaymentSelection.method]
  /// settles what is left of it.
  bool get _splitsFare => _walletOn && _w.isPartial;

  void _toggleWallet(bool on) {
    if (!_w.canUseWallet) return;
    HapticFeedback.selectionClick();
    setState(() => _sel = _sel.copyWith(useWallet: on));
  }

  void _pickMethod(String method) {
    HapticFeedback.selectionClick();
    setState(() => _sel = _sel.copyWith(method: method));
  }

  /// Nothing is committed until this runs. The sheet no longer closes itself
  /// the moment a row is touched, because the wallet toggle and the method are
  /// now two separate choices and either can still be changed.
  void _done() {
    HapticFeedback.lightImpact();
    Navigator.pop(context, _PaymentChosen(_sel));
  }

  String get _methodsHeading {
    if (_splitsFare) return 'Pay the remaining ${_money(_w.remaining)} with';
    if (_walletOn) return 'If the fare changes, pay the difference with';
    return 'Pay with';
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: context.screenBorder,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text('Payment method',
                      style: TextStyle(
                          color: context.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3)),
                  const Spacer(),
                  if (widget.fare > 0)
                    Text('Trip total ${_money(widget.fare)}',
                        style: TextStyle(
                            color: context.textSecondary,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700)),
                ],
              ),
              if (_w.canUseWallet) ...[
                const SizedBox(height: 6),
                Text(
                  'Switch the wallet on to spend your balance on this trip. '
                  'Anything it does not cover is paid at the end.',
                  style: TextStyle(
                    color: context.textMuted,
                    fontSize: 12,
                    height: 1.45,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              _buildWalletCard(context),
              const SizedBox(height: 14),
              Text(
                _methodsHeading,
                style: TextStyle(
                    color: context.textMuted,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2),
              ),
              const SizedBox(height: 8),
              _buildMethodRow(context, _Pay.cash),
              //_buildMethodRow(context, _Pay.online),
              // if (_w.canUseWallet) ...[
              //   const SizedBox(height: 2),
              //   _buildAddMoneyLink(context),
              // ],
              const SizedBox(height: 4),
              _buildDoneButton(context),
            ],
          ),
        ),
      ),
    );
  }

  // ── Wallet ─────────────────────────────────────────────────────────────────

  /// The wallet is opt-in: this card is a switch, not a payment method that
  /// competes with cash and online. Off by default, so a balance is never
  /// spent because the rider failed to notice it had been picked for them.
  Widget _buildWalletCard(BuildContext context) {
    final usable = _w.canUseWallet;
    final on = _walletOn;

    return GestureDetector(
      onTap: usable ? () => _toggleWallet(!on) : null,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
        decoration: BoxDecoration(
          color: on ? context.selectedSurface : context.screenSurfaceAlt,
          borderRadius: BorderRadius.circular(_A.r12),
          border: Border.all(
            color: on ? _A.blue : context.screenBorder,
            width: on ? 1.6 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MergeSemantics(
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: context.soft(usable ? _A.green : _A.blue),
                      borderRadius: BorderRadius.circular(_A.r8),
                    ),
                    child: Icon(Icons.account_balance_wallet_rounded,
                        size: 18, color: usable ? _A.green : _A.blue),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Use wallet balance',
                            style: TextStyle(
                                color: context.textPrimary,
                                fontSize: 14,
                                fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(
                          usable
                              ? 'MyRide Wallet · ${_money(_w.balance)}'
                              : (_w.balance > 0
                                  ? 'Not available for this ride'
                                  : 'No balance yet'),
                          maxLines: 2,
                          style: TextStyle(
                              color: context.textSecondary,
                              fontSize: 12,
                              fontWeight: FontWeight.w500),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  // ── "Add money" pill — disabled ──────────────────────────
                  // if (!usable)
                  //   Container(
                  //     padding:
                  //         const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  //     decoration: BoxDecoration(
                  //       color: _A.blue,
                  //       borderRadius: BorderRadius.circular(20),
                  //     ),
                  //     child: const Text('Add money',
                  //         style: TextStyle(
                  //             color: AppColors.white,
                  //             fontSize: 12,
                  //             fontWeight: FontWeight.w700)),
                  //   )
                  // else
                  Switch.adaptive(
                    value: on,
                    onChanged: usable ? _toggleWallet : null,
                  ),
                ],
              ),
            ),

            // Coverage strip — only once the toggle is on, so an untouched
            // wallet never implies a deduction that isn't happening.
            if (on && widget.fare > 0) ...[
              const SizedBox(height: 12),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: context.walletSurface,
                  borderRadius: BorderRadius.circular(_A.r8),
                ),
                child: Row(
                  children: [
                    Icon(
                      _w.coversFullFare
                          ? Icons.check_circle_rounded
                          : Icons.call_split_rounded,
                      size: 13,
                      color: _A.green,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _w.coversFullFare
                            ? 'Covers this trip in full'
                            : 'Covers ${_money(_w.deducted)} · '
                                '${_money(_w.remaining)} left to pay',
                        style: const TextStyle(
                            color: _A.green,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ── Cash / Online ──────────────────────────────────────────────────────────

  /// Always a live choice now. With the wallet a separate toggle, this settles
  /// either the whole fare or whatever the wallet leaves behind.
  Widget _buildMethodRow(BuildContext context, String method) {
    final selected = _sel.method == method;
    final color = _Pay.color(method);

    return GestureDetector(
      onTap: () => _pickMethod(method),
      behavior: HitTestBehavior.opaque,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: selected ? context.selectedSurface : context.screenSurfaceAlt,
          borderRadius: BorderRadius.circular(_A.r12),
          border: Border.all(
            color: selected ? _A.blue : context.screenBorder,
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: context.soft(color),
                borderRadius: BorderRadius.circular(_A.r8),
              ),
              child: Icon(_Pay.icon(method), size: 18, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_Pay.label(method),
                      style: TextStyle(
                          color: context.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    method == _Pay.cash
                        ? 'Pay the driver at the end of the trip'
                        : 'UPI, card or net banking',
                    style: TextStyle(
                        color: context.textSecondary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500),
                  ),
                ],
              ),
            ),
            if (selected)
              Container(
                width: 20,
                height: 20,
                decoration:
                    const BoxDecoration(color: _A.blue, shape: BoxShape.circle),
                child: Icon(Icons.check_rounded,
                    size: 12, color: context.screenSurface),
              ),
          ],
        ),
      ),
    );
  }

  // ── "Add money to wallet" link — disabled ────────────────────────────────
  // Widget _buildAddMoneyLink(BuildContext context) {
  //   return GestureDetector(
  //     onTap: () => Navigator.pop(context, const _AddMoneyRequested()),
  //     behavior: HitTestBehavior.opaque,
  //     child: Padding(
  //       padding: const EdgeInsets.symmetric(vertical: 8),
  //       child: Row(
  //         mainAxisAlignment: MainAxisAlignment.center,
  //         children: [
  //           const Icon(Icons.add_circle_outline_rounded,
  //               size: 15, color: _A.blue),
  //           const SizedBox(width: 6),
  //           const Text('Add money to wallet',
  //               style: TextStyle(
  //                   color: _A.blue, fontSize: 13, fontWeight: FontWeight.w700)),
  //         ],
  //       ),
  //     ),
  //   );
  // }

  Widget _buildDoneButton(BuildContext context) {
    final String label;
    if (_splitsFare) {
      label = 'Use ${_money(_w.deducted)} wallet + '
          '${_money(_w.remaining)} ${_Pay.shortLabel(_sel.method)}';
    } else if (_walletOn) {
      label = 'Pay ${_money(_w.deducted)} from wallet';
    } else {
      label = 'Pay by ${_Pay.shortLabel(_sel.method)}';
    }

    return GestureDetector(
      onTap: _done,
      child: Container(
        height: 52,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: AppColors.brandGradient,
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
          borderRadius: BorderRadius.circular(_A.r14),
        ),
        child: Center(
          child: Text(
            label,
            style: const TextStyle(
              color: AppColors.white,
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
            ),
          ),
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  FARE BREAKUP — DISABLED
// ══════════════════════════════════════════════════════════════════════════════
//
// The component-by-component breakdown is switched off: it is an estimate, and
// showing it line by line reads as a quote the rider can hold us to. The fare
// the rider agrees to is the total on the ride tile and the confirm button.
//
// Everything below stays commented out — along with `_showFareBreakup`, the
// `onFareDetailsTap` plumbing and the info glyph on the selected tile — so the
// sheet can be brought back as one piece if the numbers are ever worth showing.

// class _FareBreakupSheet extends StatelessWidget {
//   final _RideOption ride;
//
//   /// Amount the wallet takes off this fare — 0 when wallet isn't the method.
//   final double walletApplied;
//
//   /// What settles the rest: the secondary method under a wallet payment, or
//   /// the plain method when the wallet isn't in play.
//   final String secondaryLabel;
//
//   const _FareBreakupSheet({
//     required this.ride,
//     required this.walletApplied,
//     required this.secondaryLabel,
//   });
//
//   num _n(String key) => (ride.breakup[key] as num?) ?? 0;
//
//   @override
//   Widget build(BuildContext context) {
//     // Surge is folded into rideFare by the backend, so show it as the gap
//     // between the listed components and that subtotal — otherwise the column
//     // doesn't add up for the rider reading it.
//     final components = _n('baseFare') +
//         _n('distanceCharge') +
//         _n('timeCharge') +
//         _n('nightCharge') +
//         _n('waitingCharge') +
//         _n('extraKmCharge') +
//         _n('tollCharges') +
//         _n('parkingCharges');
//     final surgeDelta = ride.rideFare - components;
//     final showSurge = ride.isSurge && surgeDelta > 0;
//     final manualExtras = ride.breakup['tollChargesManual'] == true ||
//         ride.breakup['parkingChargesManual'] == true;
//     final toPay = math.max(0.0, ride.estimatedFare - walletApplied);
//
//     return SafeArea(
//       child: SingleChildScrollView(
//         child: Padding(
//           padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
//           child: Column(
//             mainAxisSize: MainAxisSize.min,
//             crossAxisAlignment: CrossAxisAlignment.start,
//             children: [
//               Center(
//                 child: Container(
//                   width: 38,
//                   height: 4,
//                   margin: const EdgeInsets.only(bottom: 16),
//                   decoration: BoxDecoration(
//                     color: context.screenBorder,
//                     borderRadius: BorderRadius.circular(2),
//                   ),
//                 ),
//               ),
//               Row(
//                 children: [
//                   Text('Fare details',
//                       style: TextStyle(
//                           color: context.textPrimary,
//                           fontSize: 16,
//                           fontWeight: FontWeight.w800,
//                           letterSpacing: -0.3)),
//                   const Spacer(),
//                   Container(
//                     padding:
//                         const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
//                     decoration: BoxDecoration(
//                       color: context.soft(_A.blue),
//                       borderRadius: BorderRadius.circular(_A.r8),
//                     ),
//                     child: Text(ride.displayName,
//                         style: const TextStyle(
//                             color: _A.blue,
//                             fontSize: 12,
//                             fontWeight: FontWeight.w700)),
//                   ),
//                 ],
//               ),
//               const SizedBox(height: 16),
//               if (_n('baseFare') > 0)
//                 _BreakRow(label: 'Base fare', value: _n('baseFare')),
//               if (_n('distanceCharge') > 0)
//                 _BreakRow(
//                     label: 'Distance charge', value: _n('distanceCharge')),
//               if (_n('timeCharge') > 0)
//                 _BreakRow(label: 'Time charge', value: _n('timeCharge')),
//               if (_n('extraKmCharge') > 0)
//                 _BreakRow(
//                     label: 'Extra distance (${_n('extraKm')} km)',
//                     value: _n('extraKmCharge')),
//               if (_n('nightCharge') > 0)
//                 _BreakRow(label: 'Night charge', value: _n('nightCharge')),
//               if (_n('waitingCharge') > 0)
//                 _BreakRow(label: 'Waiting charge', value: _n('waitingCharge')),
//               if (_n('tollCharges') > 0)
//                 _BreakRow(label: 'Toll charges', value: _n('tollCharges')),
//               if (_n('parkingCharges') > 0)
//                 _BreakRow(
//                     label: 'Parking charges', value: _n('parkingCharges')),
//               if (showSurge)
//                 _BreakRow(
//                   label:
//                       'Peak demand (${ride.surgeMultiplier.toStringAsFixed(1)}×)',
//                   value: surgeDelta,
//                   valueColor: _A.orange,
//                 ),
//               Padding(
//                 padding: const EdgeInsets.symmetric(vertical: 10),
//                 child: Divider(height: 1, color: context.screenBorder),
//               ),
//               _BreakRow(label: 'Ride fare', value: ride.rideFare, bold: true),
//               if (ride.insuranceIncluded && ride.insuranceFee > 0)
//                 _BreakRow(
//                   label: ride.insuranceLabel,
//                   value: ride.insuranceFee,
//                   note: ride.insuranceCoverage > 0
//                       ? 'Covers up to ${_money(ride.insuranceCoverage)}'
//                       : null,
//                 ),
//               if (ride.subscriptionDiscount > 0)
//                 _BreakRow(
//                   label: 'Subscription discount',
//                   value: -ride.subscriptionDiscount,
//                   valueColor: _A.green,
//                 ),
//               Padding(
//                 padding: const EdgeInsets.symmetric(vertical: 10),
//                 child: Divider(height: 1, color: context.screenBorder),
//               ),
//               _BreakRow(
//                   label: 'Total fare',
//                   value: ride.estimatedFare,
//                   bold: true,
//                   large: true),
//               if (walletApplied > 0) ...[
//                 const SizedBox(height: 8),
//                 _BreakRow(
//                   label: 'Paid from wallet',
//                   value: -walletApplied,
//                   valueColor: _A.green,
//                   bold: true,
//                 ),
//                 Padding(
//                   padding: const EdgeInsets.symmetric(vertical: 10),
//                   child: Divider(height: 1, color: context.screenBorder),
//                 ),
//                 _BreakRow(
//                   label: toPay > 0
//                       ? 'To pay by ${secondaryLabel.toLowerCase()}'
//                       : 'To pay',
//                   value: toPay,
//                   bold: true,
//                   large: true,
//                 ),
//               ],
//               if (manualExtras) ...[
//                 const SizedBox(height: 14),
//                 Container(
//                   padding: const EdgeInsets.all(11),
//                   decoration: BoxDecoration(
//                     color: context.screenSurfaceAlt,
//                     borderRadius: BorderRadius.circular(_A.r8),
//                   ),
//                   child: Row(
//                     crossAxisAlignment: CrossAxisAlignment.start,
//                     children: [
//                       Icon(Icons.info_outline_rounded,
//                           size: 14, color: context.textMuted),
//                       const SizedBox(width: 8),
//                       Expanded(
//                         child: Text(
//                           'Tolls and parking, if any, are paid on the trip and '
//                           'added to your final fare.',
//                           style: TextStyle(
//                             color: context.textSecondary,
//                             fontSize: 11.5,
//                             height: 1.45,
//                             fontWeight: FontWeight.w500,
//                           ),
//                         ),
//                       ),
//                     ],
//                   ),
//                 ),
//               ],
//             ],
//           ),
//         ),
//       ),
//     );
//   }
// }
//
// /// One label/amount line of the fare breakup.
// class _BreakRow extends StatelessWidget {
//   final String label;
//   final num value;
//   final bool bold, large;
//   final Color? valueColor;
//   final String? note;
//
//   const _BreakRow({
//     required this.label,
//     required this.value,
//     this.bold = false,
//     this.large = false,
//     this.valueColor,
//     this.note,
//   });
//
//   @override
//   Widget build(BuildContext context) {
//     final negative = value < 0;
//     return Padding(
//       padding: const EdgeInsets.symmetric(vertical: 4),
//       child: Row(
//         crossAxisAlignment: CrossAxisAlignment.start,
//         children: [
//           Expanded(
//             child: Column(
//               crossAxisAlignment: CrossAxisAlignment.start,
//               children: [
//                 Text(
//                   label,
//                   style: TextStyle(
//                     color: bold ? context.textPrimary : context.textSecondary,
//                     fontSize: large ? 14.5 : 13,
//                     fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
//                   ),
//                 ),
//                 if (note != null) ...[
//                   const SizedBox(height: 2),
//                   Text(
//                     note!,
//                     style: TextStyle(
//                         color: context.textMuted,
//                         fontSize: 11,
//                         fontWeight: FontWeight.w500),
//                   ),
//                 ],
//               ],
//             ),
//           ),
//           const SizedBox(width: 12),
//           Text(
//             '${negative ? '−' : ''}${_money(value.abs())}',
//             style: TextStyle(
//               color: valueColor ?? context.textPrimary,
//               fontSize: large ? 16 : 13.5,
//               fontWeight: bold ? FontWeight.w900 : FontWeight.w700,
//               letterSpacing: -0.2,
//             ),
//           ),
//         ],
//       ),
//     );
//   }
// }
