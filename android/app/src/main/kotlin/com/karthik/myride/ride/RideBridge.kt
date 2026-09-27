package com.karthik.myride.ride

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The Flutter side of the service.
 *
 * Two channels, matching `lib/services/ride_background_service.dart`:
 *
 *  - a MethodChannel for commands — arm, start, stop, and the resume-time read
 *    of whatever the service last saw;
 *  - an EventChannel for ride updates pushed back while the app is away.
 */
class RideBridge(private val context: Context) {

    companion object {
        private const val METHOD_CHANNEL = "com.karthik.myride/ride_background"
        private const val EVENT_CHANNEL = "com.karthik.myride/ride_background_events"
    }

    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null
    private var eventSink: EventChannel.EventSink? = null

    /** Events arrive on the service's IO thread; platform channels must be
     *  touched from the main thread. */
    private val mainHandler = Handler(Looper.getMainLooper())

    private val listener = RideEvents.Listener { event ->
        mainHandler.post { eventSink?.success(event) }
    }

    fun attach(engine: FlutterEngine) {
        val messenger = engine.dartExecutor.binaryMessenger

        methodChannel = MethodChannel(messenger, METHOD_CHANNEL).apply {
            setMethodCallHandler(::onMethodCall)
        }

        eventChannel = EventChannel(messenger, EVENT_CHANNEL).apply {
            setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                    RideEvents.addListener(listener)
                }

                override fun onCancel(arguments: Any?) {
                    RideEvents.removeListener(listener)
                    eventSink = null
                }
            })
        }
    }

    fun detach() {
        RideEvents.removeListener(listener)
        eventSink = null
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        eventChannel?.setStreamHandler(null)
        eventChannel = null
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            // Called while the app is in the foreground, as soon as a ride is
            // live. Nothing starts here — this only parks the credentials so the
            // later start can be a single synchronous hop.
            "arm" -> {
                val baseUrl = call.argument<String>("baseUrl").orEmpty()
                val token = call.argument<String>("token").orEmpty()
                val rideId = call.argument<String>("rideId").orEmpty()
                // Number, not Int: the codec hands a Dart int over as whichever
                // of Integer / Long fits it.
                val pickupsReached = call.argument<Number>("pickupsReached")?.toInt() ?: 0

                if (baseUrl.isBlank() || token.isBlank()) {
                    result.error(
                        "INVALID_ARGS",
                        "arm requires a non-empty baseUrl and token",
                        null,
                    )
                    return
                }

                RideSession.arm(
                    RideSession.Credentials(baseUrl, token, rideId, pickupsReached),
                )
                result.success(true)
            }

            "disarm" -> {
                RideSession.disarm()
                RideServiceController.stop(context)
                result.success(true)
            }

            "start" -> result.success(RideServiceController.start(context).name)

            "stop" -> {
                RideServiceController.stop(context)
                result.success(true)
            }

            "isArmed" -> result.success(RideSession.isArmed)

            // Resume-time read: what the service last saw, for the case where
            // the engine was torn down and missed the EventChannel updates.
            "readSnapshot" -> result.success(RideStateStore.read(context))

            "clearSnapshot" -> {
                RideStateStore.clear(context)
                result.success(true)
            }

            else -> result.notImplemented()
        }
    }
}
