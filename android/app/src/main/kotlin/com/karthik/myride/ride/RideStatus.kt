package com.karthik.myride.ride

/**
 * Kotlin mirror of `lib/models/ride_status.dart`.
 *
 * The wire values and the grouping below are copied from that file deliberately
 * rather than re-derived: the Dart enum is the app's single definition of what a
 * ride status means, and a background service that disagreed with it would push
 * notifications describing a phase the UI does not believe it is in.
 *
 * Keep the two in step. In particular [UNKNOWN] is treated as *live*, never as
 * finished — guessing "ended" on an unrecognised status is what used to strand
 * riders on a cancelled screen mid-ride.
 */
enum class RideStatus {
    SEARCHING,
    DRIVER_ASSIGNED,
    DRIVER_ARRIVED,
    ONGOING,
    COMPLETED,
    CANCELLED,
    UNKNOWN;

    /** The ride is over, one way or the other. [UNKNOWN] explicitly is not. */
    val isTerminal: Boolean
        get() = this == COMPLETED || this == CANCELLED

    /** A driver is on the job: assigned, waiting at pickup, or driving. */
    val hasDriver: Boolean
        get() = this == DRIVER_ASSIGNED || this == DRIVER_ARRIVED || this == ONGOING

    companion object {
        private val WIRE: Map<RideStatus, Set<String>> = mapOf(
            SEARCHING to setOf("SEARCHING", "PENDING", "REQUESTED"),
            DRIVER_ASSIGNED to setOf("DRIVER_ASSIGNED", "ACCEPTED"),
            DRIVER_ARRIVED to setOf("DRIVER_ARRIVED"),
            ONGOING to setOf("ONGOING", "IN_PROGRESS", "STARTED"),
            COMPLETED to setOf("COMPLETED"),
            // Both spellings are in use.
            CANCELLED to setOf("CANCELLED", "CANCELED"),
        )

        fun parse(raw: String?): RideStatus {
            val key = raw?.trim()?.uppercase().orEmpty()
            if (key.isEmpty()) return UNKNOWN
            return WIRE.entries.firstOrNull { it.value.contains(key) }?.key ?: UNKNOWN
        }
    }
}

/**
 * `category` on the ride record: CITY, INTERCITY, PARCEL, RENTAL.
 *
 * Only used to word the notification — a parcel booking has no passenger, so
 * "Your driver is on the way" is wrong for it.
 */
enum class RideCategory {
    CITY,
    INTERCITY,
    PARCEL,
    RENTAL,
    UNKNOWN;

    val isParcel: Boolean get() = this == PARCEL

    companion object {
        fun parse(raw: String?): RideCategory = when (raw?.trim()?.uppercase()) {
            "CITY" -> CITY
            "INTERCITY" -> INTERCITY
            "PARCEL" -> PARCEL
            "RENTAL" -> RENTAL
            else -> UNKNOWN
        }
    }
}
