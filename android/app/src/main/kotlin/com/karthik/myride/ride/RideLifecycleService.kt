package com.karthik.myride.ride

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Keeps the ride lifecycle moving while the app is backgrounded.
 *
 * Scope, as agreed: it polls `GET /api/customers/active-ride` and nothing else.
 * That one endpoint already carries pickup, drop, driver location, category and
 * the rest, so there is no reason for this service to touch GPS — which is why
 * it declares `dataSync` and not `location`, and why the app needs no background
 * location permission for any of this.
 *
 * Lifetime: started when Flutter reports `paused` with a ride in flight, stopped
 * when the app comes back to the foreground or the ride reaches a terminal
 * status. It does not outlive a swipe-kill, by design — `START_NOT_STICKY`, no
 * `onTaskRemoved`, no boot receiver. Nothing is lost by that: no ride state is
 * held here that `active-ride` will not hand back on the next app launch.
 */
class RideLifecycleService : Service() {

    private val supervisor = SupervisorJob()
    private val scope = CoroutineScope(Dispatchers.IO + supervisor)
    private var pollJob: Job? = null
    private var wakeLock: PowerManager.WakeLock? = null

    /** Last snapshot seen, kept so a restart can re-post a notification with
     *  real content rather than the placeholder. */
    private var lastPublished: RideSnapshot? = null

    /** The text of that notification, compared against each new render to decide
     *  whether re-posting is worth it. */
    private var lastDigest: String? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val credentials = RideSession.peek()
        if (credentials == null) {
            // Nothing armed — there is no token to poll with. Promote to
            // foreground first anyway: once startForegroundService() has been
            // called, Android requires startForeground() within a few seconds or
            // it kills the process with a ForegroundServiceDidNotStartInTime
            // crash, and that applies even on the path where we immediately
            // decide to stop.
            promoteToForeground()
            Log.w(TAG, "Started without an armed session; stopping.")
            stopSelf()
            return START_NOT_STICKY
        }

        promoteToForeground()
        acquireWakeLock()
        startPolling(credentials)
        return START_NOT_STICKY
    }

    private fun promoteToForeground() {
        RideNotifications.ensureChannel(this)
        val notification = lastPublished
            ?.let { RideNotifications.forSnapshot(this, it) }
            ?: RideNotifications.placeholder(this)

        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
        } else {
            0
        }

        ServiceCompat.startForeground(
            this,
            RideNotifications.NOTIFICATION_ID,
            notification,
            type,
        )
    }

    /**
     * A partial wake lock held for exactly as long as the service runs.
     *
     * A foreground service keeps the *process* alive but does not keep the CPU
     * awake, so with the screen off the poll loop's `delay()` would drift with
     * the device's sleep cycle and ride transitions would land late. This is the
     * "properly scoped wake lock" the design called for, rather than a
     * `Handler`/`Timer` that Doze is free to stall.
     *
     * The timeout is a safety ceiling, not the intended lifetime: it only
     * matters if the service somehow outlives its own stop path.
     */
    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val power = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
        wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG).apply {
            setReferenceCounted(false)
            acquire(WAKE_LOCK_TIMEOUT_MS)
        }
    }

    private fun releaseWakeLock() {
        wakeLock?.let { if (it.isHeld) runCatching { it.release() } }
        wakeLock = null
    }

    private fun startPolling(credentials: RideSession.Credentials) {
        if (pollJob?.isActive == true) return

        pollJob = scope.launch {
            var consecutiveFailures = 0

            while (isActive) {
                when (val result = ActiveRideClient.fetch(credentials)) {
                    is ActiveRideClient.Result.Active -> {
                        consecutiveFailures = 0
                        // Moved on past any extra pickup the driver has reached,
                        // so the notification names the leg actually being driven.
                        val snapshot = StopProgress.track(result.snapshot)

                        RideStateStore.write(this@RideLifecycleService, snapshot)
                        publish(snapshot)
                        RideEvents.emitUpdate(snapshot)

                        if (snapshot.status.isTerminal) {
                            finish(snapshot, snapshot.status.name.lowercase())
                            return@launch
                        }
                    }

                    // The ride left the active set. Unlike the Dart poller, this
                    // does not go looking for how it ended — that resolution
                    // needs the navigator and the receipt flow, both of which
                    // are Flutter's. Record it, say so, and let the app work it
                    // out when it is next opened.
                    ActiveRideClient.Result.NoActiveRide -> {
                        consecutiveFailures = 0
                        finish(lastPublished, "no_active_ride")
                        return@launch
                    }

                    ActiveRideClient.Result.Unauthorized -> {
                        RideEvents.emitError("unauthorized")
                        stopWith("session expired")
                        return@launch
                    }

                    is ActiveRideClient.Result.Failed -> {
                        consecutiveFailures++
                        Log.w(TAG, "Poll failed ($consecutiveFailures): ${result.reason}")
                        if (consecutiveFailures >= RideSession.MAX_CONSECUTIVE_FAILURES) {
                            RideEvents.emitError("network")
                            stopWith("too many consecutive failures")
                            return@launch
                        }
                    }
                }

                delay(RideSession.POLL_INTERVAL_MS)
            }
        }
    }

    /** Updates the notification, but only when something a rider would actually
     *  see has moved. */
    private fun publish(snapshot: RideSnapshot) {
        // Compared on the rendered text rather than on a list of fields: the
        // body draws on distance, fares, position staleness and the destination
        // name as well as status, and enumerating those here means every new
        // line added to the copy is one that can silently fail to refresh.
        val digest = RideNotifications.digest(snapshot)
        val changed = digest != lastDigest

        lastPublished = snapshot
        lastDigest = digest
        if (!changed) return

        NotificationManagerCompat.from(this).apply {
            if (areNotificationsEnabled()) {
                notify(
                    RideNotifications.NOTIFICATION_ID,
                    RideNotifications.forSnapshot(this@RideLifecycleService, snapshot),
                )
            }
        }
    }

    private fun finish(snapshot: RideSnapshot?, reason: String) {
        snapshot?.let { RideStateStore.writeEnded(this, it, reason) }
        RideEvents.emitEnded(snapshot, reason)
        stopWith("ride ended: $reason")
    }

    private fun stopWith(why: String) {
        Log.i(TAG, "Stopping — $why")
        // The notification goes with the service: leaving a "trip in progress"
        // card in the shade after the trip is over is worse than showing nothing.
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    /**
     * API 35+ caps a `dataSync` foreground service at six hours in any 24, then
     * calls this. Not stopping here is an ANR, so stop.
     *
     * In practice a backgrounded ride will not come close — the service only
     * runs while the app is away and stops the moment it is reopened. The
     * ceiling is cumulative across a day, though, so a rider taking trips all
     * day could reach it, and this is what keeps that from becoming a crash.
     */
    override fun onTimeout(startId: Int, fgsType: Int) {
        Log.w(TAG, "Foreground service timed out (type=$fgsType) — stopping.")
        RideEvents.emitError("fgs_timeout")
        stopWith("foreground service timeout")
    }

    override fun onDestroy() {
        pollJob?.cancel()
        pollJob = null
        releaseWakeLock()
        scope.cancel()
        super.onDestroy()
    }

    companion object {
        private const val TAG = "RideLifecycleService"
        private const val WAKE_LOCK_TAG = "myride:ride-lifecycle"

        /** Ceiling only — the service releases this in `onDestroy` long before. */
        private const val WAKE_LOCK_TIMEOUT_MS = 2 * 60 * 60 * 1000L
    }
}
