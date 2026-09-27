import 'package:flutter/material.dart';
import 'package:myride/core/navigation_service.dart';
import 'package:myride/screens/login_screen.dart';
import 'package:myride/services/fcm_service.dart';
import 'package:myride/services/ride_background_service.dart';
import 'package:myride/services/storage_service.dart';
import 'package:myride/widgets/session_expired_dialog.dart';

enum LogoutReason {
  manual,
  sessionExpired,
}

class AuthService {
  AuthService._();

  static bool _loggingOut = false;

  static bool get isLoggingOut => _loggingOut;

  static Future<String?> token() {
    return StorageService.getToken();
  }

  static Future<void> logout({
    LogoutReason reason = LogoutReason.manual,
  }) async {
    if (_loggingOut) return;

    _loggingOut = true;

    try {
      final context = NavigationService.context;

      if (reason == LogoutReason.sessionExpired && context != null) {
        // showDialog completes as soon as the dialog is popped, which is before
        // the logout it started has finished — and the dialog's button takes a
        // VoidCallback, so the future returned by onLogin is discarded there.
        // Holding it here is what lets this method await the real work, so
        // isLoggingOut cannot read false while a logout is still running (live
        // tracking checks it before deciding it is safe to carry on).
        Future<void>? pending;

        await showDialog(
          context: context,
          barrierDismissible: false,
          // The dialog's own context, not the outer navigator one: popping the
          // outer context closes whatever route happens to be topmost rather
          // than this dialog.
          builder: (dialogContext) => SessionExpiredDialog(
            onLogin: () async {
              Navigator.pop(dialogContext);

              // Assigned synchronously right after the pop is requested, so it
              // is always set before the pop animation lets showDialog resume.
              pending = _performLogout();
              await pending;
            },
          ),
        );

        // Null only if the dialog closed without the button being used, which
        // PopScope and barrierDismissible: false prevent. Awaiting null is a
        // no-op.
        await pending;
      } else {
        await _performLogout();
      }
    } finally {
      // Also covers _performLogout throwing — previously that left the flag
      // stuck true and blocked every later logout for the life of the process.
      _loggingOut = false;
    }
  }

  /// Tears the session down, in the order that survives a partial failure.
  ///
  /// The rule is: everything that *revokes access on this device* runs first and
  /// unconditionally, and only then do we try to tell anyone else about it.
  ///
  /// `FCMService.deleteToken()` used to run first, unguarded. It does a network
  /// round trip and throws when that fails, and because nothing caught it the
  /// three steps after it never ran: the native ride session stayed armed, the
  /// stored token was never wiped, and the rider was never moved off the
  /// authenticated UI. The exception surfaced through `ApiResponseHandler` as
  /// "Something went wrong.", so a logout that had silently not happened looked
  /// like an ordinary transient error. It is now last, and best-effort.
  static Future<void> _performLogout() async {
    // 1. Native side first. The background service holds its own in-memory copy
    //    of the token, handed over when a ride was armed, and it can act on it
    //    without Flutter: disarming before the stored copy goes means there is
    //    no window where a foreground service is still polling as a rider who
    //    has been logged out. Already internally guarded, wrapped anyway so it
    //    cannot block step 2.
    try {
      await RideBackgroundService.disarm();
    } catch (e) {
      debugPrint('AuthService: disarming the ride service failed: $e');
    }

    // 2. The credential itself. StorageService.clear() guards each store
    //    internally, so this does not throw in practice — the wrapper is here so
    //    that if it ever does, the rider is still navigated out rather than left
    //    sitting in an authenticated UI.
    try {
      await StorageService.clear();
    } catch (e) {
      debugPrint('AuthService: clearing stored session failed: $e');
    }

    // 3. Off the authenticated UI. Unconditional.
    NavigationService.navigator?.pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => const LoginScreen(),
      ),
      (_) => false,
    );

    // 4. Best-effort, and deliberately last: stop push reaching this device.
    //
    //    Nothing above depends on it, and it is the one step that needs the
    //    network. The timeout is there because deleteToken() has none of its own
    //    — without it a hung request would hold `isLoggingOut` true for as long
    //    as the socket stayed open, and live tracking reads that flag to decide
    //    whether it is safe to carry on.
    //
    //    A failure here means the server may still push to this device until the
    //    token expires or is replaced on next login. That is a real gap, and the
    //    right place to close it is server-side on logout — but it is strictly
    //    better than the logout not happening at all.
    try {
      await FCMService.instance
          .deleteToken()
          .timeout(const Duration(seconds: 5));
    } catch (e) {
      debugPrint('AuthService: FCM token delete failed (logout stands): $e');
    }
  }
}
