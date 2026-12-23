package io.github.m7amdelbana.bestroute

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asExecutor
import kotlinx.coroutines.suspendCancellableCoroutine
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** An HTTP request made by a service. */
public class HttpRequest @JvmOverloads constructor(
    public val method: String,
    public val url: String,
    public val headers: Map<String, String> = emptyMap(),
    public val body: ByteArray? = null,
)

/** An HTTP answer. Error statuses are answers too. */
public class HttpResponse(public val status: Int, public val body: ByteArray) {
    public val text: String
        get() = body.toString(Charsets.UTF_8)

    public val isSuccess: Boolean
        get() = status in 200..299
}

/** Sends the services' requests. Implement it to use your own client, such as OkHttp with your interceptors. */
public fun interface HttpClient {
    /** Returns the answer whatever its status, or throws [RouteException.Network] when none arrives. */
    public suspend fun send(request: HttpRequest): HttpResponse

    public companion object {
        /** The client services use unless they're given another. */
        @JvmField
        public val Default: HttpClient = UrlConnectionHttpClient()
    }
}

/** An [HttpClient] built on [HttpURLConnection]. Cancelling a call closes its connection. */
public class UrlConnectionHttpClient @JvmOverloads constructor(
    private val connectTimeoutMillis: Int = 15_000,
    private val readTimeoutMillis: Int = 30_000,
) : HttpClient {

    override suspend fun send(request: HttpRequest): HttpResponse = suspendCancellableCoroutine { continuation ->
        val connection = try {
            URL(request.url).openConnection() as HttpURLConnection
        } catch (error: IOException) {
            continuation.resumeWithException(error.toNetworkException())
            return@suspendCancellableCoroutine
        }
        continuation.invokeOnCancellation { connection.disconnect() }
        Dispatchers.IO.asExecutor().execute {
            if (!continuation.isActive) return@execute
            try {
                continuation.resume(exchange(connection, request))
            } catch (error: IOException) {
                connection.disconnect()
                continuation.resumeWithException(error.toNetworkException())
            } catch (error: Exception) {
                connection.disconnect()
                continuation.resumeWithException(error)
            }
        }
    }

    private fun exchange(connection: HttpURLConnection, request: HttpRequest): HttpResponse {
        connection.requestMethod = request.method
        connection.connectTimeout = connectTimeoutMillis
        connection.readTimeout = readTimeoutMillis
        connection.useCaches = false
        request.headers.forEach { (name, value) -> connection.setRequestProperty(name, value) }
        request.body?.let { body ->
            connection.doOutput = true
            connection.outputStream.use { it.write(body) }
        }
        val status = connection.responseCode
        val stream = if (status >= 400) connection.errorStream else connection.inputStream
        return HttpResponse(status, stream?.use { it.readBytes() } ?: ByteArray(0))
    }
}

private fun IOException.toNetworkException() = RouteException.Network(message ?: javaClass.simpleName, this)

internal object Query {
    private const val UNRESERVED = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~,:"

    fun encode(items: List<Pair<String, String>>): String =
        items.joinToString("&") { (name, value) -> "$name=${escape(value)}" }

    private fun escape(value: String): String = buildString {
        for (byte in value.toByteArray()) {
            val code = byte.toInt() and 0xff
            if (code.toChar() in UNRESERVED) append(code.toChar()) else append("%%%02X".format(Locale.ROOT, code))
        }
    }
}

internal object Format {
    fun coordinate(coordinate: Coordinate): String =
        "%.6f,%.6f".format(Locale.ROOT, coordinate.latitude, coordinate.longitude)

    fun timestamp(epochMillis: Long): String =
        SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.ROOT)
            .apply { timeZone = TimeZone.getTimeZone("UTC") }
            .format(Date(epochMillis))
}
