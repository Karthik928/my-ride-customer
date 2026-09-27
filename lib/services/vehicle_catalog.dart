import 'package:flutter/foundation.dart';

/// A vehicle the platform offers, as listed by /api/customers/home.
class CatalogVehicle {
  final String id;
  final String name;

  /// TWO_WHEELER / THREE_WHEELER / FOUR_WHEELER.
  final String vehicleType;
  final int capacity;
  final String iconUrl;
  final bool isActive;

  const CatalogVehicle({
    required this.id,
    required this.name,
    required this.vehicleType,
    required this.capacity,
    required this.iconUrl,
    required this.isActive,
  });

  factory CatalogVehicle.fromJson(Map<String, dynamic> json) {
    return CatalogVehicle(
      // `_id` on the old `vehicles` array, `id` on `services`.
      id: (json['_id'] ?? json['id'])?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      vehicleType: json['vehicleType']?.toString() ?? '',
      capacity: (json['capacity'] as num?)?.toInt() ?? 0,
      iconUrl:
          (json['iconUrl'] ?? json['icon'] ?? json['image'])?.toString() ?? '',
      isActive: json['isActive'] != false,
    );
  }
}

/// The vehicle catalogue, cached in memory from the home payload.
///
/// Fare-estimate options carry a `vehicleId` but not always a vehicle type, so
/// this is what lets the fare screen preselect "the bike one" when the rider
/// tapped Bike on home.
class VehicleCatalog {
  VehicleCatalog._();

  static List<CatalogVehicle> _vehicles = const [];

  static List<CatalogVehicle> get vehicles => _vehicles;

  /// Replaces the cache from /api/customers/home — its `vehicles` array, or
  /// the `services` array that replaced it. Ignored when the payload has no
  /// usable entries, so a partial response never wipes a good catalogue.
  static void setFromJson(dynamic raw) {
    if (raw is! List) return;
    final parsed = raw
        .whereType<Map<String, dynamic>>()
        // Parcel and intercity share the services list, but no fare option
        // points at them.
        .where((m) {
          final category = (m['category'] ?? m['serviceType'])?.toString();
          return category == null || category.toUpperCase() == 'CITY';
        })
        .map(CatalogVehicle.fromJson)
        .where((v) => v.id.isNotEmpty)
        .toList();
    if (parsed.isEmpty) return;
    _vehicles = parsed;
    debugPrint('VehicleCatalog: cached ${parsed.length} vehicles');
  }

  static CatalogVehicle? byId(String id) {
    if (id.isEmpty) return null;
    for (final v in _vehicles) {
      if (v.id == id) return v;
    }
    return null;
  }

  static CatalogVehicle? byName(String name) {
    if (name.isEmpty) return null;
    final key = name.trim().toUpperCase();
    for (final v in _vehicles) {
      if (v.name.trim().toUpperCase() == key) return v;
    }
    return null;
  }

  /// Vehicle type for a fare option, matched by id first and name second.
  static String typeFor({String? vehicleId, String? vehicleName}) {
    final byIdMatch = byId(vehicleId ?? '');
    if (byIdMatch != null && byIdMatch.vehicleType.isNotEmpty) {
      return byIdMatch.vehicleType;
    }
    final byNameMatch = byName(vehicleName ?? '');
    return byNameMatch?.vehicleType ?? '';
  }

  /// Seat count for a vehicle, matched by id first and name second. Returns 0
  /// when the catalogue has not been loaded or holds no match — callers that
  /// vary by seat count should treat 0 as "unknown" and fall back.
  static int capacityFor({String? vehicleId, String? vehicleName}) {
    final byIdMatch = byId(vehicleId ?? '');
    if (byIdMatch != null && byIdMatch.capacity > 0) return byIdMatch.capacity;
    return byName(vehicleName ?? '')?.capacity ?? 0;
  }
}
