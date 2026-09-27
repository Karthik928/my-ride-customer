package com.karthik.myride.ride

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.format.DateTimeParseException

/**
 * One poll's worth of ride state, parsed out of `GET /api/customers/active-ride`.
 *
 * Field names are taken from a captured response and cross-checked against what
 * the Dart side already reads — see `_DriverInfo.fromActiveRide` and `_applyRide`
 * in `lib/screens/live_tracking_screen.dart`. Anything this class cannot find is
 * left at its default rather than defended against: the notification degrades to
 * a less specific line, which is always better than the service dying on a
 * response shape that shifted.
 *
 * Note on what the numbers mean, because two of them are easy to misread:
 *
 *  * [tripDistanceKm] / [tripDurationMinutes] come from `distance` and
 *    `duration`, and are **whole-trip totals fixed at booking** — not a live ETA.
 *    A captured payload had `distance: 83.559` against a 61.7 km straight line
 *    (a normal road-winding ratio for the full trip) and `duration: 100`, i.e.
 *    50 km/h over the whole journey. The live "To Pickup" / "To Drop" figures the
 *    tracking screen shows are not these: it overwrites them with a Google
 *    Directions call from the driver's current position (`_drawRoute`). This
 *    service makes no Directions calls, so it must not present these two as a
 *    live ETA.
 *
 *  * [driverPickupDistanceKm] comes from `driverPickupDistance`. Treat with
 *    care: in the captured payload it read 0.276 km while the driver's own
 *    `currentDriverLocation` was 1.2 m from the pickup coordinate — a 224x
 *    disagreement inside a single response. It is either road-network distance
 *    or is not recomputed as the driver moves; one sample cannot tell which.
 */
data class RideSnapshot(
    val rideId: String = "",
    val status: RideStatus = RideStatus.UNKNOWN,
    val category: RideCategory = RideCategory.UNKNOWN,
    val pickupStatus: String = "",
    val otp: String = "",
    val driverName: String = "",
    val driverPhone: String = "",
    val vehicleName: String = "",
    val vehicleNumber: String = "",
    val driverLat: Double = 0.0,
    val driverLng: Double = 0.0,
    val bearing: Double = 0.0,
    val pickupAddress: String = "",
    val dropAddress: String = "",
    val cancellationReason: String = "",

    // ── Added for richer notifications ────────────────────────────────────
    /** `distance`: whole-trip road distance in km, fixed at booking. */
    val tripDistanceKm: Double = 0.0,
    /** `duration`: whole-trip duration in minutes, fixed at booking. */
    val tripDurationMinutes: Double = 0.0,
    /** `driverPickupDistance` in km. See the class note before trusting it. */
    val driverPickupDistanceKm: Double = 0.0,
    val estimatedFare: Double = 0.0,
    /** `finalFare` — null until the ride completes, so 0 means "not settled". */
    val finalFare: Double = 0.0,
    /** `fareDisplay` — the backend's own pre-formatted amount, e.g. "1429". */
    val fareDisplay: String = "",
    val pickupCity: String = "",
    val dropCity: String = "",

    // ── Multiple pickups ──────────────────────────────────────────────────
    /** The first pickup's position, from `pickup.location`. Null when absent. */
    val firstPickup: RideStop? = null,
    /**
     * Pickups after the first, in the order the driver collects them —
     * `pickupPoints` without its first entry, which is the pickup itself.
     * Empty on a single-pickup ride. Not persisted: of this, only
     * [pickupsReached] crosses to Flutter.
     */
    val extraPickups: List<RideStop> = emptyList(),
    /** How many of [extraPickups] the driver has reached — see [StopProgress]. */
    val pickupsReached: Int = 0,

    // ── Driver-position freshness ─────────────────────────────────────────
    /** `currentDriverLocation.updatedAt` as epoch millis; 0 when absent. */
    val driverLocationUpdatedAt: Long = 0L,
    /**
     * How old the driver position was when the server answered, in millis, or
     * -1 when it could not be worked out.
     *
     * Computed at parse time against the server's own clock (the HTTP `Date`
     * header) rather than the handset's. Comparing a server timestamp to
     * `System.currentTimeMillis()` would fold the device's clock skew into the
     * answer, and a handset a few minutes out would mark every position stale.
     */
    val driverLocationAgeMs: Long = -1L,

    /** Wall-clock millis of the poll this snapshot came from. */
    val observedAt: Long = System.currentTimeMillis(),
) {
    val hasDriverLocation: Boolean get() = driverLat != 0.0 || driverLng != 0.0

    /** The rider is aboard — the same reading as `_isPickedUp` on the Dart
     *  side, which takes either field as proof. */
    val isUnderway: Boolean
        get() = status == RideStatus.ONGOING || pickupStatus.equals("PICKED_UP", ignoreCase = true)

    /** The pickup the car is heading to after the first, once under way. Null
     *  on a single-pickup ride, and once every pickup has been reached. */
    val nextExtraPickup: RideStop?
        get() = if (isUnderway) extraPickups.getOrNull(pickupsReached) else null

    /**
     * The driver's position is too old to present as where they are now.
     *
     * Unknown age is deliberately *not* stale: the `Date` header or the
     * timestamp can be missing on a proxy, and silently dropping the distance
     * line for every rider on that path would be worse than showing a figure
     * that is usually fine.
     */
    val isDriverLocationStale: Boolean
        get() = driverLocationAgeMs >= 0 && driverLocationAgeMs >= STALE_AFTER_MS

    /** What crosses the EventChannel, and what is persisted for a resume read. */
    fun toMap(): Map<String, Any?> = mapOf(
        "rideId" to rideId,
        "status" to status.name,
        "category" to category.name,
        "pickupStatus" to pickupStatus,
        "otp" to otp,
        "driverName" to driverName,
        "driverPhone" to driverPhone,
        "vehicleName" to vehicleName,
        "vehicleNumber" to vehicleNumber,
        "driverLat" to driverLat,
        "driverLng" to driverLng,
        "bearing" to bearing,
        "pickupAddress" to pickupAddress,
        "dropAddress" to dropAddress,
        "cancellationReason" to cancellationReason,
        "tripDistanceKm" to tripDistanceKm,
        "tripDurationMinutes" to tripDurationMinutes,
        "driverPickupDistanceKm" to driverPickupDistanceKm,
        "estimatedFare" to estimatedFare,
        "finalFare" to finalFare,
        "fareDisplay" to fareDisplay,
        "pickupCity" to pickupCity,
        "dropCity" to dropCity,
        "pickupsReached" to pickupsReached,
        "driverLocationUpdatedAt" to driverLocationUpdatedAt,
        "driverLocationAgeMs" to driverLocationAgeMs,
        "observedAt" to observedAt,
    )

    fun toJson(): String = JSONObject().apply {
        toMap().forEach { (k, v) -> put(k, v ?: JSONObject.NULL) }
    }.toString()

    companion object {
        /**
         * How old a driver position may be before the notification stops
         * presenting it as current.
         *
         * The tracking screen's own `_staleAfter` is 12s, but that measures
         * something different — how long since *this client* last got a good
         * poll, against a 5s interval. This measures how old the *server* says
         * the driver's position is, and the service polls every 10s, so 12s
         * here would flag a position that is merely one tick behind. 45s is two
         * background ticks plus room for a driver handset with a patchy signal.
         */
        const val STALE_AFTER_MS = 45_000L

        /**
         * Pulls the first ride out of an `active-ride` response body.
         *
         * [serverNowMillis] is the server's clock at the moment it answered,
         * from the HTTP `Date` header; pass 0 when it is unavailable and driver
         * position age is reported as unknown rather than guessed.
         *
         * Returns null when the body parses but carries no ride — which is how
         * the endpoint says "this rider has nothing active", and is a real
         * answer, not a failure. The caller reads that as the ride having ended.
         */
        fun fromResponseBody(body: String, serverNowMillis: Long = 0L): RideSnapshot? {
            val root = runCatching { JSONObject(body) }.getOrNull() ?: return null
            val ride = firstRide(root.opt("data")) ?: return null
            return fromRide(ride, serverNowMillis)
        }

        /** `data` is a list on this endpoint, but tolerate a bare object too. */
        private fun firstRide(data: Any?): JSONObject? = when (data) {
            is JSONArray -> if (data.length() > 0) data.optJSONObject(0) else null
            is JSONObject -> data
            else -> null
        }

        /**
         * Reads a string field, treating JSON `null` as absent.
         *
         * `optString` cannot be used directly. Android stores a JSON `null` as
         * the `JSONObject.NULL` sentinel, whose `toString()` is `"null"`, so
         * `optString("cancellationReason")` on a null field hands back the
         * four-character string "null" rather than "". That reached the
         * cancelled-ride notification verbatim, and `cancellationReason` is null
         * on every ride that has not been cancelled.
         */
        private fun JSONObject?.str(name: String): String {
            if (this == null || isNull(name)) return ""
            return optString(name).trim()
        }

        private fun fromRide(ride: JSONObject, serverNowMillis: Long): RideSnapshot {
            val driver = ride.optJSONObject("driverId")
            val vehicle = ride.optJSONObject("vehicleId")
            val current = ride.optJSONObject("currentDriverLocation")

            // GeoJSON order is [lng, lat] — the same fallback the Dart side uses
            // when `currentDriverLocation` is absent.
            val coords = driver?.optJSONObject("location")?.optJSONArray("coordinates")
            val fallbackLng = coords?.optDouble(0, 0.0) ?: 0.0
            val fallbackLat = coords?.optDouble(1, 0.0) ?: 0.0

            // `currentDriverLocation.updatedAt` first; the driver record carries
            // its own `lastLocationUpdatedAt` as a second source.
            val updatedAt = parseIso(current.str("updatedAt"))
                .takeIf { it > 0 }
                ?: parseIso(driver.str("lastLocationUpdatedAt"))

            val age = when {
                updatedAt <= 0L || serverNowMillis <= 0L -> -1L
                // A position stamped after the response is clock noise, not a
                // position from the future. Report it as fresh, not negative.
                else -> (serverNowMillis - updatedAt).coerceAtLeast(0L)
            }

            return RideSnapshot(
                rideId = ride.str("_id").ifBlank { ride.str("rideId") },
                status = RideStatus.parse(ride.str("status")),
                category = RideCategory.parse(ride.str("category")),
                pickupStatus = ride.str("pickupStatus"),
                otp = ride.str("otp"),
                driverName = driver.str("name"),
                driverPhone = driver.str("phone"),
                vehicleName = vehicle.str("name"),
                vehicleNumber = driver.str("vehicleNumber"),
                driverLat = current?.optDouble("lat", fallbackLat) ?: fallbackLat,
                driverLng = current?.optDouble("lng", fallbackLng) ?: fallbackLng,
                bearing = ride.optDouble("bearing", 0.0),
                pickupAddress = ride.optJSONObject("pickup").str("address"),
                dropAddress = ride.optJSONObject("drop").str("address"),
                cancellationReason = ride.str("cancellationReason"),
                tripDistanceKm = ride.optDouble("distance", 0.0),
                tripDurationMinutes = ride.optDouble("duration", 0.0),
                driverPickupDistanceKm = ride.optDouble("driverPickupDistance", 0.0),
                estimatedFare = ride.optDouble("estimatedFare", 0.0),
                finalFare = ride.optDouble("finalFare", 0.0),
                fareDisplay = ride.str("fareDisplay"),
                pickupCity = ride.str("pickupCity"),
                dropCity = ride.str("dropCity"),
                firstPickup = stopFrom(ride.optJSONObject("pickup")?.optJSONObject("location")),
                extraPickups = stopsFrom(ride.optJSONArray("pickupPoints")).drop(1),
                driverLocationUpdatedAt = updatedAt,
                driverLocationAgeMs = age,
            )
        }

        /**
         * One point as the backend stores it: GeoJSON `coordinates` — [lng, lat]
         * — on rides booked with several pickups, or `lat` / `lng` on points
         * other flows wrote. Null when neither gives a usable position.
         */
        private fun stopFrom(point: JSONObject?): RideStop? {
            if (point == null) return null
            val coords = point.optJSONArray("coordinates")
            val lat: Double
            val lng: Double
            if (coords != null && coords.length() >= 2) {
                lng = coords.optDouble(0, Double.NaN)
                lat = coords.optDouble(1, Double.NaN)
            } else {
                lat = point.optDouble("lat", Double.NaN)
                lng = point.optDouble("lng", Double.NaN)
            }
            if (lat.isNaN() || lng.isNaN() || (lat == 0.0 && lng == 0.0)) return null
            return RideStop(lat, lng, point.str("address"))
        }

        private fun stopsFrom(points: JSONArray?): List<RideStop> {
            if (points == null) return emptyList()
            return (0 until points.length()).mapNotNull { stopFrom(points.optJSONObject(it)) }
        }

        /**
         * ISO-8601 instant ("2026-09-21T14:32:44.851Z") to epoch millis, or 0.
         *
         * `java.time` is below this module's minSdk of 24, but core library
         * desugaring is on (see `android/app/build.gradle.kts`), which backports
         * it.
         */
        private fun parseIso(raw: String): Long {
            if (raw.isBlank()) return 0L
            return try {
                Instant.parse(raw).toEpochMilli()
            } catch (_: DateTimeParseException) {
                0L
            }
        }

        fun fromJson(json: String): RideSnapshot? {
            val o = runCatching { JSONObject(json) }.getOrNull() ?: return null
            return RideSnapshot(
                rideId = o.str("rideId"),
                status = RideStatus.parse(o.str("status")),
                category = RideCategory.parse(o.str("category")),
                pickupStatus = o.str("pickupStatus"),
                otp = o.str("otp"),
                driverName = o.str("driverName"),
                driverPhone = o.str("driverPhone"),
                vehicleName = o.str("vehicleName"),
                vehicleNumber = o.str("vehicleNumber"),
                driverLat = o.optDouble("driverLat", 0.0),
                driverLng = o.optDouble("driverLng", 0.0),
                bearing = o.optDouble("bearing", 0.0),
                pickupAddress = o.str("pickupAddress"),
                dropAddress = o.str("dropAddress"),
                cancellationReason = o.str("cancellationReason"),
                tripDistanceKm = o.optDouble("tripDistanceKm", 0.0),
                tripDurationMinutes = o.optDouble("tripDurationMinutes", 0.0),
                driverPickupDistanceKm = o.optDouble("driverPickupDistanceKm", 0.0),
                estimatedFare = o.optDouble("estimatedFare", 0.0),
                finalFare = o.optDouble("finalFare", 0.0),
                fareDisplay = o.str("fareDisplay"),
                pickupCity = o.str("pickupCity"),
                dropCity = o.str("dropCity"),
                pickupsReached = o.optInt("pickupsReached", 0),
                driverLocationUpdatedAt = o.optLong("driverLocationUpdatedAt", 0L),
                driverLocationAgeMs = o.optLong("driverLocationAgeMs", -1L),
                observedAt = o.optLong("observedAt", 0L),
            )
        }
    }
}
