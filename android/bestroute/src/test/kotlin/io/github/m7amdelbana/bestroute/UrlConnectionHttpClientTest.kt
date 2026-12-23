package io.github.m7amdelbana.bestroute

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.InputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlin.system.measureTimeMillis

class UrlConnectionHttpClientTest {
    private val client = UrlConnectionHttpClient()
    private val server = LocalServer()

    @After
    fun stopServer() = server.close()

    @Test
    fun sendsTheMethodHeadersAndBody() = runTest {
        server.answerNext(200, "ok")

        val response = client.send(HttpRequest("POST", "${server.url}/echo", mapOf("X-Test" to "yes"), "hello".toByteArray()))

        assertEquals(200, response.status)
        assertTrue(response.isSuccess)
        assertEquals("ok", response.text)
        val request = server.takeRequest()
        assertEquals("POST /echo HTTP/1.1", request.line)
        assertEquals("yes", request.headers["x-test"])
        assertEquals("hello", request.body)
    }

    @Test
    fun errorStatusesAreAnswersWithTheirBodies() = runTest {
        server.answerNext(404, """{"error":"nope"}""")

        val response = client.send(HttpRequest("GET", "${server.url}/missing"))

        assertEquals(404, response.status)
        assertFalse(response.isSuccess)
        assertEquals("""{"error":"nope"}""", response.text)
    }

    @Test
    fun anUnreachableServerIsANetworkError() = runTest {
        val closedPort = ServerSocket(0).use { it.localPort }
        assertRouteException<RouteException.Network> { client.send(HttpRequest("GET", "http://127.0.0.1:$closedPort/")) }
    }

    @Test
    fun cancellingStopsWaitingForTheAnswer() = runBlocking {
        val release = CountDownLatch(1)
        server.answerNext(200, "late", holdUntil = release)
        val call = launch(Dispatchers.Default) { client.send(HttpRequest("GET", "${server.url}/slow")) }
        server.takeRequest()

        val elapsed = measureTimeMillis { call.cancelAndJoin() }
        release.countDown()

        assertTrue("Cancelling took $elapsed ms", elapsed < 1_000)
    }
}

private class LocalServer : AutoCloseable {
    class Request(val line: String, val headers: Map<String, String>, val body: String)

    private val socket = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
    private val requests = LinkedBlockingQueue<Request>()
    val url = "http://127.0.0.1:${socket.localPort}"

    fun answerNext(status: Int, body: String, holdUntil: CountDownLatch? = null) {
        thread(isDaemon = true) {
            runCatching { socket.accept().use { serve(it, status, body.toByteArray(), holdUntil) } }
        }
    }

    fun takeRequest(): Request = checkNotNull(requests.poll(5, TimeUnit.SECONDS)) { "No request arrived" }

    override fun close() = socket.close()

    private fun serve(connection: Socket, status: Int, body: ByteArray, holdUntil: CountDownLatch?) {
        val input = connection.getInputStream().buffered()
        val line = input.readLine()
        val headers = generateSequence { input.readLine().ifEmpty { null } }
            .associate { it.substringBefore(':').lowercase() to it.substringAfter(':').trim() }
        val length = headers["content-length"]?.toInt() ?: 0
        requests.put(Request(line, headers, String(ByteArray(length) { input.read().toByte() })))
        holdUntil?.await(10, TimeUnit.SECONDS)
        val head = "HTTP/1.1 $status Status\r\nContent-Length: ${body.size}\r\nConnection: close\r\n\r\n"
        connection.getOutputStream().write(head.toByteArray() + body)
    }

    private fun InputStream.readLine(): String = buildString {
        while (true) {
            val byte = read()
            if (byte == -1 || byte == '\n'.code) break
            if (byte != '\r'.code) append(byte.toChar())
        }
    }
}
