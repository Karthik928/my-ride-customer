import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:myride/core/api_exception.dart';
import 'package:myride/core/api_response_handler.dart';
import 'package:myride/core/env.dart';
import 'package:myride/models/ride_stop.dart';

class ApiService {
  static Map<String, String> headers({String? token}) {
    return {
      "Content-Type": "application/json",
      "Accept": "application/json",
      if (token != null) "Authorization": "Bearer $token",
    };
  }

  /// Whether a response reports success.
  ///
  /// Endpoints are inconsistent about the flag's name — [ApiResponseHandler]
  /// reads `status` or `success` but hands the body back untouched, so callers
  /// that check only one of them can read a successful response as a failure.
  ///
  /// An empty map is how the handler reports that it swallowed the response and
  /// started a logout, so that is never a success.
  static bool ok(Map<String, dynamic> res) {
    if (res.isEmpty) return false;
    return (res["success"] ?? res["status"]) == true;
  }

  /// Debug builds only: the HTTP status and full reply of a booking call, in
  /// logcat under `[Booking]`, so a failed booking can be told apart as the
  /// app's request or the backend's refusal — the snackbar shows only the
  /// reply's `message`, and a backend's generic "creation failed" hides the
  /// real cause in its other fields. The request goes through the shared
  /// handler, which logs transport and non-JSON failures itself.
  ///
  /// Never in a release build: the reply carries the ride OTP.
  static void _traceBooking(
    String call,
    int? status,
    Map<String, dynamic> response,
  ) {
    if (!kDebugMode) return;
    debugPrint('[Booking] $call → HTTP ${status ?? '?'}');
    // Chunked: logcat drops anything past ~4 KB on a single line, and a ride
    // record runs longer than that.
    final text = jsonEncode(response);
    for (var i = 0; i < text.length; i += 800) {
      final end = i + 800 < text.length ? i + 800 : text.length;
      debugPrint('[Booking] ${text.substring(i, end)}');
    }
  }

  static dynamic getData(dynamic res) {
    if (res["data"] != null && res["data"] is List && res["data"].isNotEmpty) {
      return res["data"][0];
    }
    if (res["data"] != null && res["data"] is Map) {
      return res["data"];
    }
    return null;
  }

  // ============================================================
// Common HTTP Helpers
// ============================================================

  /// One client for the whole app. The top-level `http.get`/`http.post`
  /// helpers open a fresh connection per call and close it again; a shared
  /// client keeps the connection alive between calls, which is what stops a
  /// polled endpoint from re-dialling every 20s on a flaky mobile link.
  static final http.Client _client = http.Client();

  static Future<Map<String, dynamic>> _get({
    required String url,
    String? token,
    Duration? timeout,
    void Function(int statusCode)? onStatus,
  }) {
    return ApiResponseHandler.handle(
      _client.get(
        Uri.parse(url),
        headers: headers(token: token),
      ),
      timeout: timeout,
      onStatus: onStatus,
    );
  }

  static Future<Map<String, dynamic>> _post({
    required String url,
    required Map<String, dynamic> body,
    String? token,
    Duration? timeout,
    void Function(int statusCode)? onStatus,
  }) {
    return ApiResponseHandler.handle(
      _client.post(
        Uri.parse(url),
        headers: headers(token: token),
        body: jsonEncode(body),
      ),
      timeout: timeout,
      onStatus: onStatus,
    );
  }

  static Future<Map<String, dynamic>> _put({
    required String url,
    required Map<String, dynamic> body,
    String? token,
  }) {
    return ApiResponseHandler.handle(
      _client.put(
        Uri.parse(url),
        headers: headers(token: token),
        body: jsonEncode(body),
      ),
    );
  }

  static Future<Map<String, dynamic>> _delete({
    required String url,
    String? token,
  }) {
    return ApiResponseHandler.handle(
      _client.delete(
        Uri.parse(url),
        headers: headers(token: token),
      ),
    );
  }

  /// Ceiling for a whole multipart upload — reading the file off disk, sending
  /// it, and reading the response body back.
  ///
  /// Longer than [ApiResponseHandler.defaultTimeout] because this one carries a
  /// photo. It also covers more ground than the 20s that used to sit on
  /// `send()` alone: the body read afterwards was unbounded, which is the part
  /// that could hang forever. Widened rather than moved, so no upload that
  /// completed before can start timing out now.
  static const _multipartTimeout = Duration(seconds: 30);

  /// A multipart PUT, routed through the shared handler like every other call
  /// in this file.
  ///
  /// The transport work is handed over as a future still *in flight* rather
  /// than awaited here first. That is the whole point: [ApiResponseHandler.handle]
  /// owns the one correct mapping from transport failures onto [ApiException]
  /// — socket errors, client errors and timeouts all become the app's own types
  /// there. The previous shape did the send outside the handler and then passed
  /// it an already-completed `Future.value(response)`, so the handler's catches
  /// could never see a transport failure: a raw `dart:async TimeoutException`,
  /// `SocketException`, `ClientException` or `PathNotFoundException` escaped
  /// untyped, past a `on ApiException { rethrow; }` that was a no-op, and on to
  /// callers that had no way to recognise it.
  static Future<Map<String, dynamic>> _multipart({
    required String url,
    required String token,
    required Map<String, String> fields,
    String? fileField,
    String? filePath,
  }) {
    return ApiResponseHandler.handle(
      _sendMultipart(
        url: url,
        token: token,
        fields: fields,
        fileField: fileField,
        filePath: filePath,
      ),
      timeout: _multipartTimeout,
    );
  }

  /// Builds and sends the multipart request. Every failure in here is left to
  /// propagate — [_multipart] hands this future to the shared handler, which is
  /// what turns each one into the right [ApiException].
  static Future<http.Response> _sendMultipart({
    required String url,
    required String token,
    required Map<String, String> fields,
    String? fileField,
    String? filePath,
  }) async {
    final request = http.MultipartRequest(
      "PUT",
      Uri.parse(url),
    );

    request.headers.addAll({
      "Accept": "application/json",
      "Authorization": "Bearer $token",
    });

    request.fields.addAll(fields);

    if (filePath != null && filePath.isNotEmpty && fileField != null) {
      // Throws PathNotFoundException when the picked file is gone by the time
      // we read it — a real case, since the gallery can hand back a path to a
      // cache entry the OS then reclaims.
      request.files.add(
        await http.MultipartFile.fromPath(
          fileField,
          filePath,
        ),
      );
    }

    final streamed = await request.send();
    return http.Response.fromStream(streamed);
  }

  static Future<Map<String, dynamic>> sendOtp(String phone) async {
    final data = await _post(
      url: Env.baseUrl + Env.sendOtp,
      body: {
        "phone": phone,
      },
    );

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": getData(data),
    };
  }

  /// [fcmToken] is this device's push token. Omitted when null or empty, so a
  /// device without one sends exactly the body it always has.
  static Future<Map<String, dynamic>> verifyOtp({
    required String phone,
    required String otp,
    String? fcmToken,
  }) async {
    final data = await _post(
      url: Env.baseUrl + Env.verifyOtp,
      body: {
        "phone": phone,
        "otp": otp,
        if (fcmToken != null && fcmToken.isNotEmpty) "fcmToken": fcmToken,
      },
    );

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": getData(data),
    };
  }

  /// Everything the home screen needs in one call: customer, wallet, active
  /// ride, saved addresses, recent searches and the services list.
  ///
  /// `data` is a single-element list, so [getData] unwraps it to the object.
  /// [timeout] is short by default because home polls this on a 20s timer.
  static Future<Map<String, dynamic>> customerHome(
    String token, {
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final data = await _get(
      url: Env.baseUrl + Env.customerHome,
      token: token,
      timeout: timeout,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": getData(data),
    };
  }

  static Future<Map<String, dynamic>> getProfile(String token) async {
    final data = await _get(
      url: Env.baseUrl + Env.getprofile,
      token: token,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "data": getData(data),
    };
  }

  /// [gender] is MALE / FEMALE / OTHER. Omitted when null, so a caller that
  /// does not collect it sends exactly the form it always has.
  ///
  /// [ridePreference] is FEMALE_ONLY or ANY (see [RidePreference]). Omitted
  /// when null — the update is partial, so the saved preference stands.
  static Future<Map<String, dynamic>> updateProfile({
    required String token,
    required String name,
    required String email,
    String? gender,
    String? ridePreference,
    String? imagePath,
  }) async {
    final data = await _multipart(
      url: Env.baseUrl + Env.updateprofile,
      token: token,
      fields: {
        "name": name,
        "email": email,
        if (gender != null && gender.isNotEmpty) "gender": gender,
        if (ridePreference != null && ridePreference.isNotEmpty)
          "ridePreference": ridePreference,
      },
      fileField: "profileImage",
      filePath: imagePath,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": getData(data),
    };
  }

  /// [category] is one of CITY, INTERCITY, PARCEL, RENTAL. Omitted for the
  /// plain ride flow, which lets the backend apply its default.
  static Future<Map<String, dynamic>> estimateFare({
    required String token,
    required double pickupLat,
    required double pickupLng,
    required double dropLat,
    required double dropLng,
    String? category,
  }) async {
    final data = await _post(
      url: Env.baseUrl + Env.fareEstimation,
      token: token,
      body: {
        if (category != null) "category": category,
        "pickup": {
          "lat": pickupLat,
          "lng": pickupLng,
        },
        "drop": {
          "lat": dropLat,
          "lng": dropLng,
        }
      },
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return fareEstimateResult(data);
  }

  /// Fare estimate for a CITY ride, on the same route as [estimateFare].
  ///
  /// [pickups] are in the order the driver collects them: one, or two when
  /// the rider added a second pickup. Every point goes as GeoJSON with its
  /// address, and `pickup` repeats the first entry of `pickupPoints`.
  static Future<Map<String, dynamic>> estimateCityFare({
    required String token,
    required List<RideStop> pickups,
    required RideStop drop,
  }) async {
    final data = await _post(
      url: Env.baseUrl + Env.fareEstimation,
      token: token,
      body: {
        "pickup": pickups.first.toGeoPoint(),
        "pickupPoints": [for (final p in pickups) p.toPickupPoint()],
        "drop": drop.toGeoPoint(),
        "category": "CITY",
      },
    );

    // Empty means the shared handler started a logout — see [estimateFare].
    if (data.isEmpty) return const <String, dynamic>{};

    return fareEstimateResult(data);
  }

  /// What [estimateFare] and [estimateCityFare] hand back: the vehicle list as
  /// `data`, with the trip's `distance` (km) and `duration` (minutes) beside
  /// it — for two pickups, measured through both of them.
  static Map<String, dynamic> fareEstimateResult(Map<String, dynamic> data) {
    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "city": data["city"],
      "cityId": data["cityId"],
      "category": data["category"],
      "tripType": data["tripType"],
      "distance": data["distance"],
      "duration": data["duration"],
      // Wallet balance the backend priced this estimate against. Each entry in
      // `data` carries its own `walletInfo` (how much of that fare the wallet
      // covers); this is the account-level balance behind all of them.
      "customerWalletBalance": data["customerWalletBalance"],
      "subscription": data["subscription"],
      // How long the backend honours these fares, counted from receipt.
      "validForSeconds": data["validForSeconds"],
      "data": data["data"] ?? [],
    };
  }

  /// Creates a ride of any [category] (CITY, INTERCITY, PARCEL, RENTAL).
  ///
  /// The extra fields are what a PARCEL booking adds on top of a plain ride:
  /// [cityId] and [category] name the tariff, [pickupPoints] / [dropPoints]
  /// carry the human-readable addresses, and [parcelDetails] carries the
  /// receiver and package information. All are omitted when null, so the plain
  /// ride flow sends exactly the body it always has.
  ///
  /// A CITY ride also sends [pickupPoints]: every pickup in the order the
  /// driver collects them, as [RideStop.toPickupPoint] — the same list its
  /// fare was estimated on.
  ///
  /// [tripType] (ONE_WAY / ROUND_TRIP) is what an INTERCITY ride adds. Only a
  /// "leave now" one way can be created here — anything scheduled, or with a
  /// return leg, must go through [bookIntercityRide] instead.
  ///
  /// [paymentMethod] is CASH / ONLINE / WALLET. [secondaryPaymentMethod] is
  /// only sent alongside WALLET, and only when the balance does not cover the
  /// whole fare: it names how the rider settles the rest (CASH or ONLINE), and
  /// the backend answers with `paymentMethod: PARTIAL_WALLET` plus the
  /// `walletAmountDeducted` / `remainingAmountToPay` split.
  static Future<Map<String, dynamic>> createRide({
    required String token,
    required String vehicleId,
    required double pickupLat,
    required double pickupLng,
    required double dropLat,
    required double dropLng,
    required String paymentMethod,
    String? secondaryPaymentMethod,
    String? category,
    String? cityId,
    String? tripType,
    List<Map<String, dynamic>>? pickupPoints,
    List<Map<String, dynamic>>? dropPoints,
    Map<String, dynamic>? parcelDetails,
  }) async {
    int? status;
    final data = await _post(
      url: Env.baseUrl + Env.createRide,
      token: token,
      onStatus: (code) => status = code,
      body: {
        if (category != null) "category": category,
        if (cityId != null) "cityId": cityId,
        "vehicleId": vehicleId,
        if (tripType != null) "tripType": tripType,
        "paymentMethod": paymentMethod,
        if (secondaryPaymentMethod != null)
          "secondaryPaymentMethod": secondaryPaymentMethod,
        "pickup": {
          "lat": pickupLat,
          "lng": pickupLng,
        },
        "drop": {
          "lat": dropLat,
          "lng": dropLng,
        },
        if (pickupPoints != null) "pickupPoints": pickupPoints,
        if (dropPoints != null) "dropPoints": dropPoints,
        if (parcelDetails != null) "parcelDetails": parcelDetails,
      },
    );
    _traceBooking('createRide', status, data);

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": getData(data),
    };
  }

  /// Books an intercity trip on the dedicated endpoint, which is the only one
  /// that carries a schedule and a return leg.
  ///
  /// [scheduledPickupTime] is when the rider wants to leave — pass the current
  /// time for a "leave now" booking. [returnDate] is required for a ROUND_TRIP
  /// and must be null for a ONE_WAY. [estimatedFare] is the total for the whole
  /// booking: both legs of a round trip, not one.
  static Future<Map<String, dynamic>> bookIntercityRide({
    required String token,
    required String pickupCity,
    required String dropCity,
    required String pickupAddress,
    required String dropAddress,
    required double pickupLat,
    required double pickupLng,
    required double dropLat,
    required double dropLng,
    required String tripType,
    required DateTime scheduledPickupTime,
    required String vehicleId,
    required num estimatedFare,
    required String paymentMethod,
    DateTime? returnDate,
  }) async {
    int? status;
    final data = await _post(
      url: Env.baseUrl + Env.bookIntercityRide,
      token: token,
      onStatus: (code) => status = code,
      body: {
        "pickupCity": pickupCity,
        "dropCity": dropCity,
        "pickupAddress": pickupAddress,
        "dropAddress": dropAddress,
        // GeoJSON order — longitude first, then latitude.
        "pickupCoordinates": [pickupLng, pickupLat],
        "dropCoordinates": [dropLng, dropLat],
        "tripType": tripType,
        "scheduledPickupTime": scheduledPickupTime.toUtc().toIso8601String(),
        if (returnDate != null)
          "returnDate": returnDate.toUtc().toIso8601String(),
        "vehicleId": vehicleId,
        "estimatedFare": estimatedFare,
        "paymentMethod": paymentMethod,
      },
    );
    _traceBooking('bookIntercityRide', status, data);

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": getData(data),
    };
  }

  /// Adds a tip to a ride that is still being matched, sweetening it for
  /// drivers. [tipAmount] is the amount being added now; the backend answers
  /// with the ride's resulting `tipAmount` and `estimatedFare`, which are the
  /// figures to display — never the locally added amount.
  static Future<Map<String, dynamic>> addTip({
    required String token,
    required String rideId,
    required num tipAmount,
  }) async {
    final data = await _post(
      url: Env.baseUrl + Env.addTip,
      token: token,
      body: {
        "rideId": rideId,
        "tipAmount": tipAmount,
      },
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      // `data` arrives as a single-element list — getData unwraps it.
      "data": getData(data),
    };
  }

  static Future<Map<String, dynamic>> cancelRide({
    required String token,
    required String rideId,
    required String reason,
  }) async {
    return await _post(
      url: Env.baseUrl + Env.cancelRide,
      token: token,
      body: {
        "rideId": rideId,
        "reason": reason,
      },
    );
  }

  /// Every city the platform knows about, serviceable or not. The endpoint
  /// paginates at 10 by default, so ask for a page big enough to hold them all.
  static Future<Map<String, dynamic>> getCities(String token) async {
    final data = await _get(
      url: '${Env.baseUrl}${Env.getCities}?page=1&limit=100',
      token: token,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": data["data"] is List ? data["data"] : const [],
    };
  }

  /// [timeout] should be shorter than the caller's polling interval allows for,
  /// so a slow response cannot leave attempts stacking up on a flaky link.
  static Future<Map<String, dynamic>> activeRide(
    String token, {
    Duration? timeout,
  }) async {
    final data = await _get(
      url: Env.baseUrl + Env.activeRide,
      token: token,
      timeout: timeout,
    );

    // The endpoint answers with a list — `[]` when there is no active ride, and
    // possibly more than one entry. Pass it through as a list instead of
    // collapsing it to the first element, so callers can tell "none" from
    // "request failed" and never silently drop a second active ride.
    final raw = data["data"];

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? data["status"] ?? false,
      "message": data["message"]?.toString(),
      "data": raw is List
          ? raw
          : raw == null
              ? const []
              : [raw],
    };
  }

  static Future<Map<String, dynamic>> rideHistory(String token) async {
    final data = await _get(
      url: Env.baseUrl + Env.rideHistory,
      token: token,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "data": data["data"] ?? [],
    };
  }

  static Future<Map<String, dynamic>> rideDetails({
    required String token,
    required String rideId,
  }) async {
    final data = await _get(
      url: Env.baseUrl + Env.rideDetails + rideId,
      token: token,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "data": getData(data),
    };
  }

  static Future<Map<String, dynamic>> driverProfile({
    required String token,
    required String driverId,
  }) async {
    final data = await _get(
      url: Env.baseUrl + Env.driverProfile + driverId,
      token: token,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "data": getData(data),
    };
  }

  // POST /api/ratings
  static Future<Map<String, dynamic>> submitRating({
    required String token,
    required String rideId,
    required int rating,
    required String review,
  }) async {
    return await _post(
      url: Env.baseUrl + Env.createRatings,
      token: token,
      body: {
        "rideId": rideId,
        "rating": rating,
        "review": review,
      },
    );
  }

  static Future<Map<String, dynamic>> myRatings(
    String token,
  ) async {
    return await _get(
      url: Env.baseUrl + Env.myRatings,
      token: token,
    );
  }

// NEW
  static Future<Map<String, dynamic>> getRecentSearches(
    String token,
  ) async {
    final data = await _get(
      url: Env.baseUrl + Env.getRecentSearches,
      token: token,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "data": data["data"] ?? [],
    };
  }

  static Future<Map<String, dynamic>> getSavedAddresses(
    String token,
  ) async {
    final data = await _get(
      url: Env.baseUrl + Env.getSavedAddresses,
      token: token,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": data["data"] ?? [],
    };
  }

  static Future<Map<String, dynamic>> addSavedAddress({
    required String token,
    required String label,
    required String name,
    required String address,
    required double latitude,
    required double longitude,
    bool isDefault = false,
  }) async {
    final data = await _post(
      url: Env.baseUrl + Env.addSavedAddress,
      token: token,
      body: {
        "label": label,
        "name": name,
        "address": address,
        "latitude": latitude,
        "longitude": longitude,
        "isDefault": isDefault,
      },
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": getData(data),
    };
  }

  static Future<Map<String, dynamic>> updateSavedAddress({
    required String token,
    required String addressId,
    String? label,
    String? name,
    String? address,
    double? latitude,
    double? longitude,
    bool? isDefault,
  }) async {
    final body = <String, dynamic>{};

    if (label != null) body["label"] = label;
    if (name != null) body["name"] = name;
    if (address != null) body["address"] = address;
    if (latitude != null) body["latitude"] = latitude;
    if (longitude != null) body["longitude"] = longitude;
    if (isDefault != null) body["isDefault"] = isDefault;

    final data = await _put(
      url: Env.baseUrl + Env.updateSavedAddress + addressId,
      token: token,
      body: body,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": getData(data),
    };
  }

  static Future<Map<String, dynamic>> deleteSavedAddress({
    required String token,
    required String addressId,
  }) async {
    final data = await _delete(
      url: Env.baseUrl + Env.deleteSavedAddress + addressId,
      token: token,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
    };
  }

  static Future<Map<String, dynamic>> getWallet(String token) async {
    final data = await _get(
      url: Env.baseUrl + Env.getWallet,
      token: token,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": getData(data), // single wallet object
    };
  }

  static Future<Map<String, dynamic>> addWalletMoney({
    required String token,
    required double amount,
    required String paymentMethod,
  }) async {
    final data = await _post(
      url: Env.baseUrl + Env.addWalletMoney,
      token: token,
      body: {
        "amount": amount,
        "paymentMethod": paymentMethod,
      },
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": getData(data), // {walletId, balance, transaction}
    };
  }

  static Future<Map<String, dynamic>> getPrivacyPolicy() async {
    final data = await _get(url: Env.baseUrl + Env.privacyPolicy);

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": data["data"],
    };
  }

  static Future<Map<String, dynamic>> getTermsAndConditions() async {
    final data = await _get(url: Env.baseUrl + Env.termsAndConditions);

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": data["data"],
    };
  }

  // ============================================================
  // Help & support
  // ============================================================

  /// The platform's support contacts and its published FAQ list.
  ///
  /// The route is not behind auth — [token] is sent only when the rider
  /// happens to be signed in, so the screen still works from a logged-out
  /// session.
  ///
  /// `data` is a single object here (contacts plus a `faqs` array), not the
  /// single-element list other endpoints wrap their payload in, so it is
  /// passed through rather than going via [getData].
  static Future<Map<String, dynamic>> getHelpSupport({
    String? token,
    void Function(int statusCode)? onStatus,
  }) async {
    final data = await _get(
      url: Env.baseUrl + Env.helpSupport,
      token: token,
      onStatus: onStatus,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": data["data"] is Map ? data["data"] : null,
    };
  }

  // ============================================================
  // Support tickets
  // ============================================================

  /// The categories a ticket can be filed under. [userType] narrows them to
  /// the ones support marked as applying to customers.
  ///
  /// `data` is the whole list here, not a single-element wrapper, so it is
  /// passed through rather than going via [getData].
  static Future<Map<String, dynamic>> getSupportCategories(
    String token, {
    String userType = "CUSTOMER",
    void Function(int statusCode)? onStatus,
  }) async {
    final data = await _get(
      url: "${Env.baseUrl}${Env.supportCategories}?userType=$userType",
      token: token,
      onStatus: onStatus,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": data["data"] is List ? data["data"] : const [],
    };
  }

  /// Raises a ticket. The customer is taken from [token] by the backend —
  /// there is deliberately no customer id in the body.
  ///
  /// [category] is a category *code* ("PAYMENT"), not its name or id.
  /// [rideId] is sent only when the rider attached a trip to the ticket.
  static Future<Map<String, dynamic>> createSupportTicket({
    required String token,
    required String subject,
    required String description,
    required String category,
    String? rideId,
    void Function(int statusCode)? onStatus,
  }) async {
    final data = await _post(
      url: Env.baseUrl + Env.supportTickets,
      token: token,
      body: {
        "subject": subject,
        "description": description,
        "category": category,
        if (rideId != null && rideId.isNotEmpty) "rideId": rideId,
      },
      onStatus: onStatus,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      // `data` arrives as a single-element list — getData unwraps it.
      "data": getData(data),
    };
  }

  /// The rider's own tickets, newest first.
  ///
  /// [status] filters to one of OPEN / IN_PROGRESS / RESOLVED / CLOSED, and is
  /// omitted for "all".
  /// `pagination` may be absent entirely — callers must cope with null.
  static Future<Map<String, dynamic>> getSupportTickets(
    String token, {
    int page = 1,
    int limit = 10,
    String? status,
    void Function(int statusCode)? onStatus,
  }) async {
    final query = {
      "page": "$page",
      "limit": "$limit",
      if (status != null && status.isNotEmpty) "status": status,
    };

    final url = Uri.parse(Env.baseUrl + Env.supportTickets)
        .replace(queryParameters: query)
        .toString();

    final data = await _get(
      url: url,
      token: token,
      onStatus: onStatus,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": data["data"] is List ? data["data"] : const [],
      "pagination": data["pagination"],
    };
  }

  /// One ticket with its full message thread. [ticketId] is the human
  /// reference ("SUP-ABC123"), which is what the route is keyed on.
  static Future<Map<String, dynamic>> getSupportTicket({
    required String token,
    required String ticketId,
    void Function(int statusCode)? onStatus,
  }) async {
    final data = await _get(
      url: Env.baseUrl + Env.supportTicketDetails + ticketId,
      token: token,
      onStatus: onStatus,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": getData(data),
    };
  }

  /// Adds a reply to an open ticket.
  ///
  /// The response echoes the ticket without a usable `messages` array, so the
  /// caller re-reads the ticket instead of patching its thread locally.
  static Future<Map<String, dynamic>> addSupportTicketMessage({
    required String token,
    required String ticketId,
    required String message,
    void Function(int statusCode)? onStatus,
  }) async {
    final data = await _post(
      url: "${Env.baseUrl}${Env.supportTicketDetails}$ticketId/messages",
      token: token,
      body: {"message": message},
      onStatus: onStatus,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": getData(data),
    };
  }

  static Future<Map<String, dynamic>> getWalletTransactions(
    String token, {
    int page = 1,
    int limit = 10,
  }) async {
    final data = await _get(
      url: "${Env.baseUrl}${Env.getWalletHistory}?page=$page&limit=$limit",
      token: token,
    );

    // An empty body is how the shared handler reports that it swallowed the
    // response and started a logout. Propagate it so the caller can tell an
    // expired session apart from a refusal the rider should read.
    if (data.isEmpty) return const <String, dynamic>{};

    return {
      "success": data["success"] ?? false,
      "message": data["message"],
      "data": data["data"] ?? [], // list of transactions
      "pagination": data["pagination"],
    };
  }
}
