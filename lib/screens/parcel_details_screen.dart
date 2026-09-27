import '../core/api_exception.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/active_ride_guard.dart';
import '../core/app_colors.dart';
import '../core/vehicle_art.dart';
import '../models/parcel_models.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../widgets/shimmer.dart';

// ══════════════════════════════════════════════════════════════════════════════
//  DESIGN TOKENS — mirrors _T in parcel_screen.dart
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

  static List<BoxShadow> get shadowXs => [
        BoxShadow(
          color: AppColors.black.withAlpha(10),
          blurRadius: 6,
          offset: const Offset(0, 1),
        ),
      ];
}

// ══════════════════════════════════════════════════════════════════════════════
//  MODELS
// ══════════════════════════════════════════════════════════════════════════════

/// One vehicle option returned by /api/fare/estimate for this route.
class _ParcelVehicle {
  final String vehicleId;
  final String vehicleName;
  final int estimatedFare;
  final String currency;

  const _ParcelVehicle({
    required this.vehicleId,
    required this.vehicleName,
    required this.estimatedFare,
    required this.currency,
  });

  factory _ParcelVehicle.fromJson(Map<String, dynamic> json) {
    return _ParcelVehicle(
      vehicleId: json['vehicleId']?.toString() ?? '',
      vehicleName: json['vehicleName']?.toString() ?? 'Vehicle',
      estimatedFare: (json['estimatedFare'] as num?)?.toInt() ?? 0,
      currency: json['currency']?.toString() ?? 'INR',
    );
  }

  String get displayName => vehicleName.isEmpty
      ? 'Vehicle'
      : vehicleName[0].toUpperCase() + vehicleName.substring(1).toLowerCase();

  IconData get icon {
    final n = vehicleName.toUpperCase();
    if (n.contains('BIKE') || n.contains('MOTO')) {
      return Icons.two_wheeler_rounded;
    }
    if (n.contains('AUTO')) return Icons.local_taxi_rounded;
    return Icons.directions_car_rounded;
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  PARCEL DETAILS SCREEN — package info, vehicle, payment, book
// ══════════════════════════════════════════════════════════════════════════════

class ParcelDetailsScreen extends StatefulWidget {
  final ParcelPoint pickup;
  final ParcelPoint drop;

  const ParcelDetailsScreen({
    super.key,
    required this.pickup,
    required this.drop,
  });

  @override
  State<ParcelDetailsScreen> createState() => _ParcelDetailsScreenState();
}

class _ParcelDetailsScreenState extends State<ParcelDetailsScreen> {
  // ── Parcel details ────────────────────────────────────────────────────────
  String _parcelType = 'PACKAGE';
  final _weightCtrl = TextEditingController(text: '1');
  bool _isFragile = false;
  final _pickupInstrCtrl = TextEditingController();
  final _dropInstrCtrl = TextEditingController();

  // ── Fare ──────────────────────────────────────────────────────────────────
  List<_ParcelVehicle> _vehicles = [];
  int _selectedVehicle = 0;
  String _cityId = '';
  double _distance = 0;
  double _duration = 0;
  bool _loadingFare = true;
  String? _fareError;

  // ── Booking ───────────────────────────────────────────────────────────────
  String _paymentMethod = 'CASH';
  bool _booking = false;

  @override
  void initState() {
    super.initState();
    // Both ends were confirmed to be in this city before we got here; the fare
    // estimate only fills it in if that lookup came back empty.
    _cityId = widget.pickup.cityId;
    _fetchEstimate();
  }

  @override
  void dispose() {
    _weightCtrl.dispose();
    _pickupInstrCtrl.dispose();
    _dropInstrCtrl.dispose();
    super.dispose();
  }

  // ── Fare estimate ─────────────────────────────────────────────────────────

  Future<void> _fetchEstimate() async {
    setState(() {
      _loadingFare = true;
      _fareError = null;
    });

    final token = await StorageService.getToken();
    if (token == null || token.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loadingFare = false;
        _fareError = 'Session expired. Please log in again.';
      });
      return;
    }

    try {
      final res = await ApiService.estimateFare(
        token: token,
        category: 'PARCEL',
        pickupLat: widget.pickup.lat,
        pickupLng: widget.pickup.lng,
        dropLat: widget.drop.lat,
        dropLng: widget.drop.lng,
      );
      if (!mounted) return;

      if (res['success'] != true) {
        setState(() {
          _loadingFare = false;
          _fareError = res['message']?.toString().isNotEmpty == true
              ? res['message'].toString()
              : 'Could not fetch parcel fares.';
        });
        return;
      }

      final data = res['data'];
      final vehicles = (data is List ? data : const [])
          .whereType<Map<String, dynamic>>()
          .map(_ParcelVehicle.fromJson)
          .where((v) => v.vehicleId.isNotEmpty)
          .toList()
        ..sort((a, b) => a.estimatedFare.compareTo(b.estimatedFare));

      setState(() {
        _vehicles = vehicles;
        _selectedVehicle = 0;
        if (_cityId.isEmpty) _cityId = _extractCityId(res['city']);
        _distance = (res['distance'] as num?)?.toDouble() ?? 0;
        _duration = (res['duration'] as num?)?.toDouble() ?? 0;
        _loadingFare = false;
        if (vehicles.isEmpty) {
          _fareError = 'No parcel vehicles available on this route.';
        }
      });
    } catch (e) {
      debugPrint('Parcel fare load failed: $e');
      if (!mounted) return;
      setState(() {
        _loadingFare = false;
        // ApiException.toString() is already user-facing ("No internet
        // connection.", "Connection timed out."). Anything else this bare catch
        // picks up is a runtime error whose text is not fit to show a rider.
        _fareError = e is ApiException
            ? e.message
            : 'Could not load fares. Please try again.';
      });
    }
  }

  /// `city` comes back either as an object or as a bare id string.
  String _extractCityId(dynamic city) {
    if (city is String) return city;
    if (city is Map) {
      return (city['_id'] ?? city['cityId'] ?? city['id'] ?? '').toString();
    }
    return '';
  }

  // ── Booking ───────────────────────────────────────────────────────────────

  num get _weightKg {
    final parsed = double.tryParse(_weightCtrl.text.trim()) ?? 0;
    if (parsed <= 0) return 0;
    return parsed == parsed.roundToDouble() ? parsed.round() : parsed;
  }

  bool get _canBook =>
      !_booking && !_loadingFare && _vehicles.isNotEmpty && _weightKg > 0;

  Future<void> _book() async {
    if (!_canBook) return;
    HapticFeedback.mediumImpact();
    setState(() => _booking = true);

    final token = await StorageService.getToken();
    if (token == null || token.isEmpty) {
      if (!mounted) return;
      setState(() => _booking = false);
      _snack('Session expired. Please log in again.', isError: true);
      return;
    }

    if (!mounted) return;

    // Never a second trip on top of one already under way.
    if (!await ActiveRideGuard.confirmCanBook(context, token: token)) {
      if (mounted) setState(() => _booking = false);
      return;
    }
    if (!mounted) return;

    final vehicle = _vehicles[_selectedVehicle];

    // Book stays disabled once we have navigated. `finally` runs on a `return`
    // too, and re-enabling the button while the route is being removed leaves it
    // tappable for those frames — on a booking that has already gone through.
    var navigated = false;

    try {
      final res = await ApiService.createRide(
        token: token,
        category: 'PARCEL',
        cityId: _cityId.isEmpty ? null : _cityId,
        vehicleId: vehicle.vehicleId,
        paymentMethod: _paymentMethod,
        pickupLat: widget.pickup.lat,
        pickupLng: widget.pickup.lng,
        dropLat: widget.drop.lat,
        dropLng: widget.drop.lng,
        pickupPoints: [widget.pickup.toPointJson()],
        dropPoints: [widget.drop.toPointJson()],
        parcelDetails: {
          'receiverName': widget.drop.contactName,
          'receiverPhone': widget.drop.contactPhone,
          'parcelType': _parcelType,
          'weightKg': _weightKg,
          'isFragile': _isFragile,
          'pickupInstructions': _pickupInstrCtrl.text.trim(),
          'deliveryInstructions': _dropInstrCtrl.text.trim(),
        },
      );
      if (!mounted) return;

      if (res['success'] == true) {
        final d = res['data'] as Map<String, dynamic>?;
        // The parcel is booked — this screen must not be reachable behind the
        // matching radar any more. Its Book button is still live (the `finally`
        // below re-enables it) and its fares are now stale, and once the
        // 5-minute search auto-cancels, driver matching's PopScope lets a back
        // gesture through as a plain pop, which landed the rider right back on
        // that button.
        //
        // Same mechanism the matching → tracking hop already uses: keep
        // everything up to and including '/home' and drop the booking flow.
        // Not `route.isFirst` — after a fresh login the first route is
        // '/login', not '/home'.
        navigated = true;
        Navigator.pushNamedAndRemoveUntil(
            context, '/driver-matching', ModalRoute.withName('/home'),
            arguments: {
          'rideId': d?['rideId']?.toString() ?? d?['_id']?.toString() ?? '',
          'otp': d?['otp']?.toString() ?? '',
          'amount': d?['estimatedFare'] ?? vehicle.estimatedFare,
          'vehicleName': vehicle.displayName,
          'pickup': widget.pickup.fullAddress,
          'drop': widget.drop.fullAddress,
          'pickupLat': widget.pickup.lat,
          'pickupLng': widget.pickup.lng,
          'dropLat': widget.drop.lat,
          'dropLng': widget.drop.lng,
        });
        return;
      } else {
        _snack(
          res['message']?.toString().isNotEmpty == true
              ? res['message'].toString()
              : 'Could not book the parcel.',
          isError: true,
        );
      }
    } catch (e) {
      debugPrint('Parcel booking failed: $e');
      if (mounted) {
        _snack(
          e is ApiException
              ? e.message
              : 'Could not book the parcel. Please try again.',
          isError: true,
        );
      }
    } finally {
      if (mounted && !navigated) setState(() => _booking = false);
    }
  }

  void _snack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: isError ? _T.red : null,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    _T.configure(context);

    return Scaffold(
      backgroundColor: _T.bg,
      appBar: AppBar(
        backgroundColor: _T.surface,
        surfaceTintColor: AppColors.transparent,
        elevation: 0,
        title: Text(
          'Parcel details',
          style: TextStyle(
            color: _T.textPri,
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
        iconTheme: IconThemeData(color: _T.textPri),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
        children: [
          _buildRouteCard(),
          const SizedBox(height: 16),
          _sectionTitle('WHAT ARE YOU SENDING?'),
          _buildTypeChips(),
          const SizedBox(height: 16),
          _sectionTitle('WEIGHT'),
          _buildWeight(),
          const SizedBox(height: 8),
          _buildFragileTile(),
          const SizedBox(height: 16),
          _sectionTitle('INSTRUCTIONS (OPTIONAL)'),
          _buildInstructions(),
          const SizedBox(height: 16),
          _sectionTitle('CHOOSE A VEHICLE'),
          _buildVehicles(),
          const SizedBox(height: 16),
          _sectionTitle('PAYMENT'),
          _buildPayment(),
        ],
      ),
      bottomNavigationBar: _buildBookBar(),
    );
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 8),
      child: Text(
        text,
        style: TextStyle(
          color: _T.textHint,
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.4,
        ),
      ),
    );
  }

  Widget _card({required Widget child, EdgeInsets? padding}) {
    return Container(
      width: double.infinity,
      padding: padding ?? const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _T.surface,
        borderRadius: BorderRadius.circular(_T.r18),
        border: Border.all(color: _T.border),
        boxShadow: _T.shadowXs,
      ),
      child: child,
    );
  }

  Widget _buildRouteCard() {
    return _card(
      child: Column(
        children: [
          _routeRow(
            color: _T.green,
            label: 'Pickup',
            point: widget.pickup,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Divider(height: 1, color: _T.border),
          ),
          _routeRow(
            color: _T.drop,
            label: 'Drop',
            point: widget.drop,
          ),
          if (_distance > 0 || _duration > 0) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(Icons.route_rounded, size: 15, color: _T.textHint),
                const SizedBox(width: 6),
                Text(
                  '${_distance.toStringAsFixed(1)} km'
                  '${_duration > 0 ? ' · ${_duration.round()} min' : ''}',
                  style: TextStyle(color: _T.textSec, fontSize: 12.5),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _routeRow({
    required Color color,
    required String label,
    required ParcelPoint point,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 10,
          height: 10,
          margin: const EdgeInsets.only(top: 5),
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: _T.textHint,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.8,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                point.fullAddress,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _T.textPri,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${point.contactName} · ${point.contactPhone}',
                style: TextStyle(color: _T.textSec, fontSize: 12.5),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTypeChips() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: ParcelType.all.map((t) {
        final selected = t.value == _parcelType;
        return ChoiceChip(
          label: Text(t.label),
          selected: selected,
          onSelected: (_) {
            HapticFeedback.selectionClick();
            setState(() => _parcelType = t.value);
          },
          showCheckmark: false,
          backgroundColor: _T.surface,
          selectedColor: AppColors.brandPrimary,
          side:
              BorderSide(color: selected ? AppColors.brandPrimary : _T.border),
          labelStyle: TextStyle(
            color: selected ? AppColors.white : _T.textPri,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        );
      }).toList(),
    );
  }

  Widget _buildWeight() {
    return _card(
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _weightCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
              ],
              onChanged: (_) => setState(() {}),
              style: TextStyle(color: _T.textPri, fontSize: 15),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: 'Approx. weight',
                hintStyle: TextStyle(color: _T.textHint),
                suffixText: 'kg',
                suffixStyle: TextStyle(color: _T.textSec),
              ),
            ),
          ),
          ...[1, 2, 5, 10].map(
            (kg) => Padding(
              padding: const EdgeInsets.only(left: 6),
              child: GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _weightCtrl.text = '$kg');
                },
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: _T.surfaceElev,
                    borderRadius: BorderRadius.circular(_T.r12),
                    border: Border.all(color: _T.border),
                  ),
                  child: Text(
                    '$kg',
                    style: TextStyle(
                      color: _T.textPri,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFragileTile() {
    return _card(
      padding: const EdgeInsets.fromLTRB(14, 2, 8, 2),
      child: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: _isFragile,
        onChanged: (v) {
          HapticFeedback.selectionClick();
          setState(() => _isFragile = v);
        },
        title: Text(
          'Fragile item',
          style: TextStyle(
            color: _T.textPri,
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Text(
          'Handle with extra care',
          style: TextStyle(color: _T.textSec, fontSize: 12.5),
        ),
      ),
    );
  }

  Widget _buildInstructions() {
    return _card(
      child: Column(
        children: [
          TextField(
            controller: _pickupInstrCtrl,
            maxLines: 2,
            maxLength: 200,
            style: TextStyle(color: _T.textPri, fontSize: 14),
            decoration: InputDecoration(
              labelText: 'Pickup instructions',
              labelStyle: TextStyle(color: _T.textHint),
              counterText: '',
              border: InputBorder.none,
              hintText: 'e.g. Collect from 2nd floor, flat 203',
              hintStyle: TextStyle(color: _T.textHint, fontSize: 13),
            ),
          ),
          SizedBox(height: 6),
          Divider(height: 1, color: _T.border),
          SizedBox(height: 6),
          TextField(
            controller: _dropInstrCtrl,
            maxLines: 2,
            maxLength: 200,
            style: TextStyle(color: _T.textPri, fontSize: 14),
            decoration: InputDecoration(
              labelText: 'Delivery instructions',
              labelStyle: TextStyle(color: _T.textHint),
              counterText: '',
              border: InputBorder.none,
              hintText: 'e.g. Call receiver at the security gate',
              hintStyle: TextStyle(color: _T.textHint, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVehicles() {
    if (_loadingFare) {
      return _card(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: const VehicleListSkeleton(),
      );
    }

    if (_fareError != null) {
      return _card(
        child: Column(
          children: [
            Icon(Icons.error_outline_rounded, color: _T.red, size: 26),
            const SizedBox(height: 8),
            Text(
              _fareError!,
              textAlign: TextAlign.center,
              style: TextStyle(color: _T.textSec, fontSize: 13.5),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: _fetchEstimate,
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    return _card(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: List.generate(_vehicles.length, (i) {
          final v = _vehicles[i];
          final selected = i == _selectedVehicle;
          return InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _selectedVehicle = i);
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              color: selected
                  ? AppColors.brandPrimary.withAlpha(12)
                  : AppColors.transparent,
              child: Row(
                children: [
                  VehicleArt(
                    vehicleName: v.vehicleName,
                    fallbackIcon: v.icon,
                    iconColor: _T.textPri,
                    size: 38,
                    iconSize: 24,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      v.displayName,
                      style: TextStyle(
                        color: _T.textPri,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Text(
                    '₹${v.estimatedFare}',
                    style: TextStyle(
                      color: _T.textPri,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 20,
                    color: selected ? AppColors.brandPrimary : _T.textHint,
                  ),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildPayment() {
    const methods = [
      ('CASH', 'Cash', Icons.payments_rounded),
      ('ONLINE', 'Online', Icons.qr_code_2_rounded),
    ];
    return Row(
      children: methods.map((m) {
        final selected = _paymentMethod == m.$1;
        return Expanded(
          child: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _paymentMethod = m.$1);
              },
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  color: _T.surface,
                  borderRadius: BorderRadius.circular(_T.r14),
                  border: Border.all(
                    color: selected ? AppColors.brandPrimary : _T.border,
                    width: selected ? 1.6 : 1,
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(m.$3, size: 18, color: _T.textPri),
                    const SizedBox(width: 8),
                    Text(
                      m.$2,
                      style: TextStyle(
                        color: _T.textPri,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildBookBar() {
    final fare = _vehicles.isEmpty ? null : _vehicles[_selectedVehicle];
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        decoration: BoxDecoration(
          color: _T.surface,
          border: Border(top: BorderSide(color: _T.border)),
        ),
        child: Row(
          children: [
            if (fare != null) ...[
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Estimated',
                    style: TextStyle(color: _T.textHint, fontSize: 11),
                  ),
                  Text(
                    '₹${fare.estimatedFare}',
                    style: TextStyle(
                      color: _T.textPri,
                      fontSize: 19,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 16),
            ],
            Expanded(
              child: SizedBox(
                height: 52,
                child: ElevatedButton(
                  onPressed: _canBook ? _book : null,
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
                  child: _booking
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: AppColors.lightTextPrimary,
                          ),
                        )
                      : const Text(
                          'Book parcel',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
