import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:myride/core/env.dart';
import 'package:myride/core/navigation_service.dart';
import 'package:myride/firebase_options.dart';
import 'package:myride/screens/saved_address_screen.dart';
import 'package:myride/services/fcm_service.dart';

import 'core/language_notifier.dart';
import 'core/theme.dart';
import 'core/theme_notifier.dart';
import 'services/deep_link_service.dart';
import 'services/storage_service.dart';

import 'screens/language_selection_screen.dart';
import 'screens/splash_screen.dart';
import 'screens/login_screen.dart';
import 'screens/otp_screen.dart';
import 'screens/create_account_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/location_permission_screen.dart';
import 'screens/search_screen.dart';
import 'screens/view_fare_estimate_screen.dart';
import 'screens/driver_matching_screen.dart';
import 'screens/live_tracking_screen.dart';
import 'screens/ride_completed_screen.dart';
import 'screens/rating_screen.dart';
import 'screens/history_screen.dart';
import 'screens/main_navigation_screen.dart';
import 'screens/ride_details_screen.dart';
import 'screens/help_support_screen.dart';
import 'screens/support_tickets_screen.dart';
import 'screens/create_support_ticket_screen.dart';
import 'screens/support_ticket_detail_screen.dart';

/// ─── Entry Point ────────────────────────────────────────────────────────────
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 1. Initialize Firebase
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  // 2. Initialize FCM — permissions, token, listeners, and the background
  //    handler. FCMService is the only place onBackgroundMessage is registered:
  //    this file used to declare a second top-level handler of the same name
  //    and register it here first, which the one inside initialize() then
  //    overwrote, leaving this file's copy dead.
  await FCMService.instance.initialize();

  // 3. UI setup
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
    ),
  );
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  // 3b. Build-config sanity check, debug only.
  //
  //     Without a Maps key, Places/Geocoding/Directions all answer
  //     REQUEST_DENIED and every call site reads that as "no results" — search
  //     finds nothing and routes never draw, with nothing logged. Loud here so
  //     a missing --dart-define is caught on the first run rather than mistaken
  //     for a broken feature.
  assert(() {
    if (!Env.isGoogleMapsKeyConfigured) {
      debugPrint(
        '⚠  GOOGLE_MAPS_KEY is not set. Places search, address lookup and '
        'route drawing will silently return nothing.\n'
        '   Pass it at build time: '
        '--dart-define=GOOGLE_MAPS_KEY=<key>',
      );
    }
    return true;
  }());

  // 4. Move a pre-existing plaintext auth token into secure storage.
  //
  //    Runs before anything reads the session, so an already-signed-in rider is
  //    migrated rather than bounced to login. It is best-effort by design: a
  //    failure leaves the legacy key in place and StorageService.getToken()
  //    keeps working off it, retrying the move on a later launch.
  await StorageService.migrateLegacyToken();

  // 5. Load saved device preferences
  final isDarkMode = await StorageService.getDarkMode();
  final initialThemeMode = isDarkMode ? ThemeMode.dark : ThemeMode.light;
  final initialLanguage =
      AppLanguage.fromCode(await StorageService.getLanguage());

  // 6. Custom error widget
  //
  // The raw exception text is for debug builds only. In release it used to
  // paint a Dart exception string across the rider's screen — unreadable to
  // them, and it leaks internals.
  ErrorWidget.builder = (FlutterErrorDetails details) {
    return Material(
      color: Colors.white,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: kDebugMode
              ? Text(
                  details.exceptionAsString(),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.red, fontSize: 14),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      color: Colors.black38,
                      size: 40,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Something went wrong',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.black87,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Please go back and try again.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.black54, fontSize: 13),
                    ),
                    const SizedBox(height: 16),
                    TextButton(
                      onPressed: () => NavigationService.navigator
                          ?.pushNamedAndRemoveUntil('/home', (_) => false),
                      child: const Text('Go to Home'),
                    ),
                  ],
                ),
        ),
      ),
    );
  };

  runApp(RiderApp(
    initialThemeMode: initialThemeMode,
    initialLanguage: initialLanguage,
  ));

  // 7. Shared-trip links. After runApp: the service opens a link only once the
  //    navigator exists and the launch flow has settled, and the stream hands
  //    over the link that launched the app whenever it is subscribed.
  DeepLinkService.instance.start();
}

/// ─── Root App ────────────────────────────────────────────────────────────────
class RiderApp extends StatelessWidget {
  final ThemeMode initialThemeMode;
  final AppLanguage initialLanguage;

  const RiderApp({
    super.key,
    required this.initialThemeMode,
    required this.initialLanguage,
  });

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => ThemeNotifier(initialThemeMode)),
        ChangeNotifierProvider(
            create: (_) => LanguageNotifier(initialLanguage)),
      ],
      child: Consumer2<ThemeNotifier, LanguageNotifier>(
        builder: (context, themeNotifier, languageNotifier, _) {
          return MaterialApp(
            navigatorKey: NavigationService.navigatorKey,
            navigatorObservers: [DeepLinkService.instance],
            title: 'MyRide',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: themeNotifier.themeMode,
            locale: languageNotifier.locale,
            supportedLocales: AppLanguage.supportedLocales,
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            initialRoute: '/',
            routes: {
              '/': (_) => const SplashScreen(),
              '/language': (_) => const LanguageSelectionScreen(),
              '/login': (_) => const LoginScreen(),
              '/otp': (_) => const OtpScreen(),
              '/create-account': (_) => const CreateAccountScreen(),
              '/profile': (_) => const ProfileScreen(),
              '/location': (_) => const LocationPermissionScreen(),
              '/home': (_) => const MainNavigationScreen(initialIndex: 0),
              '/search': (_) => const SearchScreen(),
              '/fare-estimate': (_) => const ViewFareEstimateScreen(),
              '/driver-matching': (_) => const DriverMatchingScreen(),
              '/live-tracking': (_) => const LiveTrackingScreen(),
              '/ride-completed': (_) => const RideCompletedScreen(),
              '/rating': (_) => const RatingScreen(),
              '/saved-address': (_) => const SavedAddressesScreen(),
              '/history': (_) => const HistoryScreen(),
              '/help-support': (_) => const HelpSupportScreen(),
              '/support-tickets': (_) => const SupportTicketsScreen(),
              '/create-support-ticket': (_) =>
                  const CreateSupportTicketScreen(),
            },
            onGenerateRoute: (settings) {
              if (settings.name?.startsWith('/ride-details/') ?? false) {
                final rideId =
                    settings.name!.replaceFirst('/ride-details/', '');
                return MaterialPageRoute(
                  builder: (_) => RideDetailsScreen(rideId: rideId),
                );
              }
              // '/support-ticket/SUP-ABC123' — the human reference, which is
              // what every support endpoint is keyed on.
              if (settings.name?.startsWith('/support-ticket/') ?? false) {
                final ticketId =
                    settings.name!.replaceFirst('/support-ticket/', '');
                if (ticketId.isEmpty) return null;
                return MaterialPageRoute(
                  builder: (_) => SupportTicketDetailScreen(ticketId: ticketId),
                );
              }
              return null;
            },
          );
        },
      ),
    );
  }
}
