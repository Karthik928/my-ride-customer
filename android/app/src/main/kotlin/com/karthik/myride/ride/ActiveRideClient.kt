package com.karthik.myride.ride

import java.io.BufferedReader
import java.net.HttpURLConnection
import java.net.URL

/**
 * The one network call this service makes: `GET /api/customers/active-ride`.
 *
 * `HttpURLConnection` rather than a client library — this is a single
 * authenticated GET, and the app's Android build does not otherwise carry an
 * HTTP stack of its own.
 */
object ActiveRideClient {

    private const val PATH = "/api/customers/active-ride"

    sealed interface Result {
        /** A ride came back. */
        data class Active(val snapshot: RideSnapshot) : Result

        /** The request succeeded and the rider has nothing active. The ride is
         *  over — the service stops on this. */
        data object NoActiveRide : Result

        /** The session is gone. Distinct from [Failed] because retrying is
         *  pointless and the service must stop rather than poll with a dead
         *  token; Flutter's own `ApiResponseHandler` logs the rider out on the
         *  same signal when it next makes a call. */
        data object Unauthorized : Result

        /** Network blip or server error. Caller retries. */
        data class Failed(val reason: String) : Result
    }

    fun fetch(credentials: RideSession.Credentials): Result {
        var connection: HttpURLConnection? = null
        return try {
            val url = URL(credentials.baseUrl.trimEnd('/') + PATH)
            connection = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = RideSession.REQUEST_TIMEOUT_MS
                readTimeout = RideSession.REQUEST_TIMEOUT_MS
                setRequestProperty("Accept", "application/json")
                setRequestProperty("Authorization", "Bearer ${credentials.token}")
            }

            val code = connection.responseCode
            if (code == HttpURLConnection.HTTP_UNAUTHORIZED) return Result.Unauthorized

            val stream = if (code in 200..299) connection.inputStream else connection.errorStream
            val body = stream?.bufferedReader()?.use(BufferedReader::readText).orEmpty()

            if (code !in 200..299) return Result.Failed("HTTP $code")

            // This backend also reports an expired session as a 200 with a
            // false flag and a message — the same shapes `ApiResponseHandler`
            // matches on. Treat those as unauthorized too, or the service polls
            // happily forever against a token the app has already discarded.
            if (looksLikeExpiredSession(body)) return Result.Unauthorized

            // The server's own clock, for ageing `currentDriverLocation`.
            // `getHeaderFieldDate` parses the RFC 1123 `Date` header for us and
            // answers 0 when it is missing, which RideSnapshot reads as "age
            // unknown". Taking the server's time rather than the handset's is
            // what keeps a device with a skewed clock from marking every driver
            // position stale.
            val serverNow = connection.getHeaderFieldDate("Date", 0L)

            val snapshot = RideSnapshot.fromResponseBody(body, serverNow)
                ?: return Result.NoActiveRide

            Result.Active(snapshot)
        } catch (e: Exception) {
            Result.Failed(e.javaClass.simpleName + ": " + (e.message ?: "no detail"))
        } finally {
            connection?.disconnect()
        }
    }

    private fun looksLikeExpiredSession(body: String): Boolean {
        val lower = body.lowercase()
        if (!lower.contains("\"status\":false") && !lower.contains("\"success\":false")) {
            return false
        }
        return listOf(
            "invalid token",
            "expired token",
            "authorization token",
            "token required",
        ).any { lower.contains(it) }
    }
}
