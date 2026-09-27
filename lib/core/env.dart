class Env {
  /// The API host. Supply it per build:
  ///   flutter run   --dart-define=BASE_URL=https://your-api.example.com
  ///   flutter build --dart-define=BASE_URL=https://your-api.example.com
  ///
  /// The default is a placeholder, not a reachable server — every request will
  /// fail until you point this at your own backend. See README "Configuration".
  static const String baseUrl = String.fromEnvironment(
    'BASE_URL',
    defaultValue: 'https://api.example.com',
  );

  /// Key for the Places / Geocoding / Directions REST calls made from Dart.
  ///
  /// **Must be supplied at build time — there is deliberately no default:**
  ///
  ///   flutter run   --dart-define=GOOGLE_MAPS_KEY=...
  ///   flutter build --dart-define=GOOGLE_MAPS_KEY=...
  ///
  /// A key hardcoded here used to be the default, which put it in the
  /// repository and in every APK. Map *rendering* on Android is a separate
  /// concern: it reads its key from AndroidManifest.xml, which Gradle fills from
  /// `GOOGLE_MAPS_API_KEY` in android/local.properties (gitignored) — see
  /// android/local.properties.example.
  ///
  /// These two should not be the same key. Rendering can be locked to this
  /// app's package name and signing SHA-1; the Web Service APIs this value
  /// calls (Places, Geocoding, Directions) do not support app restriction at
  /// all, only IP restriction — which a key shipped inside a client can never
  /// satisfy. The durable fix is to proxy those calls through the backend and
  /// stop shipping a Web Service key at all.
  ///
  /// Empty when unset. Nothing crashes: the Places/Directions call sites all
  /// degrade to empty results. That silence is exactly the hazard, so
  /// [isGoogleMapsKeyConfigured] is checked once at startup in debug builds.
  static const String googleMapsKey =
      String.fromEnvironment('GOOGLE_MAPS_KEY');

  /// Whether a Maps key was supplied at build time.
  ///
  /// False means search, address lookup and route drawing will all quietly
  /// return nothing — Google answers `REQUEST_DENIED` and every call site treats
  /// that as "no results" rather than as a failure.
  static bool get isGoogleMapsKeyConfigured => googleMapsKey.isNotEmpty;

  //End points

  //Auth
  static const String sendOtp = "/api/auth/customer/send-otp";
  static const String verifyOtp = "/api/auth/customer/verify-otp";

  //Home
  static const String customerHome = "/api/customers/home";

  //Profile
  static const String getprofile = "/api/customers/me";
  static const String updateprofile = "/api/customers/update-profile";

  static const String fareEstimation = "/api/fare/estimate";

  static const String createRide = "/api/rides/create";

  //Intercity
  static const String bookIntercityRide = "/api/rides/intercity/book";
  static const String cancelRide = "/api/rides/cancel";
  static const String addTip = "/api/ride/add-tip";
  static const String activeRide = "/api/customers/active-ride";
  static const String rideHistory = "/api/customers/ride-history";
  static const String rideDetails = "/api/customers/ride/"; // + rideId
  static const String driverProfile =
      "/api/drivers/public-profile/"; // + driverId
  static const String createRatings = "/api/ratings/";
  static const String myRatings = "/api/ratings/myratings";

  //City
  static const String getCities = "/api/city/all";

  //Address
  static const String getSavedAddresses = "/api/customers/addresses";
  static const String addSavedAddress = "/api/customers/address";
  static const String updateSavedAddress =
      "/api/customers/address/"; // + addressId
  static const String deleteSavedAddress =
      "/api/customers/address/"; // + addressId

  static const String getRecentSearches = "/api/customers/recent-searches";

  //Wallet
  static const String getWallet = "/api/customers/wallet";
  static const String addWalletMoney = "/api/customers/wallet/add-money";
  static const String getWalletHistory = "/api/customers/wallet/transactions";

  //Safety
  /// Singular "customer", like [helpSupport] — not the "/api/customers/..."
  /// spelling most routes use.
  static const String customerSos = "/api/customer/sos";

  /// + rideId — the link and message a rider sends to let someone follow the
  /// ride.
  static const String shareTrip = "/api/customers/share-trip/";

  /// + rideId — the shared ride as the person following it sees it. Public:
  /// no token, since whoever opens a shared link may not be a MyRide user.
  static const String publicTrip = "/api/public/trip/";

  //Support
  static const String supportCategories = "/api/customers/support-categories";
  static const String supportTickets = "/api/customers/support-tickets";
  // + ticketId — and + "/messages" to post a reply onto that ticket.
  static const String supportTicketDetails = "/api/customers/support-tickets/";

  /// Platform support contacts (email, phone, WhatsApp) and the published FAQ
  /// list. Note the singular "customer" — this route does not follow the
  /// "/api/customers/..." spelling the ticket routes use.
  static const String helpSupport = "/api/customer/help-support";

  //Other
  static const String privacyPolicy = "/api/customers/privacy-policy";
  static const String termsAndConditions =
      "/api/customers/terms-and-conditions";
}
