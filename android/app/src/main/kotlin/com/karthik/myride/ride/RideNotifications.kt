package com.karthik.myride.ride

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.karthik.myride.MainActivity
import java.text.NumberFormat
import java.util.Locale
import kotlin.math.roundToInt
import kotlin.math.roundToLong

/**
 * The persistent notification the foreground service runs behind, and the words
 * on it.
 *
 * Its own channel, separate from FCM's `high_importance_channel`: this one is
 * `IMPORTANCE_LOW`, so it sits silently in the shade and updating it every poll
 * does not buzz the rider's pocket ten times a minute.
 *
 * What the copy may and may not claim is constrained by what the API actually
 * returns — see the note on [RideSnapshot]. In short: there is no time-to-pickup
 * field anywhere in the response, and `distance`/`duration` are whole-trip
 * totals fixed at booking rather than a live remaining-journey estimate. Neither
 * is presented as something it is not.
 */
object RideNotifications {

    const val CHANNEL_ID = "ride_tracking_channel"
    const val NOTIFICATION_ID = 4711

    private const val CHANNEL_NAME = "Ride in progress"
    private const val CHANNEL_DESCRIPTION =
        "Keeps your ride up to date while the app is in the background."

    /** Longest address allowed in the body before it is cut. The captured drop
     *  address was 124 characters, which swamped everything else on the line. */
    private const val MAX_ADDRESS_CHARS = 46

    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return

        val channel = NotificationChannel(
            CHANNEL_ID,
            CHANNEL_NAME,
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = CHANNEL_DESCRIPTION
            setShowBadge(false)
            enableVibration(false)
            setSound(null, null)
        }
        manager.createNotificationChannel(channel)
    }

    /**
     * The notification shown before the first poll has come back.
     *
     * `startForeground` has to be called within a few seconds of the service
     * starting, which is well before any network round trip can finish — so
     * there is always a first notification with nothing in it yet.
     */
    fun placeholder(context: Context): Notification =
        build(context, title = "Your ride", body = "Keeping your ride up to date…")

    fun forSnapshot(context: Context, snapshot: RideSnapshot): Notification =
        build(context, title = titleFor(snapshot), body = bodyFor(snapshot))

    /**
     * Exactly what this snapshot would put on screen.
     *
     * The service re-posts the notification only when this changes. Comparing
     * the rendered words beats comparing the fields they came from: the body now
     * draws on distance, fares, staleness and the city name as well as status,
     * and a hand-maintained field list is one forgotten line away from a
     * notification that silently stops updating.
     */
    fun digest(snapshot: RideSnapshot): String =
        titleFor(snapshot) + "\n" + bodyFor(snapshot)

    private fun build(context: Context, title: String, body: String): Notification {
        val openApp = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        return NotificationCompat.Builder(context, CHANNEL_ID)
            // The app logo, as every MyRide notification shows it.
            .setSmallIcon(com.karthik.myride.R.drawable.ic_notification)
            .setColor(ContextCompat.getColor(context, com.karthik.myride.R.color.notification_color))
            .setContentTitle(title)
            .setContentText(body.lineSequence().first())
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setContentIntent(openApp)
            .setOngoing(true)
            .setSilent(true)
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
    }

    private fun titleFor(snapshot: RideSnapshot): String {
        val noun = if (snapshot.category.isParcel) "parcel" else "ride"
        return when (snapshot.status) {
            RideStatus.SEARCHING -> "Finding a driver"
            RideStatus.DRIVER_ASSIGNED -> "Driver on the way"
            RideStatus.DRIVER_ARRIVED -> "Driver has arrived"
            RideStatus.ONGOING ->
                if (snapshot.category.isParcel) "Parcel on its way" else "Trip in progress"
            RideStatus.COMPLETED -> "Ride completed"
            RideStatus.CANCELLED -> "Ride cancelled"
            // Live, just not a phase this build knows the name of.
            RideStatus.UNKNOWN -> "Your $noun"
        }
    }

    private fun bodyFor(snapshot: RideSnapshot): String {
        val driver = snapshot.driverName.ifBlank { "Your driver" }
        val vehicle = listOf(snapshot.vehicleName, snapshot.vehicleNumber)
            .filter { it.isNotBlank() }
            .joinToString(" · ")

        return when (snapshot.status) {
            RideStatus.SEARCHING -> lines(
                if (snapshot.category.isParcel) "Looking for a driver for your parcel"
                else "Looking for a driver near you",
                // Both are quoted at booking, so they should be on the record
                // before a driver exists — but that is inference from a
                // DRIVER_ASSIGNED capture, not something a SEARCHING payload has
                // confirmed. Guarded on being present and positive, so if they
                // turn out to be absent the line simply does not appear.
                tripSummary(snapshot),
            )

            RideStatus.DRIVER_ASSIGNED -> lines(
                "$driver is heading to your pickup",
                // Distance only. There is no time-to-pickup field anywhere in
                // the response, and dividing this by an assumed speed would be
                // a number the app invented, visibly wrong in traffic.
                pickupDistanceLine(snapshot),
                vehicle,
            )

            RideStatus.DRIVER_ARRIVED -> lines(
                "$driver is waiting at your pickup",
                if (snapshot.otp.isNotBlank()) "Share OTP ${snapshot.otp}" else "",
                vehicle,
            )

            RideStatus.ONGOING -> {
                // Labelled as the trip total, which is what `distance` and
                // `duration` are: booking-time figures that do not move as the
                // driver does. The tracking screen's live "To Drop" readout is
                // a Google Directions call this service does not make, so
                // framing these as time remaining would be a claim the data
                // cannot support.
                val total = tripSummary(snapshot)
                    .takeIf { it.isNotBlank() }
                    ?.let { "Trip total: $it" }
                    .orEmpty()
                val nextPickup = snapshot.nextExtraPickup
                if (nextPickup != null) {
                    // A ride with more than one pickup collects the rest before
                    // it heads for the drop.
                    lines(
                        "On the way to pickup ${snapshot.pickupsReached + 2}",
                        truncate(nextPickup.address, MAX_ADDRESS_CHARS),
                        total,
                    )
                } else {
                    lines("On the way to ${destinationLabel(snapshot)}", total)
                }
            }

            RideStatus.COMPLETED -> lines(
                settledFare(snapshot)
                    ?.let { "Fare $it" }
                    ?: "Open the app to see your receipt",
            )

            RideStatus.CANCELLED ->
                snapshot.cancellationReason.ifBlank { "This ride was cancelled" }

            RideStatus.UNKNOWN -> "Tap to open your ride"
        }
    }

    // ── Line assembly ────────────────────────────────────────────────────

    /** Joins the non-empty parts, so an absent field leaves no blank line. */
    private fun lines(vararg parts: String): String =
        parts.filter { it.isNotBlank() }.joinToString("\n")

    /**
     * Distance to pickup, or a note about the position being old.
     *
     * Gated on driver-position freshness: `driverPickupDistance` is refreshed by
     * the same driver-side updates that move `currentDriverLocation`, so when
     * one is stale the other is too, and a frozen figure presented flatly reads
     * as a driver who has stopped moving.
     *
     * Hedged with "about" on purpose. In the captured payload the field read
     * 0.276 km while the driver's own coordinates put them 1.2 m from the pickup
     * — a 224x disagreement within one response — so it is either road-network
     * distance or is not recomputed per update. Until that is settled, the copy
     * does not promise precision it may not have.
     */
    private fun pickupDistanceLine(snapshot: RideSnapshot): String {
        if (snapshot.isDriverLocationStale) {
            val age = formatAge(snapshot.driverLocationAgeMs)
            return if (age.isBlank()) "" else "Driver location updated $age ago"
        }
        val km = snapshot.driverPickupDistanceKm
        if (km <= 0) return ""
        // "away", not "from your pickup" — the line above already said pickup,
        // and the pair read "heading to your pickup / 280 m from your pickup".
        return "About ${formatKm(km)} away"
    }

    /**
     * Where the trip is headed, in as few characters as possible.
     *
     * For INTERCITY the city name is far better than the address — the captured
     * drop address ran to 124 characters. But `dropCity` was null in that same
     * INTERCITY payload while `pickupCity` was set, so this cannot rely on it
     * being there and falls back to the truncated address.
     */
    private fun destinationLabel(snapshot: RideSnapshot): String {
        if (snapshot.category == RideCategory.INTERCITY && snapshot.dropCity.isNotBlank()) {
            return snapshot.dropCity.replaceFirstChar { it.titlecase(Locale.getDefault()) }
        }
        val address = snapshot.dropAddress
        if (address.isBlank()) return "your destination"
        return truncate(address, MAX_ADDRESS_CHARS)
    }

    /** "83.6 km · about 1 hr 40 min", dropping either half if it is missing. */
    private fun tripSummary(snapshot: RideSnapshot): String {
        val distance = snapshot.tripDistanceKm.takeIf { it > 0 }?.let { formatKm(it) }.orEmpty()
        val duration = snapshot.tripDurationMinutes
            .takeIf { it > 0 }
            ?.let { "about ${formatMinutes(it)}" }
            .orEmpty()
        val fare = if (snapshot.status == RideStatus.SEARCHING) {
            quotedFare(snapshot)?.let { it } ?: ""
        } else {
            ""
        }
        return listOf(distance, duration, fare)
            .filter { it.isNotBlank() }
            .joinToString(" · ")
    }

    /** What the rider was quoted. Null when nothing usable is on the record. */
    private fun quotedFare(snapshot: RideSnapshot): String? =
        snapshot.estimatedFare.takeIf { it > 0 }?.let { formatRupees(it) }
            ?: snapshot.fareDisplay.takeIf { it.isNotBlank() }?.let { prefixRupee(it) }

    /**
     * What the ride actually cost.
     *
     * `finalFare` is null until the ride completes, so it is tried first and the
     * quoted figures stand in only while it is absent.
     */
    private fun settledFare(snapshot: RideSnapshot): String? =
        snapshot.finalFare.takeIf { it > 0 }?.let { formatRupees(it) }
            ?: snapshot.fareDisplay.takeIf { it.isNotBlank() }?.let { prefixRupee(it) }
            ?: snapshot.estimatedFare.takeIf { it > 0 }?.let { formatRupees(it) }

    // ── Formatting ───────────────────────────────────────────────────────

    /**
     * Metres below a kilometre, kilometres above it.
     *
     * No existing convention to follow: `driverPickupDistance` is not read
     * anywhere in the Flutter app, so nothing established a format. The tracking
     * screen's `_fmtDist` is always `x.x km`, which would render a driver 276 m
     * away as "0.3 km" — fine in a stat tile, poor in a sentence.
     */
    private fun formatKm(km: Double): String {
        if (km < 1.0) {
            val metres = (km * 1000).roundToLong()
            // To the nearest 10 m: the underlying fix is not accurate enough to
            // justify a single-metre reading.
            val rounded = ((metres + 5) / 10) * 10
            return "${rounded.coerceAtLeast(10)} m"
        }
        return "${String.format(Locale.US, "%.1f", km)} km"
    }

    /** "45 min", or "1 hr 40 min" once it passes an hour. */
    private fun formatMinutes(minutes: Double): String {
        val total = minutes.roundToInt().coerceAtLeast(1)
        if (total < 60) return "$total min"
        val hours = total / 60
        val rest = total % 60
        return if (rest == 0) "$hours hr" else "$hours hr $rest min"
    }

    /** "3 min", "2 hr" — coarse on purpose; it only has to convey "not now". */
    private fun formatAge(ageMs: Long): String {
        if (ageMs <= 0) return ""
        val minutes = ageMs / 60_000
        return when {
            minutes < 1 -> "less than a minute"
            minutes < 60 -> "$minutes min"
            else -> "${minutes / 60} hr"
        }
    }

    /** Indian digit grouping: 1429 becomes "₹1,429". */
    private fun formatRupees(amount: Double): String {
        val format = NumberFormat.getIntegerInstance(Locale("en", "IN"))
        return "₹${format.format(amount.roundToLong())}"
    }

    /**
     * `fareDisplay` arrives as a bare string ("1429").
     *
     * Re-formatted through [formatRupees] when it parses as a number, so a fare
     * read from this field and one read from `finalFare` cannot render
     * differently — "₹1429" next to "₹1,429" depending only on which field
     * happened to be populated. Non-numeric values pass through with just the
     * symbol, since the backend may one day send something already formatted.
     */
    private fun prefixRupee(raw: String): String {
        if (raw.startsWith("₹")) return raw
        val numeric = raw.replace(",", "").toDoubleOrNull()
        return if (numeric != null) formatRupees(numeric) else "₹$raw"
    }

    /** Cuts at a word boundary where there is one nearby, so a truncated address
     *  does not end mid-word. */
    private fun truncate(text: String, max: Int): String {
        if (text.length <= max) return text
        val hard = text.take(max)
        val lastSpace = hard.lastIndexOf(' ')
        val body = if (lastSpace >= max - 12) hard.take(lastSpace) else hard
        return body.trimEnd(' ', ',', '.', '-') + "…"
    }
}
