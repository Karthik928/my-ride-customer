package com.karthik.myride.ride

import android.app.ForegroundServiceStartNotAllowedException
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import androidx.annotation.RequiresApi
import androidx.core.content.ContextCompat

/**
 * Start and stop, with the Android 12+ refusal handled in one place.
 *
 * Everything here has to stay synchronous. The whole point of arming the session
 * ahead of time is that the `paused` handler can reach `startForegroundService()`
 * without an intervening suspension — introduce an await in this path and the
 * refusal it is written to avoid becomes likely again.
 */
object RideServiceController {

    private const val TAG = "RideServiceController"

    enum class StartOutcome {
        /** The foreground service is running. */
        STARTED,

        /** Android refused the start; the WorkManager fallback is polling. */
        FELL_BACK,

        /** Nothing to do — no ride armed. */
        NOT_ARMED,
    }

    fun start(context: Context): StartOutcome {
        if (!RideSession.isArmed) {
            Log.w(TAG, "start() with no armed session — ignoring.")
            return StartOutcome.NOT_ARMED
        }

        val app = context.applicationContext
        val intent = Intent(app, RideLifecycleService::class.java)

        return try {
            ContextCompat.startForegroundService(app, intent)
            // A previous refusal may have left the fallback looping.
            RideFallbackWorker.cancel(app)
            StartOutcome.STARTED
        } catch (e: Exception) {
            val why = if (isStartRefusal(e)) "refused" else "failed"
            Log.w(TAG, "Foreground start $why — falling back to WorkManager.", e)
            RideFallbackWorker.enqueueNow(app)
            StartOutcome.FELL_BACK
        }
    }

    /**
     * Whether this was Android declining the start rather than something else
     * going wrong.
     *
     * The type check sits behind its own API-gated function on purpose:
     * `ForegroundServiceStartNotAllowedException` only exists from API 31, and
     * naming it in a method that also runs on older devices invites the verifier
     * to resolve a class that is not there.
     */
    private fun isStartRefusal(e: Exception): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && isNotAllowed(e)

    @RequiresApi(Build.VERSION_CODES.S)
    private fun isNotAllowed(e: Exception): Boolean =
        e is ForegroundServiceStartNotAllowedException

    /**
     * Stops the service and the fallback both.
     *
     * Called when the app returns to the foreground — Flutter takes the ride
     * back from here — and when the ride ends. Safe to call when nothing is
     * running.
     */
    fun stop(context: Context) {
        val app = context.applicationContext
        app.stopService(Intent(app, RideLifecycleService::class.java))
        RideFallbackWorker.cancel(app)
    }
}
