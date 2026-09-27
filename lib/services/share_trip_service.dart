import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/api_response_handler.dart';
import '../core/env.dart';
import '../models/shared_trip_model.dart';
import 'api_service.dart';

/// The backend answered and said no — "Ride not found", "Trip sharing is not
/// available for this ride", and so on. Worth showing as written.
///
/// Distinct from the ApiException family, which means no answer came back at
/// all: those are "check your connection", not something to quote.
class ShareTripException implements Exception {
  final String message;

  const ShareTripException(this.message);

  @override
  String toString() => message;
}

class ShareTripService {
  ShareTripService._();

  /// The link and message for sharing [rideId], which must be the rider's own
  /// ride.
  static Future<ShareTripDetails> fetchShareDetails({
    required String token,
    required String rideId,
  }) async {
    final res = await ApiResponseHandler.handle(
      http.get(
        Uri.parse(Env.baseUrl + Env.shareTrip + Uri.encodeComponent(rideId)),
        headers: ApiService.headers(token: token),
      ),
    );

    // An expired session: the handler has already started the logout.
    if (res.isEmpty) {
      throw const ShareTripException('Your session has expired.');
    }

    final data = ApiService.getData(res);
    if (!ApiService.ok(res) || data is! Map) {
      throw ShareTripException(_message(res, "Couldn't get a share link."));
    }

    // A development backend hands out localhost links; move them onto the
    // address this app reaches the backend on, so they open for the person
    // they are sent to.
    final details = ShareTripDetails.fromJson(Map<String, dynamic>.from(data))
        .onPublicBase(Env.baseUrl);
    if (details.shareUrl.isEmpty) {
      throw const ShareTripException("Couldn't get a share link.");
    }
    return details;
  }

  /// A shared ride as the person following it sees it. No token: whoever
  /// opened the link may not be signed in, or may not be a MyRide user at
  /// all.
  static Future<PublicTrip> fetchPublicTrip(String rideId) async {
    final res = await ApiResponseHandler.handle(
      http.get(
        Uri.parse(Env.baseUrl + Env.publicTrip + Uri.encodeComponent(rideId)),
        headers: ApiService.headers(),
      ),
      // Polled; shorter than the poll interval so attempts never pile up.
      timeout: const Duration(seconds: 8),
    );

    if (kDebugMode) debugPrint('PUBLIC TRIP : ok=${ApiService.ok(res)}');

    final data = ApiService.getData(res);
    if (!ApiService.ok(res) || data is! Map) {
      throw ShareTripException(
        _message(res, 'This trip link is no longer available.'),
      );
    }
    return PublicTrip.fromJson(Map<String, dynamic>.from(data));
  }

  static String _message(Map<String, dynamic> res, String fallback) {
    final message = res['message']?.toString().trim() ?? '';
    return message.isEmpty ? fallback : message;
  }
}
