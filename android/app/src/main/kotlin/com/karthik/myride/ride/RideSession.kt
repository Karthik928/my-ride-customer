package com.karthik.myride.ride

import java.util.concurrent.atomic.AtomicReference

/**
 * The credentials and ride identity the service needs, handed over by Flutter
 * **while the app is still in the foreground**.
 *
 * This is the "pre-arm" half of the start sequence, and it exists for a specific
 * reason. Reading the auth token on the Dart side is asynchronous
 * (`StorageService.getToken()` awaits `SharedPreferences.getInstance()`), and
 * `Env.baseUrl` has to cross the channel too. Doing that work *inside*
 * `didChangeAppLifecycleState` would put at least one await between the
 * lifecycle callback and `startForegroundService()` — and that await is enough
 * to land the start call outside the window where Android still counts the app
 * as foreground, which is what throws `ForegroundServiceStartNotAllowedException`
 * on API 31+.
 *
 * So: arm early with everything needed, then the `paused` handler is a single
 * synchronous hop that starts the service immediately.
 *
 * Deliberately in-memory only. The token is already persisted by Flutter; a
 * second copy on disk would be one more place to leak it from, and the session
 * is re-armed on every app launch anyway.
 */
object RideSession {

    data class Credentials(
        val baseUrl: String,
        val token: String,
        val rideId: String,
        /** How many pickups after the first the driver has reached — see
         *  [StopProgress]. Seeded by Flutter, moved on by the service. */
        val pickupsReached: Int = 0,
    )

    private val current = AtomicReference<Credentials?>(null)

    /** Background poll cadence. Deliberately slower than the foreground screens
     *  (3s on the matching radar, 5s on live tracking): nobody is watching a map,
     *  and this only has to keep a notification honest and catch the transition
     *  into and out of a ride. */
    const val POLL_INTERVAL_MS = 10_000L

    /** Request ceiling, kept well under [POLL_INTERVAL_MS] so a stalled request
     *  can never outlive its own tick and stack attempts up. */
    const val REQUEST_TIMEOUT_MS = 8_000

    /**
     * Consecutive failures tolerated before the service gives up and stops.
     *
     * A poll that fails is a network blip, not the end of a ride — the same
     * reading the Dart poller takes. But a service that polls a dead link
     * forever is just battery burn, so there is a ceiling.
     */
    const val MAX_CONSECUTIVE_FAILURES = 12

    fun arm(credentials: Credentials) {
        // Flutter re-arms on every poll, and can do so with a pickup count that
        // has not yet caught up with one moved on here while the app was away.
        // For the same ride, the count is never lowered.
        current.updateAndGet { previous ->
            if (previous != null &&
                previous.rideId == credentials.rideId &&
                previous.pickupsReached > credentials.pickupsReached
            ) {
                credentials.copy(pickupsReached = previous.pickupsReached)
            } else {
                credentials
            }
        }
    }

    /**
     * Moves the armed ride's pickup count on to [count], if that is further.
     * Returns the count now held — [count] itself when nothing is armed.
     */
    fun recordPickupsReached(count: Int): Int {
        val updated = current.updateAndGet { c ->
            if (c == null || count <= c.pickupsReached) c else c.copy(pickupsReached = count)
        }
        return updated?.pickupsReached ?: count
    }

    fun disarm() {
        current.set(null)
    }

    fun peek(): Credentials? = current.get()

    val isArmed: Boolean get() = current.get() != null
}
