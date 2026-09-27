# App-level R8 rules. The Flutter Gradle plugin turns R8 on for every release
# build and picks this file up automatically when it exists — there is no
# proguardFiles() line for it in build.gradle.kts.

# ── WorkManager's Room database ─────────────────────────────────────────────
# WorkManagerInitializer runs from androidx.startup's content provider, before
# any Activity, and asks Room for WorkDatabase_Impl by reflection through its
# no-arg constructor.
#
# room-runtime 2.6.1 (pulled in by work-runtime-ktx 2.10.0) keeps the class
# with `-keep class * extends androidx.room.RoomDatabase` and nothing else.
# Under R8 full mode — the AGP default since 8.0 — a class-only -keep no longer
# keeps the implicit default constructor, so it was stripped and every release
# launch died with:
#   NoSuchMethodException: androidx.work.impl.WorkDatabase_Impl.<init> []
#
# Room 2.7+ ships this constructor rule itself; this can go once Room is bumped.
-keep class * extends androidx.room.RoomDatabase {
    <init>();
}
