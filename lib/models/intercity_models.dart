import 'package:flutter/material.dart';

/// Legs a round trip is charged for. The fare estimate is quoted one way, so a
/// return booking pays for the outbound and the inbound leg.
const int kRoundTripLegs = 2;

/// How far ahead an intercity trip can be scheduled.
const int kIntercityPickupDaysAhead = 30;

/// How far ahead the return leg of a round trip can be scheduled, counted from
/// the day the trip departs.
const int kIntercityReturnDaysAhead = 30;

/// Shortest notice the backend accepts on a scheduled pickup. "Leave now"
/// bookings bypass this — they dispatch immediately.
const Duration kIntercityMinLeadTime = Duration(minutes: 30);

/// Shortest gap between departure and the return leg of a round trip.
const Duration kIntercityMinReturnGap = Duration(hours: 2);

/// Longest single leg an intercity trip may cover, in kilometres. A round trip
/// therefore covers up to twice this — see [kIntercityMaxRoundTripKm].
const double kIntercityMaxOneWayKm = 750;

/// Longest total distance a round trip may cover, both legs added together.
const double kIntercityMaxRoundTripKm = kIntercityMaxOneWayKm * kRoundTripLegs;

/// Distance limit for [tripType], counting every leg it covers.
double intercityMaxKmFor(IntercityTripType tripType) =>
    tripType.isRoundTrip ? kIntercityMaxRoundTripKm : kIntercityMaxOneWayKm;

// ══════════════════════════════════════════════════════════════════════════════
//  TRIP TYPE
// ══════════════════════════════════════════════════════════════════════════════

/// Trip types `/api/rides/intercity/book` accepts.
class IntercityTripType {
  final String value;
  final String label;

  const IntercityTripType(this.value, this.label);

  static const oneWay = IntercityTripType('ONE_WAY', 'One way');
  static const roundTrip = IntercityTripType('ROUND_TRIP', 'Round trip');

  static const all = [oneWay, roundTrip];

  bool get isRoundTrip => value == roundTrip.value;
}

// ══════════════════════════════════════════════════════════════════════════════
//  POINT
// ══════════════════════════════════════════════════════════════════════════════

/// One end of an intercity trip — where the rider is picked up or dropped, and
/// the serviced city that point falls in.
class IntercityPoint {
  final double lat;
  final double lng;

  /// Formatted address from Places / reverse geocoding, e.g.
  /// "Hitec City, Hyderabad, Telangana".
  final String address;

  /// Serviced city this point falls in, resolved by reverse geocoding. Empty
  /// until the lookup runs, or when the point is outside every serviced city.
  final String cityId;

  /// Display name of the city, e.g. "Hyderabad". This is what the booking
  /// endpoint wants for `pickupCity` / `dropCity`.
  final String cityName;

  const IntercityPoint({
    required this.lat,
    required this.lng,
    required this.address,
    this.cityId = '',
    this.cityName = '',
  });

  /// True once a city name is known. The booking endpoint addresses a trip by
  /// city NAME, so that — not the serviced-city id — is what makes a point
  /// usable; `cityId` can still be empty when the serviced-city list itself
  /// was unavailable.
  bool get hasCity => cityName.isNotEmpty;

  /// Short label for the route header — the city when known, else the first
  /// segment of the address.
  String get shortLabel {
    if (cityName.isNotEmpty) return cityName;
    final head = address.split(',').first.trim();
    return head.isEmpty ? address : head;
  }

  IntercityPoint copyWith({
    double? lat,
    double? lng,
    String? address,
    String? cityId,
    String? cityName,
  }) {
    return IntercityPoint(
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      address: address ?? this.address,
      cityId: cityId ?? this.cityId,
      cityName: cityName ?? this.cityName,
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  SCHEDULE
// ══════════════════════════════════════════════════════════════════════════════

// ── Date / time formatting, shared by every intercity screen ────────────────

const _kWeekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _kMonths = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

bool isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// "Fri, 29 Aug".
String intercityDateLabel(DateTime d) =>
    '${_kWeekdays[d.weekday - 1]}, ${d.day} ${_kMonths[d.month - 1]}';

/// "6:30 PM".
String intercityTimeLabel(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  final ampm = d.hour >= 12 ? 'PM' : 'AM';
  return '$h:$m $ampm';
}

/// "Today, 6:30 PM" / "Tomorrow, 8:00 AM" / "Fri, 29 Aug, 8:00 PM".
String intercityDateTimeLabel(DateTime dt) {
  final now = DateTime.now();
  final label = isSameDay(dt, now)
      ? 'Today'
      : isSameDay(dt, now.add(const Duration(days: 1)))
          ? 'Tomorrow'
          : intercityDateLabel(dt);
  return '$label, ${intercityTimeLabel(dt)}';
}

/// When a trip departs: right now, or a specific future time.
class IntercitySchedule {
  final bool isNow;
  final DateTime? dateTime;

  const IntercitySchedule.now()
      : isNow = true,
        dateTime = null;

  const IntercitySchedule.at(DateTime dt)
      : isNow = false,
        dateTime = dt;

  /// The moment to send to the backend. "Leave now" resolves at call time, so
  /// the booking carries the instant it was actually made.
  DateTime resolve() => isNow ? DateTime.now() : dateTime!;
}

// ══════════════════════════════════════════════════════════════════════════════
//  TRIP
// ══════════════════════════════════════════════════════════════════════════════

/// Everything the planner screen collected, handed to the fare + booking screen.
class IntercityTrip {
  final IntercityPoint pickup;
  final IntercityPoint drop;
  final IntercityTripType tripType;
  final IntercitySchedule schedule;

  /// Return leg. Always set for a round trip, always null for a one way.
  final DateTime? returnAt;

  const IntercityTrip({
    required this.pickup,
    required this.drop,
    required this.tripType,
    required this.schedule,
    this.returnAt,
  });

  bool get isRoundTrip => tripType.isRoundTrip;

  /// A "leave now" one way is the only shape the instant-dispatch endpoint
  /// (`/api/rides/create`) can express — everything else carries a schedule or
  /// a return leg and goes through `/api/rides/intercity/book`.
  bool get isInstant => schedule.isNow && !isRoundTrip;
}

// ══════════════════════════════════════════════════════════════════════════════
//  VEHICLE OPTION
// ══════════════════════════════════════════════════════════════════════════════

/// One vehicle option returned by /api/fare/estimate for this route.
class IntercityVehicle {
  final String vehicleId;
  final String vehicleName;
  final int capacity;

  /// One-way fare. Use [fareFor] for what the booking actually costs.
  final int estimatedFare;
  final String currency;
  final double surgeMultiplier;

  const IntercityVehicle({
    required this.vehicleId,
    required this.vehicleName,
    required this.capacity,
    required this.estimatedFare,
    required this.currency,
    required this.surgeMultiplier,
  });

  factory IntercityVehicle.fromJson(Map<String, dynamic> json) {
    final breakup = json['priceBreakup'] as Map<String, dynamic>? ?? {};
    return IntercityVehicle(
      vehicleId: json['vehicleId']?.toString() ?? '',
      vehicleName: json['vehicleName']?.toString() ?? 'Ride',
      capacity: (json['capacity'] as num?)?.toInt() ?? 4,
      estimatedFare: (json['estimatedFare'] as num?)?.toInt() ?? 0,
      currency: json['currency']?.toString() ?? 'INR',
      surgeMultiplier: (breakup['surgeMultiplier'] as num?)?.toDouble() ?? 1.0,
    );
  }

  bool get isSurge => surgeMultiplier > 1.0;

  String get displayName => vehicleName.isEmpty
      ? 'Ride'
      : vehicleName[0].toUpperCase() + vehicleName.substring(1).toLowerCase();

  /// What this option costs for [tripType] — a round trip pays both legs.
  int fareFor(IntercityTripType tripType) =>
      tripType.isRoundTrip ? estimatedFare * kRoundTripLegs : estimatedFare;

  IconData get icon {
    final n = vehicleName.toUpperCase();
    if (n.contains('BIKE') || n.contains('MOTO')) {
      return Icons.two_wheeler_rounded;
    }
    if (n.contains('AUTO')) return Icons.local_taxi_rounded;
    if (n.contains('SUV') || n.contains('XL')) {
      return Icons.airport_shuttle_rounded;
    }
    return Icons.directions_car_rounded;
  }
}
