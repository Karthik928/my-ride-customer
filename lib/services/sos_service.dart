import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_response_handler.dart';
import '../core/env.dart';
import '../models/emergency_contact_model.dart';
import '../models/sos_alert_model.dart';
import 'api_service.dart';

/// The backend refused the alert and said why — "An active ride is required to
/// trigger SOS", "Ride not found for this customer", and so on.
///
/// Distinct from the [ApiException] family, which means the request never got
/// an answer at all. The rider needs to be told those apart: one is something
/// they can act on, the other is "try again / just dial 112".
class SosException implements Exception {
  final String message;

  const SosException(this.message);

  @override
  String toString() => message;
}

class SosService {
  SosService._();

  /// The alert raised on this device most recently, or null.
  ///
  /// Anything that shows an "SOS active" state listens here — the tracking
  /// screen's SOS pill, and the sheet itself when it is reopened. Compare
  /// [SosAlert.rideId] against the ride on screen: this outlives the ride it
  /// was raised on.
  static final ValueNotifier<SosAlert?> active = ValueNotifier<SosAlert?>(null);

  /// SharedPreferences key for the last alert raised. One slot, not one per
  /// ride: only the ride in progress can raise an alert, so an older entry is
  /// never needed again once a newer one exists.
  @visibleForTesting
  static const storeKey = 'sos_active_alert';

  /// How long a stored alert still counts as "already raised" for its ride.
  /// Longer than any trip, so a restart mid-ride always finds it; short enough
  /// that nothing lingers for a later ride that happens to share nothing else.
  static const _storeTtl = Duration(hours: 12);

  /// Longer than the reply normally takes, shorter than the shared 20s — the
  /// rider is watching a spinner, and "call 112" is the better answer sooner.
  static const _timeout = Duration(seconds: 15);

  static Future<SosAlert>? _inFlight;
  static String? _inFlightRideId;

  /// The alert already going out for [rideId], if one is. Lets a reopened
  /// sheet show "sending" and wait on the same request instead of offering to
  /// raise a second one.
  static Future<SosAlert>? inFlightFor(String rideId) =>
      _inFlightRideId == rideId ? _inFlight : null;

  /// The alert already raised for [rideId], checked in memory first and then
  /// in the copy kept on disk — so an app restart mid-ride still knows. Null
  /// when this ride has none.
  static Future<SosAlert?> restore(String rideId) async {
    if (rideId.isEmpty) return null;

    final current = active.value;
    if (current != null && current.rideId == rideId) return current;

    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(storeKey);
      if (raw == null) return null;

      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;

      final alert = SosAlert.fromJson(Map<String, dynamic>.from(decoded));
      if (DateTime.now().difference(alert.raisedAt) > _storeTtl) {
        await prefs.remove(storeKey);
        return null;
      }
      if (alert.rideId != rideId) return null;

      // Something may have been raised while the disk was being read.
      active.value ??= alert;
      return active.value;
    } catch (e) {
      if (kDebugMode) debugPrint('SOS restore error: $e');
      return null;
    }
  }

  /// Raises an SOS with the safety team.
  ///
  /// At most one alert per ride: asked again for a ride that already has one,
  /// this hands back that alert, and asked while one is still going out, it
  /// hands back the same request. Every duplicate would be another WhatsApp to
  /// the rider's family.
  ///
  /// [severity] must be one of [SosSeverity] — uppercase. The backend rejects
  /// a lowercase value at the schema level and answers with a generic 500
  /// rather than a readable 400, so it is never built from user input.
  ///
  /// [rideId] should be the ride the rider is actually on; an SOS with no
  /// active ride is refused, and that arrives here as a [SosException].
  ///
  /// Location and the emergency contact are sent only when there is something
  /// to send: an SOS must never be held up waiting for GPS or for the profile.
  static Future<SosAlert> createSosAlert({
    required String token,
    required String rideId,
    String severity = SosSeverity.critical,
    double? lat,
    double? lng,
    String? address,
    String? message,
    EmergencyContact? emergencyContact,
  }) async {
    final existing = active.value;
    if (existing != null && existing.rideId == rideId) return existing;

    final pending = inFlightFor(rideId);
    if (pending != null) return pending;

    final request = _send(
      token: token,
      rideId: rideId,
      severity: severity,
      lat: lat,
      lng: lng,
      address: address,
      message: message,
      emergencyContact: emergencyContact,
    );
    _inFlight = request;
    _inFlightRideId = rideId;

    try {
      return await request;
    } finally {
      if (identical(_inFlight, request)) {
        _inFlight = null;
        _inFlightRideId = null;
      }
    }
  }

  static Future<SosAlert> _send({
    required String token,
    required String rideId,
    required String severity,
    double? lat,
    double? lng,
    String? address,
    String? message,
    EmergencyContact? emergencyContact,
  }) async {
    final contact = emergencyContact ?? const EmergencyContact();

    final body = <String, dynamic>{
      if (rideId.isNotEmpty) "rideId": rideId,
      if (lat != null && lng != null)
        "location": {
          "lat": lat,
          "lng": lng,
          if (address != null && address.isNotEmpty) "address": address,
        },
      if (message != null && message.isNotEmpty) "message": message,
      "severity": severity.toUpperCase(),
      if (contact.phone.isNotEmpty) "emergencyContactPhone": contact.phone,
      if (contact.name.isNotEmpty) "emergencyContactName": contact.name,
      if (contact.relation.isNotEmpty)
        "emergencyContactRelation": contact.relation,
    };

    // Debug-only: this payload carries the rider's live coordinates and
    // address, and debugPrint is not stripped from release builds.
    if (kDebugMode) debugPrint("SOS REQUEST : ${jsonEncode(body)}");

    // Goes through the shared handler so a 401, a timeout and a dead network
    // behave exactly as they do everywhere else in the app.
    final res = await ApiResponseHandler.handle(
      http.post(
        Uri.parse(Env.baseUrl + Env.customerSos),
        headers: ApiService.headers(token: token),
        body: jsonEncode(body),
      ),
      timeout: _timeout,
    );

    // Debug-only — the response echoes the location back.
    if (kDebugMode) debugPrint("SOS RESPONSE : $res");

    // An expired session is swallowed by the handler (it logs the user out and
    // hands back an empty map), so there is nothing left to report here.
    if (res.isEmpty) {
      throw const SosException("Your session has expired.");
    }

    // `data` arrives as a one-element list; getData unwraps it.
    final data = ApiService.getData(res);

    if (!ApiService.ok(res) || data is! Map) {
      throw SosException(
        res["message"]?.toString().trim().isNotEmpty == true
            ? res["message"].toString()
            : "Failed to create SOS alert",
      );
    }

    final alert = SosAlert.fromJson(
      Map<String, dynamic>.from(data),
      rideId: rideId,
      raisedAt: DateTime.now(),
    );

    active.value = alert;
    await _remember(alert);
    return alert;
  }

  /// Best effort. Failing to write this only means a restart mid-ride offers
  /// the SOS button again — never that the alert itself is lost.
  static Future<void> _remember(SosAlert alert) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(storeKey, jsonEncode(alert.toJson()));
    } catch (e) {
      if (kDebugMode) debugPrint('SOS store error: $e');
    }
  }
}
