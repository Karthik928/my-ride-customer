import 'dart:async' as async;
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:myride/core/api_exception.dart';
import 'package:myride/core/auth_service.dart';

class _RequestCancelledException implements Exception {
  const _RequestCancelledException();
}

class ApiResponseHandler {
  ApiResponseHandler._();

  /// Default ceiling for a one-off request. Polled endpoints should pass a
  /// shorter [timeout] than their own interval so attempts cannot pile up.
  static const defaultTimeout = Duration(seconds: 20);

  /// [onStatus] is handed the raw HTTP status before the body is looked at, so
  /// a caller that wants to phrase a 403 or a 404 differently can. It fires
  /// even when decoding then fails, which is what lets an HTML error page from
  /// a proxy still be reported as the 404 it was.
  static Future<Map<String, dynamic>> handle(
    Future<http.Response> request, {
    Duration? timeout,
    void Function(int statusCode)? onStatus,
  }) async {
    final limit = timeout ?? defaultTimeout;
    try {
      final response = await request.timeout(limit);

      onStatus?.call(response.statusCode);

      // -------------------------------
      // HTTP Unauthorized
      // -------------------------------
      // Checked BEFORE the body is decoded, and deliberately so: a 401 is
      // frequently answered by something in front of the backend — a proxy,
      // gateway or load balancer — with an HTML error page rather than JSON.
      // Decoding first meant _decode threw "Invalid server response." and this
      // branch was never reached, so the logout never ran: the dead token
      // stayed on the device and every later call failed the same way with no
      // route back to login. The status line is the only part of a 401 that is
      // always trustworthy, so it is the only part this decision reads.
      if (response.statusCode == 401) {
        await AuthService.logout(
          reason: LogoutReason.sessionExpired,
        );

        throw const _RequestCancelledException();
      }

      final body = _decode(response);

      // -------------------------------
      // Backend always returns 200
      // -------------------------------
      // Endpoints are inconsistent about the flag's name, so read both.
      final ok = body["status"] ?? body["success"];

      final message = body["message"]?.toString().toLowerCase() ?? "";

      if (ok == false &&
          (message.contains("invalid token") ||
              message.contains("expired token") ||
              message.contains("authorization token") ||
              message.contains("token required"))) {
        await AuthService.logout(
          reason: LogoutReason.sessionExpired,
        );

        throw const _RequestCancelledException();
      }

      return body;
    } on async.TimeoutException {
      _log('request timed out after ${limit.inSeconds}s');
      throw const RequestTimeoutException();
    } on SocketException catch (e) {
      _log('socket error: $e');
      throw const NoInternetException();
    } on HttpException catch (e) {
      _log('http error: $e');
      throw const NoInternetException();
    } on http.ClientException catch (e) {
      // Connection reset / closed early / DNS failure on Android all land here
      // rather than on SocketException.
      _log('client error: $e');
      throw const NoInternetException();
    } on _RequestCancelledException {
      return {};
    } on ApiException {
      rethrow;
    } catch (e, s) {
      _log('unexpected error: $e\n$s');
      throw const ServerException(
        "Something went wrong.",
      );
    }
  }

  /// Decodes a JSON object body, logging what actually came back when it is not
  /// one (HTML error pages, proxy responses, empty bodies).
  static Map<String, dynamic> _decode(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
      _log(
        'expected a JSON object, got ${decoded.runtimeType} '
        '(${response.statusCode} ${response.request?.url})',
      );
    } on FormatException catch (e) {
      _log(
        'non-JSON body (${response.statusCode} ${response.request?.url}): $e\n'
        '${_snippet(response.body)}',
      );
    }
    throw const ServerException(
      "Invalid server response.",
    );
  }

  static String _snippet(String body) =>
      body.length <= 300 ? body : '${body.substring(0, 300)}…';

  /// Debug-only: response bodies must not reach production logs.
  static void _log(String message) {
    if (kDebugMode) debugPrint('API $message');
  }
}
