/// An SOS raised by the rider, as the control centre now sees it.
///
/// There is no customer-side endpoint to read these back, so this is only ever
/// built from the response to the POST that created it — or from the copy
/// SosService keeps of that response, so an alert outlives the sheet closing
/// and the app restarting. [alertId] is the reference the rider quotes on a
/// call.
class SosAlert {
  final String alertId;

  /// The ride this alert belongs to, as this app knows it — the id the request
  /// was sent with, so it always matches the ride being tracked.
  final String rideId;

  final String status;
  final String severity;
  final String message;

  /// Where the backend recorded the rider, or null when the alert went out
  /// without a fix.
  final SosLocation? location;

  final SosWhatsApp whatsApp;

  /// When this device raised it. The response carries no timestamp, so this is
  /// the moment the success came back, and it is what expires the stored copy.
  final DateTime raisedAt;

  const SosAlert({
    required this.alertId,
    required this.rideId,
    required this.status,
    required this.severity,
    required this.message,
    required this.location,
    required this.whatsApp,
    required this.raisedAt,
  });

  /// [rideId] overrides whatever the response echoes back, so the alert is
  /// keyed by the id the app sent rather than by however the backend chose to
  /// spell it.
  factory SosAlert.fromJson(
    Map<String, dynamic> json, {
    String? rideId,
    DateTime? raisedAt,
  }) {
    return SosAlert(
      alertId: json['alertId']?.toString() ?? '',
      rideId: rideId ?? json['rideId']?.toString() ?? '',
      status: json['status']?.toString() ?? '',
      severity: json['severity']?.toString() ?? '',
      message: json['message']?.toString() ?? '',
      location: SosLocation.fromJson(_asMap(json['location'])),
      whatsApp: SosWhatsApp.fromJson(_asMap(json['whatsapp'])),
      raisedAt: raisedAt ??
          DateTime.tryParse(json['raisedAt']?.toString() ?? '') ??
          DateTime.now(),
    );
  }

  /// Only what this app reads back. The WhatsApp message text the backend
  /// returns spells out the rider's and driver's names and numbers, and none of
  /// it is shown after the fact — so it is never written to disk.
  Map<String, dynamic> toJson() => {
        'alertId': alertId,
        'rideId': rideId,
        'status': status,
        'severity': severity,
        'message': message,
        if (location != null) 'location': location!.toJson(),
        'whatsapp': whatsApp.toJson(),
        'raisedAt': raisedAt.toIso8601String(),
      };
}

/// The position an alert was raised from.
class SosLocation {
  final double lat;
  final double lng;
  final String address;

  const SosLocation({
    required this.lat,
    required this.lng,
    this.address = '',
  });

  /// Null unless both coordinates are present — half a position is no use to
  /// someone trying to find the rider.
  static SosLocation? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final lat = _asDouble(json['lat']);
    final lng = _asDouble(json['lng']);
    if (lat == null || lng == null) return null;
    return SosLocation(
      lat: lat,
      lng: lng,
      address: json['address']?.toString().trim() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'lat': lat,
        'lng': lng,
        if (address.isNotEmpty) 'address': address,
      };

  /// "17.44850, 78.37450" — five places is about a metre.
  String get coordinates =>
      '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}';

  /// The address when there is one, the coordinates otherwise.
  String get label => address.isNotEmpty ? address : coordinates;

  /// Opens in Google Maps on any phone, app installed or not.
  String get mapsUrl => 'https://maps.google.com/?q=$lat,$lng';
}

/// What the backend did about WhatsApp for one alert.
class SosWhatsApp {
  /// At least one message went out.
  final bool sent;

  /// One entry per recipient the backend tried.
  final List<SosDelivery> deliveries;

  const SosWhatsApp({this.sent = false, this.deliveries = const []});

  factory SosWhatsApp.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const SosWhatsApp();
    final raw = json['deliveries'];
    return SosWhatsApp(
      sent: json['sent'] == true,
      deliveries: raw is List
          ? raw
              .map(_asMap)
              .whereType<Map<String, dynamic>>()
              .map(SosDelivery.fromJson)
              .toList()
          : const [],
    );
  }

  Map<String, dynamic> toJson() => {
        'sent': sent,
        'deliveries': deliveries.map((d) => d.toJson()).toList(),
      };

  /// The attempt to reach the rider's own emergency contact, or null when
  /// there was none — no contact saved, or none sent with the alert.
  SosDelivery? get emergencyContact =>
      deliveries.where((d) => d.isEmergencyContact).firstOrNull;
}

/// One WhatsApp message the backend tried to send for an alert.
class SosDelivery {
  static const recipientEmergencyContact = 'CUSTOMER_EMERGENCY_CONTACT';
  static const recipientAdmin = 'ADMIN_WHATSAPP';

  final String recipient;
  final String name;
  final String phone;
  final bool success;

  const SosDelivery({
    required this.recipient,
    this.name = '',
    this.phone = '',
    this.success = false,
  });

  factory SosDelivery.fromJson(Map<String, dynamic> json) {
    return SosDelivery(
      recipient: json['recipient']?.toString().toUpperCase() ?? '',
      name: json['name']?.toString().trim() ?? '',
      phone: json['phone']?.toString().trim() ?? '',
      success: json['success'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'recipient': recipient,
        'name': name,
        'phone': phone,
        'success': success,
      };

  bool get isEmergencyContact => recipient == recipientEmergencyContact;
}

/// Severities the backend's schema accepts. Uppercase is not cosmetic — a
/// lowercase value fails schema validation and comes back as a generic 500.
class SosSeverity {
  SosSeverity._();

  static const low = 'LOW';
  static const medium = 'MEDIUM';
  static const high = 'HIGH';
  static const critical = 'CRITICAL';

  static const all = [low, medium, high, critical];
}

Map<String, dynamic>? _asMap(dynamic v) {
  if (v is Map<String, dynamic>) return v;
  if (v is Map) return Map<String, dynamic>.from(v);
  return null;
}

double? _asDouble(dynamic v) {
  if (v is num) return v.toDouble();
  return double.tryParse(v?.toString() ?? '');
}
