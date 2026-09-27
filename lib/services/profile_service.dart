import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../core/api_exception.dart';
import '../core/api_response_handler.dart';
import '../core/env.dart';
import '../models/profile_model.dart';
import 'api_service.dart';

/// Profile reads/writes.
///
/// Both calls go through [ApiResponseHandler] so a 401 here behaves exactly as
/// it does everywhere else — the rider is logged out rather than being shown a
/// silently empty profile. The handler answers an expired session with an empty
/// map after starting that logout, which is one of the cases that returns null
/// below.
///
/// The contract callers rely on is unchanged: a [ProfileModel] on success, null
/// on any failure.
class ProfileService {
  static Future<ProfileModel?> getProfile(String token) async {
    try {
      final body = await ApiResponseHandler.handle(
        http.get(
          Uri.parse(Env.baseUrl + Env.getprofile),
          headers: ApiService.headers(token: token),
        ),
      );

      // An empty body means the handler swallowed an expired session and
      // started a logout — there is nothing left to show.
      if (body.isEmpty) return null;

      final data = ApiService.getData(body);
      if (data is! Map) return null;

      return ProfileModel.fromJson(Map<String, dynamic>.from(data));
    } on ApiException catch (e) {
      // Timeout / no connection / bad response. Null keeps the existing
      // contract; the screens decide what to show.
      if (kDebugMode) debugPrint("PROFILE ERROR : $e");
      return null;
    } catch (e) {
      if (kDebugMode) debugPrint("PROFILE ERROR : $e");
      return null;
    }
  }

  /// Saves just the emergency contact, leaving the rest of the profile alone —
  /// update-profile is a partial update, so the name/email/gender the rider set
  /// elsewhere are untouched by what is sent here.
  ///
  /// Sending "" for a field clears it, which is how the contact is removed.
  /// Returns the updated profile, or null when the save failed.
  static Future<ProfileModel?> updateEmergencyContact(
    String token,
    EmergencyContact contact,
  ) async {
    try {
      final body = await ApiResponseHandler.handle(
        http.post(
          Uri.parse(Env.baseUrl + Env.updateprofile),
          headers: ApiService.headers(token: token),
          body: jsonEncode({"emergencyContact": contact.toJson()}),
        ),
      );

      // Expired session — handled by the handler, nothing to report here.
      if (body.isEmpty) return null;

      // The endpoint answers 200 with `success: false` for a rejected save, so
      // reaching this point is not enough to call it saved.
      if (!ApiService.ok(body)) return null;

      final data = ApiService.getData(body);
      if (data is! Map) return null;

      return ProfileModel.fromJson(Map<String, dynamic>.from(data));
    } on ApiException catch (e) {
      if (kDebugMode) debugPrint("EMERGENCY CONTACT ERROR : $e");
      return null;
    } catch (e) {
      if (kDebugMode) debugPrint("EMERGENCY CONTACT ERROR : $e");
      return null;
    }
  }
}
