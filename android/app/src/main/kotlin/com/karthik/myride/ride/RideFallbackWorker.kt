package com.karthik.myride.ride

import android.content.Context
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.OutOfQuotaPolicy
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import android.util.Log
import java.util.concurrent.TimeUnit

/**
 * The degraded path, for when `startForegroundService()` is refused.
 *
 * Android 12+ throws `ForegroundServiceStartNotAllowedException` if it judges
 * the app to be in the background at the moment of the call. The pre-arm design
 * (see [RideSession]) is what makes that unlikely — there is no async work
 * between the lifecycle callback and the start — but "unlikely" is not "never",
 * and OEM builds vary.
 *
 * When it happens, this keeps the ride from going completely dark: an expedited
 * one-shot that polls once, records what it saw, and re-enqueues itself. There
 * is no notification on this path and the cadence is at the system's discretion,
 * so it is strictly a fallback — it exists so a rider who reopens the app finds
 * current state rather than nothing.
 *
 * It stops itself the moment the ride ends, the session is disarmed, or the real
 * service takes over.
 */
class RideFallbackWorker(
    context: Context,
    params: WorkerParameters,
) : CoroutineWorker(context, params) {

    override suspend fun doWork(): Result {
        val credentials = RideSession.peek() ?: return Result.success()

        when (val result = ActiveRideClient.fetch(credentials)) {
            is ActiveRideClient.Result.Active -> {
                // Same pickup tracking as the service, so a stretch on this path
                // does not lose a pickup the driver reached meanwhile.
                val snapshot = StopProgress.track(result.snapshot)
                RideStateStore.write(applicationContext, snapshot)
                RideEvents.emitUpdate(snapshot)

                if (snapshot.status.isTerminal) {
                    RideStateStore.writeEnded(
                        applicationContext,
                        snapshot,
                        snapshot.status.name.lowercase(),
                    )
                    RideEvents.emitEnded(snapshot, snapshot.status.name.lowercase())
                    return Result.success()
                }
                enqueueNext(applicationContext)
            }

            ActiveRideClient.Result.NoActiveRide -> {
                RideEvents.emitEnded(null, "no_active_ride")
                return Result.success()
            }

            ActiveRideClient.Result.Unauthorized -> {
                RideEvents.emitError("unauthorized")
                return Result.success()
            }

            is ActiveRideClient.Result.Failed -> {
                Log.w(TAG, "Fallback poll failed: ${result.reason}")
                // WorkManager reruns a retry under its own backoff, which is the
                // right behaviour for a link that is down.
                return Result.retry()
            }
        }

        return Result.success()
    }

    companion object {
        private const val TAG = "RideFallbackWorker"
        const val WORK_NAME = "myride-ride-fallback-poll"

        /** Slower than the service loop: expedited quota is finite, and this is
         *  a stopgap rather than the intended path. */
        private const val FALLBACK_INTERVAL_SECONDS = 30L

        fun enqueueNext(context: Context) {
            val request = OneTimeWorkRequestBuilder<RideFallbackWorker>()
                .setInitialDelay(FALLBACK_INTERVAL_SECONDS, TimeUnit.SECONDS)
                .setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
                .build()

            WorkManager.getInstance(context).enqueueUniqueWork(
                WORK_NAME,
                ExistingWorkPolicy.REPLACE,
                request,
            )
        }

        /** Runs the first poll without waiting out the interval. */
        fun enqueueNow(context: Context) {
            val request = OneTimeWorkRequestBuilder<RideFallbackWorker>()
                .setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
                .build()

            WorkManager.getInstance(context).enqueueUniqueWork(
                WORK_NAME,
                ExistingWorkPolicy.REPLACE,
                request,
            )
        }

        fun cancel(context: Context) {
            WorkManager.getInstance(context).cancelUniqueWork(WORK_NAME)
        }
    }
}
