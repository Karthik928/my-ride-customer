import '../services/storage_service.dart';

/// Where the app opens, decided from what is on the device alone.
///
/// The splash and the first-launch language screen both make this call, and
/// they have to make it identically — which is why it lives here rather than
/// being written out twice.
class LaunchFlow {
  const LaunchFlow._();

  /// A token is saved the moment an OTP is verified, which is one screen
  /// before the account actually exists. Routing on the token alone dropped a
  /// rider who closed the app on Create Account straight into Home with a
  /// half-made profile, so the completion flag is checked too.
  static Future<String> initialRoute() async {
    final token = await StorageService.getToken();
    if (token == null || token.isEmpty) return '/login';

    return await StorageService.isProfileComplete()
        ? '/home'
        : '/create-account';
  }
}
