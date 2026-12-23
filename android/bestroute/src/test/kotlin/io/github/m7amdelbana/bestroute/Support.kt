package io.github.m7amdelbana.bestroute

import org.json.JSONObject
import org.junit.Assert.assertEquals
import java.io.File
import java.net.URI

object Fixtures {
    private val root = File(System.getProperty("bestroute.fixtures") ?: "../../fixtures")

    fun json(name: String): JSONObject = JSONObject(File(root, name).readText())

    fun response(name: String, status: Int = 200): HttpResponse = HttpResponse(status, File(root, name).readBytes())

    fun path(name: String): List<Coordinate> = Polyline.decode(json("ranking.json").getJSONObject("paths").getString(name))
}

class StubHttp(answers: Map<String, List<HttpResponse>>) : HttpClient {
    private val queues = answers.mapValues { ArrayDeque(it.value) }
    private val log = mutableListOf<HttpRequest>()

    val requests: List<HttpRequest>
        get() = synchronized(this) { log.toList() }

    fun requestsTo(path: String): List<HttpRequest> = requests.filter { URI(it.url).path == path }

    override suspend fun send(request: HttpRequest): HttpResponse = synchronized(this) {
        log += request
        val path = URI(request.url).path
        val queue = queues[path]
        if (queue.isNullOrEmpty()) throw RouteException.Network("No stub answer for $path")
        if (queue.size > 1) queue.removeFirst() else queue.first()
    }
}

fun stub(vararg answers: Pair<String, List<HttpResponse>>): StubHttp = StubHttp(answers.toMap())

fun response(status: Int, text: String): HttpResponse = HttpResponse(status, text.toByteArray())

fun HttpRequest.jsonBody(): JSONObject = JSONObject(body?.toString(Charsets.UTF_8) ?: "{}")

inline fun <reified T : RouteException> assertRouteException(message: String? = null, block: () -> Unit): T {
    try {
        block()
    } catch (error: RouteException) {
        if (error !is T) throw AssertionError("Expected ${T::class.simpleName} but got $error")
        if (message != null) assertEquals(message, error.message)
        return error
    }
    throw AssertionError("Expected ${T::class.simpleName} but nothing was thrown")
}

class FakeService(override val name: String, private val answer: suspend () -> List<Route>) : RouteService {
    override suspend fun routes(request: RouteRequest): List<Route> = answer()
}
