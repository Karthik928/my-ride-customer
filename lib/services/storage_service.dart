import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class StorageService {
  /// The auth token's key inside [_secure]. Distinct from [legacyTokenKey] so a
  /// half-finished migration can always tell the two copies apart.
  static const secureTokenKey = "auth_token";

  /// Where the token used to live: plaintext, in SharedPreferences, alongside
  /// the device preferences. Still read by [getToken] so an already-signed-in
  /// rider is migrated rather than logged out — see [migrateLegacyToken].
  static const legacyTokenKey = "token";

  static const phoneKey = "phone";
  static const profileCompleteKey = "profile_complete";
  static const darkModeKey = "dark_mode";
  static const languageKey = "language_code";

  /// "rideId:count" — see [savePickupsReached].
  static const pickupsReachedKey = "ride_pickups_reached";

  /// "rideId:epochMillis" — see [saveDriverArrivedAt].
  static const driverArrivedAtKey = "ride_driver_arrived_at";

  /// Keystore-backed storage for the one value that is a credential.
  ///
  /// The default [AndroidOptions] in flutter_secure_storage 11.x is already the
  /// hardened path — AES-GCM data encryption under an RSA-OAEP-wrapped Keystore
  /// key, API 23+ (this app's minSdk is 24). The `encryptedSharedPreferences`
  /// flag that used to be needed for this no longer exists in v11.
  ///
  /// `migrateWithBackup` stays at its default of false, and the Keystore key is
  /// device-bound regardless: neither the Android nor the iOS copy can be
  /// restored onto another handset. That is the whole point — the plaintext copy
  /// this replaces was swept up by Android Auto Backup and restored onto any
  /// device the rider signed into.
  ///
  /// `first_unlock` on iOS rather than `unlocked`: the token has to be readable
  /// after a restart without waiting for the rider to unlock, or a background
  /// fetch would find no session.
  static const _secure = FlutterSecureStorage(
    aOptions: AndroidOptions(),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  /// Stores the auth token, preferring secure storage.
  ///
  /// Falls back to the legacy plaintext key if the secure write fails. That is
  /// deliberately a worse outcome than a failure would be *elegant*: a handset
  /// whose Keystore is unusable would otherwise be unable to hold a session at
  /// all, so the rider could never log in. Degrading to the storage this change
  /// replaced keeps them working, and [getToken] will retry the promotion on
  /// every read, so the device heals itself as soon as the Keystore recovers.
  static Future<void> saveToken(String token) async {
    try {
      await _secure.write(key: secureTokenKey, value: token);
      return;
    } catch (e) {
      debugPrint(
        'StorageService: secure token write failed, falling back to '
        'plaintext so the session is not lost: $e',
      );
    }

    try {
      final pref = await SharedPreferences.getInstance();
      await pref.setString(legacyTokenKey, token);
    } catch (e) {
      debugPrint('StorageService: token could not be stored at all: $e');
    }
  }

  /// The auth token, from secure storage, falling back to the legacy plaintext
  /// copy while one still exists.
  ///
  /// Secure storage can genuinely fail to read — a keystore entry invalidated
  /// by a device restore, or an OEM implementation misbehaving — so a throw
  /// here falls through to the legacy copy instead of propagating. Returning
  /// null on the way out is what logs a rider out, so it is the last resort,
  /// never the first response to a problem.
  static Future<String?> getToken() async {
    try {
      final secure = await _secure.read(key: secureTokenKey);
      if (secure != null && secure.isNotEmpty) return secure;
    } catch (e) {
      debugPrint('StorageService: secure token read failed: $e');
    }

    // Either nothing has been migrated yet, or the secure read just failed.
    // Both are answered the same way: use the old copy if it is still there.
    final legacy = await _readLegacyToken();
    if (legacy == null) return null;

    // Opportunistic: a rider whose first token read happens before
    // migrateLegacyToken() runs still ends up migrated.
    await _promoteLegacyToken(legacy);
    return legacy;
  }

  /// Moves a pre-existing plaintext token into secure storage, once.
  ///
  /// Called from `main()` before the app runs, and again implicitly by
  /// [getToken]. Safe to call repeatedly and safe to fail — a rider whose
  /// migration does not complete keeps working off the legacy copy and is
  /// migrated on a later launch, rather than being signed out.
  static Future<void> migrateLegacyToken() async {
    final legacy = await _readLegacyToken();
    if (legacy == null) return;
    await _promoteLegacyToken(legacy);
  }

  static Future<String?> _readLegacyToken() async {
    try {
      final pref = await SharedPreferences.getInstance();
      final value = pref.getString(legacyTokenKey);
      return (value == null || value.isEmpty) ? null : value;
    } catch (e) {
      debugPrint('StorageService: legacy token read failed: $e');
      return null;
    }
  }

  /// Writes [token] to secure storage and only then drops the plaintext copy.
  ///
  /// The read-back is not paranoia for its own sake: deleting the legacy key is
  /// irreversible, and if the secure write silently did not stick, that delete
  /// would destroy the only copy of the token and sign the rider out. So the
  /// old key goes only once the new one has been read back intact.
  static Future<void> _promoteLegacyToken(String token) async {
    try {
      await _secure.write(key: secureTokenKey, value: token);

      final readBack = await _secure.read(key: secureTokenKey);
      if (readBack != token) {
        debugPrint(
          'StorageService: secure token did not read back; '
          'keeping the legacy copy.',
        );
        return;
      }

      final pref = await SharedPreferences.getInstance();
      await pref.remove(legacyTokenKey);
      debugPrint('StorageService: token migrated to secure storage.');
    } catch (e) {
      // The legacy key is deliberately left alone on any failure.
      debugPrint('StorageService: token migration failed: $e');
    }
  }

  static Future<void> savePhone(String phone) async {
    final pref = await SharedPreferences.getInstance();
    await pref.setString(phoneKey, phone);
  }

  static Future<String?> getPhone() async {
    final pref = await SharedPreferences.getInstance();
    return pref.getString(phoneKey);
  }

  /// Whether the rider has been through Create Account. Written from what OTP
  /// verification reports, and again when Create Account saves.
  static Future<void> saveProfileComplete(bool complete) async {
    final pref = await SharedPreferences.getInstance();
    await pref.setBool(profileCompleteKey, complete);
  }

  /// A token proves the phone number was verified, not that an account was
  /// finished — so the launch flow asks this as well.
  ///
  /// Missing means an install that predates the flag. Those are treated as
  /// complete: everyone holding a token from before it existed had already
  /// registered, and sending them back through Create Account would be worse
  /// than the rare half-finished signup this misses once.
  static Future<bool> isProfileComplete() async {
    final pref = await SharedPreferences.getInstance();
    return pref.getBool(profileCompleteKey) ?? true;
  }

  static Future<void> saveDarkMode(bool enabled) async {
    final pref = await SharedPreferences.getInstance();
    await pref.setBool(darkModeKey, enabled);
  }

  static Future<bool> getDarkMode() async {
    final pref = await SharedPreferences.getInstance();
    return pref.getBool(darkModeKey) ?? false;
  }

  static Future<void> saveLanguage(String code) async {
    final pref = await SharedPreferences.getInstance();
    await pref.setString(languageKey, code);
  }

  /// The language the user picked, or null when they never have — which is
  /// what sends them to the language screen on first launch.
  static Future<String?> getLanguage() async {
    final pref = await SharedPreferences.getInstance();
    return pref.getString(languageKey);
  }

  /// How many pickups after the first the driver has reached on [rideId], so
  /// a restart mid-trip resumes on the right leg. Only ever raised: a lower
  /// count for the same ride is ignored. Holds one ride at a time — another
  /// ride's count replaces it.
  static Future<void> savePickupsReached(String rideId, int count) async {
    if (rideId.isEmpty) return;
    final pref = await SharedPreferences.getInstance();
    if (count <= _pickupsReachedIn(pref, rideId)) return;
    await pref.setString(pickupsReachedKey, '$rideId:$count');
  }

  /// The count [savePickupsReached] stored for [rideId], or 0.
  static Future<int> getPickupsReached(String rideId) async {
    if (rideId.isEmpty) return 0;
    final pref = await SharedPreferences.getInstance();
    return _pickupsReachedIn(pref, rideId);
  }

  static int _pickupsReachedIn(SharedPreferences pref, String rideId) {
    final stored = pref.getString(pickupsReachedKey) ?? '';
    final split = stored.lastIndexOf(':');
    if (split <= 0 || stored.substring(0, split) != rideId) return 0;
    return int.tryParse(stored.substring(split + 1)) ?? 0;
  }

  /// When the driver was first seen at the pickup on [rideId], so the free
  /// waiting time keeps counting down across a restart instead of starting
  /// over. Only the first time is kept: a later one for the same ride is
  /// ignored. Holds one ride at a time — another ride's time replaces it.
  static Future<void> saveDriverArrivedAt(String rideId, DateTime at) async {
    if (rideId.isEmpty) return;
    final pref = await SharedPreferences.getInstance();
    if (_driverArrivedAtIn(pref, rideId) != null) return;
    await pref.setString(
      driverArrivedAtKey,
      '$rideId:${at.millisecondsSinceEpoch}',
    );
  }

  /// The time [saveDriverArrivedAt] stored for [rideId], or null.
  static Future<DateTime?> getDriverArrivedAt(String rideId) async {
    if (rideId.isEmpty) return null;
    final pref = await SharedPreferences.getInstance();
    return _driverArrivedAtIn(pref, rideId);
  }

  static DateTime? _driverArrivedAtIn(SharedPreferences pref, String rideId) {
    final stored = pref.getString(driverArrivedAtKey) ?? '';
    final split = stored.lastIndexOf(':');
    if (split <= 0 || stored.substring(0, split) != rideId) return null;
    final millis = int.tryParse(stored.substring(split + 1));
    return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
  }

  /// Wipes the session. Device preferences — theme and language — are the
  /// user's, not the session's, so they survive a logout.
  ///
  /// The token now lives outside SharedPreferences, so `pref.clear()` alone no
  /// longer removes it: the secure copy is deleted explicitly, and so is the
  /// legacy plaintext key in case a migration never completed.
  static Future<void> clear() async {
    // First, and on its own error path: leaving the credential behind is the
    // one failure here that matters, so it is not allowed to be skipped by an
    // exception thrown while tidying up preferences.
    await _clearToken();

    try {
      final pref = await SharedPreferences.getInstance();
      final isDarkMode = pref.getBool(darkModeKey);
      final language = pref.getString(languageKey);
      await pref.clear();
      if (isDarkMode != null) {
        await pref.setBool(darkModeKey, isDarkMode);
      }
      if (language != null) {
        await pref.setString(languageKey, language);
      }
    } catch (e) {
      debugPrint('StorageService: clearing preferences failed: $e');
    }
  }

  /// Removes the token from both stores. Each is attempted independently so a
  /// failure on one cannot leave the other behind.
  static Future<void> _clearToken() async {
    try {
      await _secure.delete(key: secureTokenKey);
    } catch (e) {
      debugPrint('StorageService: secure token delete failed: $e');
    }

    try {
      final pref = await SharedPreferences.getInstance();
      await pref.remove(legacyTokenKey);
    } catch (e) {
      debugPrint('StorageService: legacy token delete failed: $e');
    }
  }
}
