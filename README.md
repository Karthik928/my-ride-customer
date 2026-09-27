# MyRide Customer

A production-shaped Flutter ride-hailing app for riders — city rides, intercity trips and
parcel delivery, with live driver tracking, in-ride safety tools, a wallet and a full
support-ticket flow.

This is the **customer/rider** app. It is a client: it expects a REST backend, a Firebase
project and Google Maps keys, none of which are included here. See
[Configuration](#configuration) for what you need to supply before it will run.

![Flutter](https://img.shields.io/badge/Flutter-3.44-02569B?logo=flutter&logoColor=white)
![Dart](https://img.shields.io/badge/Dart->=3.3.0-0175C2?logo=dart&logoColor=white)
![Platforms](https://img.shields.io/badge/platforms-Android%20%7C%20iOS-lightgrey)

---

## Contents

- [Features](#features)
- [Screenshots](#screenshots)
- [Architecture](#architecture)
- [Project structure](#project-structure)
- [Getting started](#getting-started)
- [Configuration](#configuration)
- [Backend contract](#backend-contract)
- [Running and building](#running-and-building)
- [Testing](#testing)
- [Implementation notes](#implementation-notes)
- [Known limitations](#known-limitations)
- [License](#license)

---

## Features

**Booking**
- Phone + OTP sign-in, profile creation and editing
- Place search with autocomplete, map-based pickup/drop selection, saved addresses and
  recent searches
- Fare estimation before committing to a ride
- Three ride types: city, intercity (scheduled, seat-based) and parcel delivery
- Multi-stop rides with per-stop progress tracking

**In ride**
- Live driver tracking on Google Maps with a drawn route that follows the driver
- Driver profile, call the driver, ride OTP
- Cancel with a reason, add a tip
- Share the trip as a public link anyone can open without an account

**Safety**
- SOS sheet: raises an alert, then calls the rider's emergency contact directly
- Emergency contact management, one-tap 112
- Degrades where it can — if the call permission is refused, the SOS opens a text instead

**After the ride**
- Ride history and full ride details
- Rate the driver, view your own ratings
- Wallet: balance, add money, transaction history

**Support**
- Categorised support tickets with a threaded message view
- Published FAQ list, plus email / phone / WhatsApp contact rows
- Privacy policy and terms served from the backend

**App-wide**
- Light and dark themes, persisted across launches
- Multi-language via `flutter_localizations` with an in-app language switch
- Push notifications (FCM) with a high-importance notification channel
- An Android foreground service that keeps the ride lifecycle moving while backgrounded
- Deep links — `myride://track-trip?rideId=…` opens a shared trip

## Screenshots

> Not included yet. Drop PNGs into `docs/screenshots/` and link them here — the login,
> search, fare-estimate, live-tracking and ride-completed screens tell the story fastest.

## Architecture

A pragmatic layered structure, with `provider` for the two pieces of genuinely global
state (theme, language) and local state everywhere else.

```
┌──────────────────────────────────────────────────────────┐
│  screens/          33 screens, named routes in main.dart │
│  widgets/          reusable sheets, cards, shimmer       │
└────────────────────────┬─────────────────────────────────┘
                         │
┌────────────────────────▼─────────────────────────────────┐
│  services/         ApiService + one service per domain   │
│                    (rides, places, directions, support,  │
│                     sos, share-trip, fcm, storage)       │
└────────────────────────┬─────────────────────────────────┘
                         │
┌────────────────────────▼─────────────────────────────────┐
│  models/           plain Dart, fromJson / toJson         │
│  core/             env, theme, auth, secure storage,     │
│                    routing helpers, geometry, validation │
└────────────────────────┬─────────────────────────────────┘
                         │
┌────────────────────────▼─────────────────────────────────┐
│  android/…/kotlin/     foreground service + method       │
│                        channel bridge for ride lifecycle │
└──────────────────────────────────────────────────────────┘
```

**Routing.** Named routes are declared in [`lib/main.dart`](lib/main.dart); parameterised
routes (`/ride-details/<id>`, `/support-ticket/<ref>`) are handled in `onGenerateRoute`.
Navigation from outside the widget tree goes through `NavigationService`.

**Config.** Every endpoint path and every build-time value lives in one place,
[`lib/core/env.dart`](lib/core/env.dart). Nothing else hardcodes a URL.

**Networking.** `ApiService` wraps `http`, attaches the bearer token, and funnels
responses through `ApiResponseHandler`, so a 401 drives one session-expired path rather
than being handled ad hoc at every call site.

## Project structure

```
lib/
├── main.dart                  entry point, route table, startup sequence
├── firebase_options.dart      generated — placeholders here, see Configuration
├── core/                      cross-cutting concerns
│   ├── env.dart               base URL, Maps key, all endpoint paths
│   ├── auth_service.dart      sign-in / session
│   ├── theme.dart             light + dark themes
│   ├── support_contacts.dart  phone/WhatsApp normalisation
│   ├── polyline.dart          encoded-polyline decoding
│   ├── route_geometry.dart    snapping, distance, bearing
│   └── …
├── models/                    data models
├── screens/                   one file per screen
├── services/                  API and platform services
└── widgets/                   shared UI components

android/app/src/main/kotlin/com/karthik/myride/
├── MainActivity.kt
└── ride/                      foreground service, state store, notifications

test/                          16 test files — models, geometry, widgets, flows
```

## Getting started

**Prerequisites**

| Tool | Version |
| --- | --- |
| Flutter | 3.44.0 stable or newer |
| Dart SDK | `>=3.3.0 <4.0.0` (ships with Flutter) |
| Android | SDK 34+, JDK 17 |
| iOS | Xcode 15+, CocoaPods |

```bash
git clone https://github.com/Karthik928/my-ride-customer.git
cd my-ride-customer
flutter pub get
```

Then work through [Configuration](#configuration) — the app compiles without it, but
sign-in, maps and notifications will fail at startup or fail silently.

## Configuration

Three things are deliberately absent from version control. All three are needed.

### 1. Firebase (push notifications)

`lib/firebase_options.dart` in this repo holds **placeholders**, and
`android/app/google-services.json` is gitignored. `Firebase.initializeApp()` runs in
`main()`, so the app will not start until you generate real ones for your own project:

```bash
dart pub global activate flutterfire_cli
flutterfire configure --project=<your-firebase-project>
```

That rewrites `firebase_options.dart` and writes the native config files.
`android/app/google-services.json.example` shows the shape of the Android one.

### 2. Google Maps keys

You need **two separate keys**, because they are restricted in different ways:

| Key | Used by | Supplied via | Restrict by |
| --- | --- | --- | --- |
| Rendering | native map widget on Android | `GOOGLE_MAPS_API_KEY` in `android/local.properties` | package name + signing SHA-1 |
| Web Service | Places, Geocoding, Directions from Dart | `--dart-define=GOOGLE_MAPS_KEY=…` | IP address |

For the rendering key, copy the template and fill it in:

```bash
cp android/local.properties.example android/local.properties
# then set GOOGLE_MAPS_API_KEY=…
```

Gradle reads it into the `com.google.android.geo.API_KEY` manifest placeholder. There is
no default — a missing key fails the build rather than shipping a blank grey map.

The Web Service key has no default either. If you omit it, Places/Geocoding/Directions
answer `REQUEST_DENIED`, and every call site reads that as "no results" — search finds
nothing and routes never draw, with nothing logged. Debug builds print a warning at
startup so this is caught on the first run instead of being mistaken for a broken feature.

> Web Service APIs cannot be restricted by package name, only by IP — which a key shipped
> inside a client can never satisfy. The durable fix is to proxy those calls through your
> backend and stop shipping a Web Service key at all.

### 3. Backend URL

```bash
flutter run --dart-define=BASE_URL=https://your-api.example.com
```

The default is `https://api.example.com`, a placeholder — every request fails until you
point it at a real server.

## Backend contract

No server is included. The app expects a REST API whose routes are enumerated in
[`lib/core/env.dart`](lib/core/env.dart) — around 40 endpoints across auth, rides, fare
estimation, addresses, wallet, ratings, SOS, trip sharing and support.

The shape it assumes:

- **Auth** — `POST /api/auth/customer/send-otp` then `/verify-otp`, returning a bearer
  token. Every other route takes `Authorization: Bearer <token>`, and a 401 anywhere
  drives the session-expired dialog.
- **Envelope** — a JSON object carrying the payload plus a message field; see
  `lib/core/api_response_handler.dart` for exactly what is tolerated.
- **Polling, not sockets** — live tracking and the background service both poll
  `/api/customers/active-ride`, which returns pickup, drop, driver location and category.
- **One public route** — `/api/public/trip/<rideId>` takes no token, since whoever opens a
  shared trip link may not have an account.

## Running and building

```bash
# Debug, with all three values supplied
flutter run \
  --dart-define=BASE_URL=https://your-api.example.com \
  --dart-define=GOOGLE_MAPS_KEY=<web-service-key>

# Release APK
flutter build apk --release \
  --dart-define=BASE_URL=https://your-api.example.com \
  --dart-define=GOOGLE_MAPS_KEY=<web-service-key>

# iOS
flutter build ios --release --dart-define=…
```

Release signing reads `android/key.properties`, which is gitignored — copy
`android/key.properties.example` and point it at your own keystore.

Launcher icons are generated: `dart run flutter_launcher_icons`.

## Testing

```bash
flutter analyze
flutter test
```

16 test files covering model parsing, route and polyline geometry, stop progress, input
validation, the launch flow, and several widgets (SOS sheet, rating sheet, FAQs, account
creation).

## Implementation notes

A few decisions that are easy to miss when skimming:

- **Tokens live in the keychain, not SharedPreferences.** `flutter_secure_storage` holds
  the session. `StorageService.migrateLegacyToken()` runs before anything reads it, so a
  rider already signed in under the older plaintext scheme is migrated rather than bounced
  to login. It is best-effort by design: a failure leaves the legacy key working and
  retries on a later launch.
- **Android Auto Backup is off.** It was sending SharedPreferences to the rider's Google
  Drive and restoring them onto any device they signed into — including a ride snapshot
  holding the driver's name and phone, the ride OTP, and pickup/drop addresses.
  `allowBackup="false"` plus `dataExtractionRules` and `fullBackupContent` cover
  Android 12+ and below, declared so the intent survives someone flipping `allowBackup`
  back on.
- **The foreground service is `dataSync`, not `location`.** It polls the active-ride
  endpoint, which already carries driver location, and never reads device GPS — so no
  background-location permission is needed. `WAKE_LOCK` is there because a foreground
  service keeps the process alive but not the CPU, and with the screen off the poll ticks
  would drift with the device sleep cycle.
- **Deep links bypass Flutter's own handling.** `flutter_deeplinking_enabled` is `false`
  and `app_links` delivers to Dart instead, because Flutter's path pushes the link as a
  route and drops the host along the way.
- **Release error screens don't leak internals.** `ErrorWidget.builder` shows the raw
  exception in debug, and a plain "Something went wrong" with a route home in release.

## Known limitations

- Web, macOS, Windows and Linux are not configured — `DefaultFirebaseOptions` throws on
  those targets.
- Live tracking polls rather than streaming; a socket or SSE channel would cut both
  latency and battery use.
- The Dart-side Maps key ships inside the client, which no key restriction can fully
  protect. Proxying those calls through the backend is the real fix.
- Localisation covers the framework delegates and an app-level language switch; not every
  string is externalised yet.

## License

No licence file is present, which under default copyright means all rights are reserved
and nobody else may reuse this code. If you intend it to be reusable, add a `LICENSE`
file — MIT or Apache-2.0 are the usual choices for a portfolio project.
