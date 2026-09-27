import java.util.Properties

plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ── Google Maps key (map rendering) ──────────────────────────────────────────
// Read from android/local.properties, which is gitignored — deliberately NOT
// from gradle.properties, which is committed. Falls back to a Gradle property
// and then an environment variable so CI can inject it without a file.
//
// There is no default. A missing key fails the build loudly rather than
// shipping a placeholder that renders a blank grey map at runtime.
//
// The Dart side reads its own value via --dart-define=GOOGLE_MAPS_KEY=... — see
// the note on Env.googleMapsKey in lib/core/env.dart.
val localProperties = Properties()
rootProject.file("local.properties").takeIf { it.exists() }?.inputStream()
    ?.use { localProperties.load(it) }

val googleMapsApiKey: String =
    listOf(
        localProperties.getProperty("GOOGLE_MAPS_API_KEY"),
        project.findProperty("GOOGLE_MAPS_API_KEY") as String?,
        System.getenv("GOOGLE_MAPS_API_KEY"),
    ).firstOrNull { !it.isNullOrBlank() }
        ?: throw GradleException(
            "GOOGLE_MAPS_API_KEY is missing. Set it in android/local.properties " +
                "(see android/local.properties.example), or pass " +
                "-PGOOGLE_MAPS_API_KEY=... / set the GOOGLE_MAPS_API_KEY " +
                "environment variable on CI."
        )

// ── Release signing ──────────────────────────────────────────────────────────
// Populated from android/key.properties, which is gitignored and must never be
// committed. When that file is absent — the app is still in development and
// release APKs only go to testers — the release build is signed with this
// machine's debug keystore so it can be installed at all. An unsigned APK is
// refused by every device ("package appears to be invalid").
//
// A debug-signed release cannot be published to Play. Before the first Play
// upload, create key.properties from android/key.properties.example; testers
// will then have to uninstall the debug-signed build once, since Android will
// not update an app across signing keys.
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
val hasReleaseKeystore = keystorePropertiesFile.exists()

if (hasReleaseKeystore) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }

    val missing = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
        .filter { keystoreProperties.getProperty(it).isNullOrBlank() }

    if (missing.isNotEmpty()) {
        throw GradleException(
            "android/key.properties is present but incomplete. Missing: " +
                "${missing.joinToString(", ")}. " +
                "See android/key.properties.example for the expected keys."
        )
    }
} else {
    logger.warn(
        "\n" +
            "⚠  android/key.properties not found — the RELEASE build is signed with the\n" +
            "   DEBUG keystore. Fine for testers; it cannot be published to Play. Create\n" +
            "   key.properties from android/key.properties.example before publishing.\n"
    )
}

android {
    namespace = "com.karthik.myride"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // ✅ Required by flutter_local_notifications
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "com.karthik.myride"
        manifestPlaceholders["GOOGLE_MAPS_API_KEY"] = googleMapsApiKey
        // ✅ FCM requires minSdk 21
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // Debug keystore when no release keystore is configured — see the
            // note on release signing at the top of this file.
            signingConfig =
                if (hasReleaseKeystore) signingConfigs.getByName("release")
                else signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    // ✅ Required for flutter_local_notifications (Java 8+ API backport)
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")

    // FCM
    implementation("com.google.firebase:firebase-messaging:24.0.0")

    // Location
    implementation("com.google.android.gms:play-services-location:21.3.0")

    // Ride background service.
    //
    // work-runtime-ktx is the fallback path only: it runs a degraded poll when
    // Android 12+ refuses the foreground service start (see
    // RideServiceController). The service's own loop does not use WorkManager —
    // periodic work has a 15-minute floor, which is useless for a ride that
    // changes phase in seconds — it uses a scoped wake lock and coroutines.
    //
    // Coroutines arrive transitively with work-runtime-ktx, but the service
    // depends on them directly, so they are declared directly.
    implementation("androidx.work:work-runtime-ktx:2.10.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
}
