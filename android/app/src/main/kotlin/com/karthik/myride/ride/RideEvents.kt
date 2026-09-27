package com.karthik.myride.ride

import java.util.concurrent.CopyOnWriteArrayList

/**
 * In-process hand-off from the service to whatever is listening on the Dart
 * side.
 *
 * The service and the Flutter engine share a process, so this is a plain
 * observer list rather than a broadcast — no serialisation, no `Intent`, and no
 * exported surface for another app to poke at.
 *
 * Listeners can come and go at any time: the engine is torn down and rebuilt
 * independently of the service, and a tick that lands with nobody listening is
 * dropped on purpose. [RideStateStore] is what covers that gap on resume.
 */
object RideEvents {

    /** Ride state moved. */
    const val TYPE_UPDATE = "update"

    /** The ride reached a terminal status, or left the active list. The service
     *  is stopping. */
    const val TYPE_ENDED = "ended"

    /** The service gave up: session expired, or too many consecutive failures. */
    const val TYPE_ERROR = "error"

    fun interface Listener {
        fun onRideEvent(event: Map<String, Any?>)
    }

    private val listeners = CopyOnWriteArrayList<Listener>()

    fun addListener(listener: Listener) {
        listeners.addIfAbsent(listener)
    }

    fun removeListener(listener: Listener) {
        listeners.remove(listener)
    }

    fun emitUpdate(snapshot: RideSnapshot) {
        emit(snapshot.toMap() + mapOf("event" to TYPE_UPDATE))
    }

    fun emitEnded(snapshot: RideSnapshot?, reason: String) {
        val base = snapshot?.toMap() ?: emptyMap()
        emit(base + mapOf("event" to TYPE_ENDED, "endedReason" to reason))
    }

    fun emitError(reason: String) {
        emit(mapOf("event" to TYPE_ERROR, "reason" to reason))
    }

    private fun emit(event: Map<String, Any?>) {
        listeners.forEach { listener ->
            // One listener throwing must not stop the others hearing about a
            // ride that just ended.
            runCatching { listener.onRideEvent(event) }
        }
    }
}
