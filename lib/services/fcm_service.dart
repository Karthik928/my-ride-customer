import 'dart:convert';
import 'dart:io';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/material.dart';

import '../core/navigation_service.dart';

/// ─── Background Handler ─────────────────────────────────────────────────────
/// MUST be a top-level function (outside any class)
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  debugPrint('[FCM] Background message received: ${message.messageId}');
  debugPrint('[FCM] Title: ${message.notification?.title}');
  debugPrint('[FCM] Body: ${message.notification?.body}');
  debugPrint('[FCM] Data: ${message.data}');
}

/// ─── FCM Service ────────────────────────────────────────────────────────────
class FCMService {
  FCMService._();
  static final FCMService instance = FCMService._();

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  // Must match the value set in AndroidManifest.xml
  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'high_importance_channel',
    'High Importance Notifications',
    description: 'Used for ride and booking notifications.',
    importance: Importance.high,
    playSound: true,
    enableVibration: true,
  );

  String? _fcmToken;
  String? get fcmToken => _fcmToken;

  /// The device token, for a request that carries it — or null.
  ///
  /// The one [_initToken] cached when there is one. Otherwise the same
  /// `getToken()` is asked once more: the cache is empty after a logout
  /// ([deleteToken] clears it and nothing fetches a new one), and when the
  /// launch-time fetch came back empty. Bounded, and never throws, so a slow
  /// or unavailable Firebase can only leave the token off — never hold up or
  /// fail the request it rides on.
  Future<String?> currentToken() async {
    final cached = _fcmToken;
    if (cached != null && cached.isNotEmpty) return cached;

    try {
      final token =
          await _messaging.getToken().timeout(const Duration(seconds: 5));
      if (token != null && token.isNotEmpty) _fcmToken = token;
    } catch (e) {
      debugPrint('[FCM] Token unavailable: $e');
    }
    return _fcmToken;
  }

  // Set this from your app to handle navigation on notification tap
  Function(Map<String, dynamic> data)? onNotificationTap;

  // ─── Initialize ─────────────────────────────────────────────────────────
  Future<void> initialize() async {
    await _requestPermission();
    await _setupLocalNotifications();
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    await _initToken();
    _listenForeground();
    _listenBackgroundTap();
    await _handleTerminatedAppMessage();
  }

  // ─── 1. Request Permission ───────────────────────────────────────────────
  Future<void> _requestPermission() async {
    final NotificationSettings settings = await _messaging.requestPermission(
      alert: true,
      announcement: false,
      badge: true,
      carPlay: false,
      criticalAlert: false,
      provisional: false,
      sound: true,
    );

    debugPrint('[FCM] Permission: ${settings.authorizationStatus}');

    if (Platform.isIOS) {
      await _messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );
    }
  }

  /// Status-bar icon: the MyRide logo as a white silhouette
  /// (res/drawable-*/ic_notification.png). Android keeps only a small icon's
  /// alpha, so the full-colour launcher icon cannot be used here.
  static const String _smallIcon = 'ic_notification';

  /// Brand navy, tinting the icon and app name in the shade. Matches
  /// @color/notification_color, which FCM uses for notifications it shows
  /// itself while the app is in the background.
  static const Color _accent = Color(0xFF0C1E3E);

  // ─── 2. Local Notifications Setup ───────────────────────────────────────
  Future<void> _setupLocalNotifications() async {
    const AndroidInitializationSettings androidSettings =
        AndroidInitializationSettings(_smallIcon);

    const DarwinInitializationSettings iosSettings =
        DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    await _localNotifications.initialize(
      settings: const InitializationSettings(
        android: androidSettings,
        iOS: iosSettings,
      ),
      onDidReceiveNotificationResponse: _onLocalNotificationTapped,
    );

    await _localNotifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(_channel);
  }

  // ─── 3. Get & Watch FCM Token ────────────────────────────────────────────
  //
  // The token reaches the backend at login only: OTP verification sends it as
  // `fcmToken` (see currentToken and ApiService.verifyOtp). Two gaps remain,
  // both needing an endpoint from the backend team — there is still no
  // standalone device-token registration path in lib/core/env.dart:
  //
  // 1. A rider already logged in when the app launches never sends it again,
  //    so a token that changed since their last login stays unknown.
  //
  // 2. A token refreshed mid-session is cached below but not sent anywhere.
  //
  // deleteToken() on logout (see AuthService) covers the other end.
  Future<void> _initToken() async {
    _fcmToken = await _messaging.getToken();
    debugPrint('[FCM] Token: $_fcmToken');

    _messaging.onTokenRefresh.listen((newToken) {
      _fcmToken = newToken;
      debugPrint('[FCM] Token refreshed: $newToken');
    });
  }

  // ─── 4. Foreground Messages ──────────────────────────────────────────────
  void _listenForeground() {
    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      debugPrint('[FCM] Foreground: ${message.notification?.title}');
      _showLocalNotification(message);
    });
  }

  // ─── 5. Background → Notification Tapped ────────────────────────────────
  void _listenBackgroundTap() {
    FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
      debugPrint('[FCM] Tapped from background: ${message.data}');
      _handleNavigation(message.data);
    });
  }

  // ─── 6. Terminated → Notification Tapped ────────────────────────────────
  Future<void> _handleTerminatedAppMessage() async {
    final RemoteMessage? initialMessage = await _messaging.getInitialMessage();
    if (initialMessage != null) {
      debugPrint('[FCM] Launched from terminated via notification');
      await Future.delayed(const Duration(milliseconds: 500));
      _handleNavigation(initialMessage.data);
    }
  }

  // ─── Show Local Notification (Android foreground) ───────────────────────
  Future<void> _showLocalNotification(RemoteMessage message) async {
    final RemoteNotification? notification = message.notification;
    if (notification == null) return;

    await _localNotifications.show(
      id: notification.hashCode,
      title: notification.title,
      body: notification.body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _channel.id,
          _channel.name,
          channelDescription: _channel.description,
          importance: Importance.high,
          priority: Priority.high,
          icon: _smallIcon,
          color: _accent,
          // The full-colour logo beside the text; the status bar itself can
          // only show the silhouette above.
          largeIcon: const DrawableResourceAndroidBitmap(
            '@mipmap/launcher_icon',
          ),
          playSound: true,
          enableVibration: true,
          styleInformation: BigTextStyleInformation(
            notification.body ?? '',
            contentTitle: notification.title,
          ),
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      // JSON, not toString(): a stringified Map ("{k: v}") cannot be parsed
      // back, so the foreground tap handler had nothing usable to route on.
      payload: jsonEncode(message.data),
    );
  }

  // ─── Local Notification Tap ──────────────────────────────────────────────
  // Fires for a notification shown while the app was in the foreground. The
  // payload is written as JSON by _showLocalNotification, so it decodes back
  // into the same data map the background and terminated paths hand over.
  void _onLocalNotificationTapped(NotificationResponse response) {
    debugPrint('[FCM] Local notification tapped: ${response.payload}');

    final payload = response.payload;
    if (payload == null || payload.isEmpty) return;

    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map) {
        _handleNavigation(Map<String, dynamic>.from(decoded));
      }
    } on FormatException catch (e) {
      debugPrint('[FCM] Could not decode notification payload: $e');
    }
  }

  // ─── Navigation Handler ──────────────────────────────────────────────────
  void _handleNavigation(Map<String, dynamic> data) {
    debugPrint('[FCM] Navigate with data: $data');

    // An app-supplied handler wins; otherwise fall back to the default below.
    final override = onNotificationTap;
    if (override != null) {
      override(data);
      return;
    }

    _defaultNavigation(data);
  }

  /// Where a notification tap lands when the app has not installed its own
  /// handler.
  ///
  /// PLACEHOLDER. There is no payload spec in this repo, so this deliberately
  /// does not try to read a destination out of `data` — guessing a field name
  /// would fail silently on every real notification. It recognises a ride id
  /// under the spellings the rest of the app already uses and, on finding one,
  /// opens Home, which lists the rider's active rides and leads to tracking
  /// from there. Anything else is left alone rather than navigated somewhere
  /// arbitrary.
  ///
  /// Replace this once the backend supplies real payload examples.
  void _defaultNavigation(Map<String, dynamic> data) {
    final navigator = NavigationService.navigator;
    if (navigator == null) {
      debugPrint('[FCM] No navigator yet — ignoring tap.');
      return;
    }

    // Spellings taken from what the app already reads off a ride elsewhere.
    const rideIdKeys = {'rideId', 'ride_id'};
    final hasRideId = data.entries.any(
      (e) =>
          rideIdKeys.contains(e.key) &&
          e.value != null &&
          e.value.toString().trim().isNotEmpty,
    );

    if (!hasRideId) {
      debugPrint('[FCM] Payload carries no recognised ride id — no navigation.');
      return;
    }

    navigator.pushNamedAndRemoveUntil('/home', (_) => false);
  }

  // ─── Topic Subscription ──────────────────────────────────────────────────
  Future<void> subscribeToTopic(String topic) async {
    await _messaging.subscribeToTopic(topic);
    debugPrint('[FCM] Subscribed: $topic');
  }

  Future<void> unsubscribeFromTopic(String topic) async {
    await _messaging.unsubscribeFromTopic(topic);
    debugPrint('[FCM] Unsubscribed: $topic');
  }

  // ─── Delete Token on Logout ──────────────────────────────────────────────
  Future<void> deleteToken() async {
    await _messaging.deleteToken();
    _fcmToken = null;
    debugPrint('[FCM] Token deleted');
  }
}
