package com.karthik.myride.ride

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sqrt

/** One point on a ride — a pickup or the drop. */
data class RideStop(val lat: Double, val lng: Double, val address: String = "")

/**
 * Kotlin mirror of `lib/core/stop_progress.dart`: how far a ride has got
 * through its extra pickups.
 *
 * The backend keeps a single `pickupStatus`, and it only ever describes the
 * first pickup. Whether the driver has been to the others is read off where the
 * driver is: once the trip is under way, reaching the next pickup counts as
 * having collected there.
 *
 * Keep the numbers here identical to the Dart file. The tracking screen hands
 * its count over when it arms the service and takes the service's back on
 * resume, so the two only stay in agreement if they judge "reached" the same way.
 */
object StopProgress {

    /** Within this of a pickup is "at" it: room for GPS drift, and for a pin
     *  dropped on a building while the car stops on the road outside. */
    const val REACH_METERS = 150.0

    /** Never less than this, however close together the stops are. */
    const val MIN_REACH_METERS = 40.0

    private const val EARTH_RADIUS_M = 6371000.0

    /**
     * [snapshot] with its pickup count brought up to date, and that count
     * recorded in [RideSession] so the next poll — or the fallback worker —
     * carries on from it.
     */
    fun track(snapshot: RideSnapshot): RideSnapshot {
        val known = RideSession.peek()?.pickupsReached ?: 0
        val reached = RideSession.recordPickupsReached(advance(snapshot, known))
        return snapshot.copy(pickupsReached = reached)
    }

    /** [reached], moved past every extra pickup the driver has now reached.
     *  Never goes backwards. */
    fun advance(snapshot: RideSnapshot, reached: Int): Int {
        val first = snapshot.firstPickup ?: return reached
        if (!snapshot.isUnderway || !snapshot.hasDriverLocation) return reached

        var next = reached
        while (next < snapshot.extraPickups.size) {
            val previous = if (next == 0) first else snapshot.extraPickups[next - 1]
            val stop = snapshot.extraPickups[next]
            val away = distanceMeters(snapshot.driverLat, snapshot.driverLng, stop.lat, stop.lng)
            if (away > reachRadius(previous, stop)) break
            next++
        }
        return next
    }

    /**
     * How close to [stop] counts as reaching it, coming from [previous]: at most
     * half the gap between the two, so a second pickup just down the road from
     * the first is not marked collected the moment the trip starts.
     */
    fun reachRadius(previous: RideStop, stop: RideStop): Double =
        (distanceMeters(previous.lat, previous.lng, stop.lat, stop.lng) / 2)
            .coerceIn(MIN_REACH_METERS, REACH_METERS)

    /** Equirectangular, as `RouteGeometry.distanceMeters` on the Dart side —
     *  centimetre-accurate over a city, which is all this is ever asked. */
    fun distanceMeters(aLat: Double, aLng: Double, bLat: Double, bLng: Double): Double {
        val latRad = (aLat + bLat) / 2 * PI / 180
        val dx = (bLng - aLng) * PI / 180 * cos(latRad)
        val dy = (bLat - aLat) * PI / 180
        return sqrt(dx * dx + dy * dy) * EARTH_RADIUS_M
    }
}
