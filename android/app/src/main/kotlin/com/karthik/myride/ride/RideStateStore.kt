package com.karthik.myride.ride

import android.content.Context

/**
 * The last thing the service saw, on disk.
 *
 * The EventChannel is the live path and carries every tick, but it only works
 * while the Flutter engine is alive to receive on. This is the backstop for the
 * case the engine was torn down while the service kept running: on resume,
 * Flutter reads this once and starts from a state that matches the notification
 * the rider was just looking at, instead of a blank screen and a fresh poll.
 *
 * Its own preferences file, not Flutter's `FlutterSharedPreferences` — writing
 * into that one from native code means guessing at the plugin's key prefix and
 * backing store, which is an implementation detail that has already changed once.
 */
object RideStateStore {

    private const val PREFS = "myride_ride_background"
    private const val KEY_SNAPSHOT = "last_snapshot"
    private const val KEY_ENDED_REASON = "ended_reason"

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun write(context: Context, snapshot: RideSnapshot) {
        prefs(context).edit()
            .putString(KEY_SNAPSHOT, snapshot.toJson())
            .remove(KEY_ENDED_REASON)
            .apply()
    }

    /**
     * Records that the ride finished while the app was away, and why.
     *
     * Kept separate from the snapshot so a resume can tell "the ride ended"
     * apart from "the last poll happened to show a terminal status" — the first
     * needs the rider routed to a receipt or a cancellation notice, the second
     * might just be a stale read.
     */
    fun writeEnded(context: Context, snapshot: RideSnapshot, reason: String) {
        prefs(context).edit()
            .putString(KEY_SNAPSHOT, snapshot.toJson())
            .putString(KEY_ENDED_REASON, reason)
            .apply()
    }

    fun read(context: Context): Map<String, Any?>? {
        val p = prefs(context)
        val json = p.getString(KEY_SNAPSHOT, null) ?: return null
        val snapshot = RideSnapshot.fromJson(json) ?: return null
        return snapshot.toMap() + mapOf("endedReason" to p.getString(KEY_ENDED_REASON, null))
    }

    /** Called once Flutter has consumed the snapshot, so a later resume does not
     *  re-apply a ride that is long finished. */
    fun clear(context: Context) {
        prefs(context).edit().clear().apply()
    }
}
