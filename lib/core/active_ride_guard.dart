import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/ride_status.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../services/vehicle_catalog.dart';
import 'app_colors.dart';
import 'screen_theme.dart';
import 'vehicle_art.dart';

// ══════════════════════════════════════════════════════════════════════════════
//  ACTIVE RIDE GUARD
//
//  One rule, applied everywhere a trip can be started: a rider with a trip
//  already under way finishes or cancels it before booking another.
//
//  Two checks back it up. Home refuses to open a booking flow while the ride it
//  is showing is live — instant, no network. And every Book button asks the
//  server once more just before it books, which covers a home screen that had
//  not loaded yet or a ride started from another device.
// ══════════════════════════════════════════════════════════════════════════════

/// How a live ride is labelled wherever it is listed.
typedef RidePhase = ({String label, IconData icon, Color color});

abstract final class ActiveRideGuard {
  /// A trip booked for later — an intercity reservation for tomorrow — is not
  /// under way yet, and must not stop the rider taking a ride today. It starts
  /// counting this long before its pickup, or as soon as a driver takes it.
  static const Duration _scheduledLeadTime = Duration(hours: 1);

  /// Whether [ride] stops a new booking: it has a status, the status has not
  /// ended, and it is not a reservation whose pickup is still well ahead.
  static bool blocks(Map<String, dynamic> ride) {
    final raw = _text(ride['status']);
    if (raw.isEmpty) return false;

    final status = RideStatus.parse(raw);
    if (status.isTerminal) return false;

    final scheduled =
        DateTime.tryParse(_text(ride['scheduledPickupTime']))?.toLocal();
    if (scheduled != null &&
        !status.hasDriver &&
        scheduled.isAfter(DateTime.now().add(_scheduledLeadTime))) {
      return false;
    }
    return true;
  }

  /// The first ride in [rides] that blocks a new booking, or null.
  static Map<String, dynamic>? firstBlocking(
    Iterable<Map<String, dynamic>> rides,
  ) {
    for (final ride in rides) {
      if (blocks(ride)) return ride;
    }
    return null;
  }

  /// Asks the server for a ride that blocks a new booking.
  ///
  /// Null when there is none — and also when the check itself fails. A dead
  /// link or a slow server must never be the reason a rider cannot book; the
  /// booking call that follows reports its own errors.
  static Future<Map<String, dynamic>?> fetchBlockingRide({
    String? token,
  }) async {
    try {
      final auth = token ?? await StorageService.getToken();
      if (auth == null || auth.isEmpty) return null;

      final res = await ApiService.activeRide(
        auth,
        timeout: const Duration(seconds: 6),
      );
      final data = res['data'];
      if (data is! List) return null;
      return firstBlocking(
        data.whereType<Map>().map((m) => Map<String, dynamic>.from(m)),
      );
    } catch (e) {
      debugPrint('Active ride check failed, not blocking: $e');
      return null;
    }
  }

  /// For a Book button: true when it is fine to go ahead. Otherwise tells the
  /// rider why not, offers them their current ride, and returns false.
  static Future<bool> confirmCanBook(
    BuildContext context, {
    String? token,
  }) async {
    final ride = await fetchBlockingRide(token: token);
    if (ride == null) return true;
    if (context.mounted) await showBlockedSheet(context, ride);
    return false;
  }

  // ── Where a live ride is shown ──────────────────────────────────────────────

  /// Opens [ride] where it belongs: the matching radar while it is still
  /// looking for a driver, live tracking once one is on it.
  static Future<void> openRide(
    BuildContext context,
    Map<String, dynamic> ride,
  ) {
    HapticFeedback.lightImpact();
    // Live tracking fetches the active ride itself, so it takes no arguments;
    // the matching screen is driven by the ones below.
    if (_isTrackable(ride)) {
      return Navigator.pushNamed(context, '/live-tracking');
    }
    return Navigator.pushNamed(
      context,
      '/driver-matching',
      arguments: {
        'rideId': _text(ride['_id'] ?? ride['rideId']),
        'otp': _text(ride['otp'], fallback: '--'),
        'amount':
            _num(ride['estimatedFare'] ?? ride['amount'] ?? ride['fare']).round(),
        'vehicleName': vehicleName(ride),
        'pickup': _placeAddress(ride['pickup'], 'Pickup Location'),
        'drop': _placeAddress(ride['drop'], 'Drop Location'),
        'pickupLat': _coordinate(ride['pickup'], 1),
        'pickupLng': _coordinate(ride['pickup'], 0),
        'dropLat': _coordinate(ride['drop'], 1),
        'dropLng': _coordinate(ride['drop'], 0),
        // All of them — a ride can have more than one.
        'pickupPoints': ride['pickupPoints'],
      },
    );
  }

  /// Whether the rider belongs on live tracking rather than the matching
  /// radar: once a driver is assigned, has arrived, or the trip is running.
  static bool _isTrackable(Map<String, dynamic> ride) {
    final status = RideStatus.parse(_text(ride['status']));
    if (status == RideStatus.searching) return false;
    if (status.hasDriver) return true;

    final pickupStatus = _text(ride['pickupStatus']).toUpperCase();
    if (pickupStatus == 'ON_THE_WAY' ||
        pickupStatus == 'ARRIVED_AT_PICKUP' ||
        pickupStatus == 'PICKED_UP') {
      return true;
    }
    // Unknown status: a driver on the ride means there is something to track.
    // Populated, `driverId` is the driver record rather than an id string.
    final driver = ride['driverId'];
    return driver is Map ? driver.isNotEmpty : _text(driver).isNotEmpty;
  }

  /// The label, icon and colour for where [ride] is up to.
  static RidePhase phaseOf(Map<String, dynamic> ride) {
    final raw = _text(ride['status']);
    switch (RideStatus.parse(raw)) {
      case RideStatus.searching:
        return (
          label: 'Finding Driver',
          icon: Icons.radar_rounded,
          color: AppColors.amber,
        );
      case RideStatus.driverAssigned:
        return (
          label: 'Driver Assigned',
          icon: Icons.assignment_rounded,
          color: AppColors.brandPrimary,
        );
      case RideStatus.driverArrived:
        return (
          label: 'Driver Arrived',
          icon: Icons.check_circle_rounded,
          color: AppColors.green,
        );
      case RideStatus.ongoing:
        return (
          label: _text(ride['pickupStatus']).toUpperCase() == 'PICKED_UP'
              ? 'Trip Started'
              : 'In Progress',
          icon: Icons.directions_car_rounded,
          color: AppColors.amber,
        );
      case RideStatus.completed:
      case RideStatus.cancelled:
      case RideStatus.unknown:
        return (
          label: raw.isEmpty ? 'Active' : _titleCase(raw),
          icon: Icons.check_circle_rounded,
          color: AppColors.brandPrimary,
        );
    }
  }

  /// What the rider booked, as the ride names it.
  static String vehicleName(Map<String, dynamic> ride) {
    final vehicle = _map(ride['vehicleId']);
    return _text(vehicle?['name'] ?? ride['vehicleName'], fallback: 'Vehicle');
  }

  /// The ride illustration for [ride] — bike for a bike, mini for a mini, and
  /// so on — or null when nothing about it matches the artwork we ship.
  ///
  /// The name decides first. When it matches nothing, the vehicle type does,
  /// read off the ride or, when `vehicleId` came back unpopulated, the
  /// catalogue cached from the home payload.
  static String? vehicleAsset(Map<String, dynamic> ride) {
    final vehicle = _map(ride['vehicleId']);
    final name = _text(vehicle?['name'] ?? ride['vehicleName']);
    var type = _text(vehicle?['vehicleType'] ?? ride['vehicleType']);
    var capacity = _num(vehicle?['capacity']).toInt();

    if (type.isEmpty || capacity <= 0) {
      final ref = vehicle != null
          ? _text(vehicle['_id'] ?? vehicle['id'])
          : _text(ride['vehicleId']);
      final cached = VehicleCatalog.byId(ref) ?? VehicleCatalog.byName(name);
      if (cached != null) {
        if (type.isEmpty) type = cached.vehicleType;
        if (capacity <= 0) capacity = cached.capacity;
      }
    }

    return vehicleImageAssetFor(name: name, type: type, capacity: capacity) ??
        (_text(ride['category']).toUpperCase() == 'PARCEL'
            ? 'assets/rides/parcel.png'
            : null);
  }

  // ── The sheet ───────────────────────────────────────────────────────────────

  /// Explains that [ride] has to finish first, and offers a way to it.
  static Future<void> showBlockedSheet(
    BuildContext context,
    Map<String, dynamic> ride,
  ) {
    HapticFeedback.mediumImpact();
    return showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      backgroundColor: context.screenSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => _BlockedSheet(
        ride: ride,
        onTrack: () {
          Navigator.pop(sheetContext);
          openRide(context, ride);
        },
      ),
    );
  }

  // ── Wire helpers ────────────────────────────────────────────────────────────

  static Map<String, dynamic>? _map(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  static num _num(dynamic value) {
    if (value is num) return value;
    return num.tryParse(value?.toString() ?? '') ?? 0;
  }

  static String _text(dynamic value, {String fallback = ''}) {
    if (value is Map) return fallback;
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? fallback : text;
  }

  static String _placeAddress(dynamic place, String fallback) =>
      _text(_map(place)?['address'], fallback: fallback);

  /// GeoJSON order: index 0 is longitude, 1 is latitude.
  static double _coordinate(dynamic place, int index) {
    final coordinates = _map(_map(place)?['location'])?['coordinates'];
    if (coordinates is List && coordinates.length > index) {
      return _num(coordinates[index]).toDouble();
    }
    return 0.0;
  }

  /// "IN_TRANSIT" → "In Transit".
  static String _titleCase(String value) => value
      .split(RegExp(r'[\s_]+'))
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
      .join(' ');
}

class _BlockedSheet extends StatelessWidget {
  final Map<String, dynamic> ride;
  final VoidCallback onTrack;

  const _BlockedSheet({required this.ride, required this.onTrack});

  @override
  Widget build(BuildContext context) {
    final phase = ActiveRideGuard.phaseOf(ride);
    final asset = ActiveRideGuard.vehicleAsset(ride);
    final vehicle = ActiveRideGuard.vehicleName(ride);
    final drop = ActiveRideGuard._placeAddress(ride['drop'], '');

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: context.screenBorder,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Center(
            child: Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                color: context.soft(AppColors.amber, lightAlpha: .14),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.route_rounded,
                color: AppColors.amber,
                size: 30,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            "You're already on a trip",
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.3,
              color: context.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Finish or cancel your current ride before booking another one.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: context.textMuted,
            ),
          ),
          const SizedBox(height: 18),
          // The ride in question, so the rider knows which one is holding
          // things up.
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: context.screenBackground,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: context.screenBorder),
            ),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: context.soft(phase.color, lightAlpha: .08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: asset == null
                      ? Icon(Icons.directions_car_rounded,
                          color: phase.color, size: 24)
                      : Image.asset(
                          asset,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) => Icon(
                            Icons.directions_car_rounded,
                            color: phase.color,
                            size: 24,
                          ),
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        vehicle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: context.textPrimary,
                        ),
                      ),
                      if (drop.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          'To ${drop.split(',').first.trim()}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: context.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: context.soft(phase.color, lightAlpha: .10),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(phase.icon, color: phase.color, size: 12),
                      const SizedBox(width: 4),
                      Text(
                        phase.label,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: phase.color,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            height: 52,
            child: FilledButton.icon(
              onPressed: onTrack,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.brandPrimary,
                foregroundColor: AppColors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: const Icon(Icons.my_location_rounded, size: 19),
              label: const Text(
                'Go to current ride',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
              ),
            ),
          ),
          const SizedBox(height: 6),
          TextButton(
            onPressed: () => Navigator.pop(context),
            style: TextButton.styleFrom(
              foregroundColor: context.textMuted,
              minimumSize: const Size.fromHeight(44),
            ),
            child: const Text(
              'Not now',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
