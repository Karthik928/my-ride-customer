import 'ride_status.dart';

/// What the rider sends when they share a ride: the message, the web link for
/// people without the app, and the app link for people with it.
class ShareTripDetails {
  /// Web page that tracks the ride live, for anyone.
  final String shareUrl;

  /// `myride://track-trip?...` — opens the ride in the app, if installed.
  final String deepLink;

  /// The ready-written message, link included.
  final String text;

  final SharedTripSummary ride;

  const ShareTripDetails({
    required this.shareUrl,
    required this.deepLink,
    required this.text,
    required this.ride,
  });

  factory ShareTripDetails.fromJson(Map<String, dynamic> json) {
    final shareUrl = json['shareUrl']?.toString().trim() ?? '';
    final text = json['text']?.toString().trim() ?? '';
    return ShareTripDetails(
      shareUrl: shareUrl,
      deepLink: json['deepLink']?.toString().trim() ?? '',
      // The link is the whole point of the message; never send one without it.
      text: text.isEmpty
          ? 'Track my MyRide trip: $shareUrl'
          : (shareUrl.isEmpty || text.contains(shareUrl)
              ? text
              : '$text\n$shareUrl'),
      ride: SharedTripSummary.fromJson(_map(json['ride'])),
    );
  }

  /// The same details with a local link moved onto [publicBase].
  ///
  /// The backend builds share links from the address it believes it has. On a
  /// development server that is `localhost` — a link nobody else can open.
  /// [publicBase] is the address the app itself reaches the backend on, so a
  /// link moved there works for whoever it is sent to. A link that is already
  /// on a real address is left exactly as the backend sent it.
  ShareTripDetails onPublicBase(String publicBase) {
    final fixed = rebaseLocalUrl(shareUrl, publicBase);
    if (fixed == shareUrl) return this;

    // The message carries the link too — and the backend may have written its
    // local address in more than one place.
    final localRoot = Uri.parse(shareUrl).origin;
    return ShareTripDetails(
      shareUrl: fixed,
      deepLink: deepLink,
      text: text.replaceAll(localRoot, _root(publicBase)),
      ride: ride,
    );
  }

  /// [url] moved onto [publicBase] when it points at a local or private
  /// address; unchanged otherwise.
  static String rebaseLocalUrl(String url, String publicBase) {
    final uri = Uri.tryParse(url);
    final base = Uri.tryParse(publicBase.trim());
    if (uri == null || base == null || !base.hasAuthority) return url;
    if (!(uri.scheme == 'http' || uri.scheme == 'https')) return url;
    if (!_isLocalHost(uri.host)) return url;

    return '${_root(publicBase)}${uri.path}'
        '${uri.hasQuery ? '?${uri.query}' : ''}'
        '${uri.hasFragment ? '#${uri.fragment}' : ''}';
  }

  static String _root(String base) =>
      base.trim().replaceFirst(RegExp(r'/+$'), '');

  /// Addresses that only mean something on the backend's own machine or
  /// network.
  static bool _isLocalHost(String host) {
    final h = host.toLowerCase();
    if (h == 'localhost' ||
        h.endsWith('.localhost') ||
        h.endsWith('.local') ||
        h == '0.0.0.0' ||
        h == '::1') {
      return true;
    }
    final octets = h.split('.').map(int.tryParse).toList();
    if (octets.length != 4 || octets.contains(null)) return false;
    final a = octets[0]!, b = octets[1]!;
    return a == 127 ||
        a == 10 ||
        (a == 192 && b == 168) ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 169 && b == 254);
  }
}

/// The ride as the share endpoint describes it — enough for a preview.
class SharedTripSummary {
  final String rideId;
  final String customRideId;
  final RideStatus status;
  final String pickupAddress;
  final String dropAddress;
  final String vehicleName;
  final TripDriver driver;

  const SharedTripSummary({
    this.rideId = '',
    this.customRideId = '',
    this.status = RideStatus.unknown,
    this.pickupAddress = '',
    this.dropAddress = '',
    this.vehicleName = '',
    this.driver = const TripDriver(),
  });

  factory SharedTripSummary.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const SharedTripSummary();
    return SharedTripSummary(
      rideId: json['rideId']?.toString() ?? '',
      customRideId: json['customRideId']?.toString() ?? '',
      status: RideStatus.parse(json['status']?.toString()),
      pickupAddress: _map(json['pickup'])?['address']?.toString().trim() ?? '',
      dropAddress: _map(json['drop'])?['address']?.toString().trim() ?? '',
      vehicleName: _map(json['vehicle'])?['name']?.toString().trim() ?? '',
      driver: TripDriver.fromJson(_map(json['driver'])),
    );
  }
}

/// A shared ride, as the person following it sees it — from the public
/// endpoint, polled for the driver's live position.
class PublicTrip {
  final String rideId;
  final String customRideId;
  final RideStatus status;
  final String passengerName;
  final TripDriver driver;
  final TripStop pickup;
  final TripStop drop;

  const PublicTrip({
    required this.rideId,
    required this.customRideId,
    required this.status,
    required this.passengerName,
    required this.driver,
    required this.pickup,
    required this.drop,
  });

  factory PublicTrip.fromJson(Map<String, dynamic> json) {
    return PublicTrip(
      rideId: json['rideId']?.toString() ?? '',
      customRideId: json['customRideId']?.toString() ?? '',
      status: RideStatus.parse(json['status']?.toString()),
      passengerName:
          _map(json['passenger'])?['name']?.toString().trim() ?? '',
      driver: TripDriver.fromJson(_map(json['driver'])),
      pickup: TripStop.fromJson(_map(json['pickup'])),
      drop: TripStop.fromJson(_map(json['drop'])),
    );
  }

  /// The rider is aboard and the car is heading for the drop.
  bool get isUnderway => status.isUnderway;

  bool get isOver => status.isTerminal;
}

class TripDriver {
  final String name;
  final String phone;
  final String vehicleNumber;
  final String vehicleModel;

  /// 0 when the endpoint gave none.
  final double rating;

  /// Null until the driver's phone has reported a position.
  final TripLiveLocation? liveLocation;

  const TripDriver({
    this.name = '',
    this.phone = '',
    this.vehicleNumber = '',
    this.vehicleModel = '',
    this.rating = 0,
    this.liveLocation,
  });

  factory TripDriver.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const TripDriver();
    return TripDriver(
      name: json['name']?.toString().trim() ?? '',
      phone: json['phone']?.toString().trim() ?? '',
      vehicleNumber: json['vehicleNumber']?.toString().trim() ?? '',
      vehicleModel: json['vehicleModel']?.toString().trim() ?? '',
      rating: _double(json['rating']) ?? 0,
      liveLocation: TripLiveLocation.fromJson(_map(json['liveLocation'])),
    );
  }

  bool get hasRating => rating > 0;
}

class TripLiveLocation {
  final double lat;
  final double lng;
  final DateTime? updatedAt;

  const TripLiveLocation({required this.lat, required this.lng, this.updatedAt});

  /// Null unless both coordinates are there.
  static TripLiveLocation? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final lat = _double(json['latitude'] ?? json['lat']);
    final lng = _double(json['longitude'] ?? json['lng']);
    if (lat == null || lng == null) return null;
    return TripLiveLocation(
      lat: lat,
      lng: lng,
      updatedAt: DateTime.tryParse(json['updatedAt']?.toString() ?? ''),
    );
  }
}

class TripStop {
  final String address;
  final double? lat;
  final double? lng;

  const TripStop({this.address = '', this.lat, this.lng});

  factory TripStop.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const TripStop();
    return TripStop(
      address: json['address']?.toString().trim() ?? '',
      lat: _double(json['latitude'] ?? json['lat']),
      lng: _double(json['longitude'] ?? json['lng']),
    );
  }

  bool get hasPosition => lat != null && lng != null;
}

/// A `myride://track-trip?rideId=…&customRideId=…` link, read.
class SharedTripLink {
  final String rideId;
  final String customRideId;

  const SharedTripLink({required this.rideId, this.customRideId = ''});

  /// Null for anything that is not a track-trip link with a ride id.
  static SharedTripLink? parse(Uri uri) {
    if (uri.scheme.toLowerCase() != 'myride') return null;
    // Accept the host form the backend sends, and a path form in case a
    // client ever normalises it: myride://track-trip and myride:///track-trip.
    final target = uri.host.isNotEmpty
        ? uri.host
        : uri.pathSegments.firstOrNull ?? '';
    if (target.toLowerCase() != 'track-trip') return null;

    final rideId = uri.queryParameters['rideId']?.trim() ?? '';
    if (rideId.isEmpty) return null;
    return SharedTripLink(
      rideId: rideId,
      customRideId: uri.queryParameters['customRideId']?.trim() ?? '',
    );
  }
}

Map<String, dynamic>? _map(dynamic v) {
  if (v is Map<String, dynamic>) return v;
  if (v is Map) return Map<String, dynamic>.from(v);
  return null;
}

double? _double(dynamic v) {
  if (v is num) return v.toDouble();
  return double.tryParse(v?.toString() ?? '');
}
