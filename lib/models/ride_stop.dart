/// One point on a city ride — a pickup, or the drop.
///
/// The fare estimate and ride creation take these as GeoJSON, which puts
/// longitude first: the reverse of the lat/lng order used everywhere else in
/// the app. Build the JSON through the methods here rather than by hand.
class RideStop {
  final double lat;
  final double lng;

  /// What the rider picked or typed — sent along so the backend (and later
  /// the driver) can show the stop by name.
  final String address;

  const RideStop({
    required this.lat,
    required this.lng,
    required this.address,
  });

  /// One entry of a ride's `pickupPoints` / `dropPoints`, as the backend
  /// returns it: GeoJSON `coordinates` ([lng, lat]) on rides booked from this
  /// app, or `lat` / `lng` on points written by other flows. Null when neither
  /// gives a usable position.
  static RideStop? fromJson(Object? json) {
    if (json is! Map) return null;

    double? lat;
    double? lng;
    final coords = json['coordinates'];
    if (coords is List &&
        coords.length >= 2 &&
        coords[0] is num &&
        coords[1] is num) {
      lng = (coords[0] as num).toDouble();
      lat = (coords[1] as num).toDouble();
    } else if (json['lat'] is num && json['lng'] is num) {
      lat = (json['lat'] as num).toDouble();
      lng = (json['lng'] as num).toDouble();
    }

    if (lat == null || lng == null || (lat == 0 && lng == 0)) return null;
    return RideStop(
      lat: lat,
      lng: lng,
      address: json['address']?.toString().trim() ?? '',
    );
  }

  /// Every usable point of a `pickupPoints` / `dropPoints` list, in order.
  static List<RideStop> listFrom(Object? json) {
    if (json is! List) return const [];
    return json.map(RideStop.fromJson).whereType<RideStop>().toList();
  }

  /// `{type: Point, coordinates: [lng, lat], address}` — the shape of
  /// `pickup` and `drop`.
  Map<String, dynamic> toGeoPoint() => {
        'type': 'Point',
        'coordinates': [lng, lat],
        'address': address,
      };

  /// `{coordinates: [lng, lat], address}` — one entry of `pickupPoints`.
  Map<String, dynamic> toPickupPoint() => {
        'coordinates': [lng, lat],
        'address': address,
      };
}
