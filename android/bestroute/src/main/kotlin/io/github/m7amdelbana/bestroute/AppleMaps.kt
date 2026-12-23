package io.github.m7amdelbana.bestroute

import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject

/**
 * Routes from the Apple Maps Server API.
 *
 * Apple trades the Maps auth token for an access token, which is reused until a minute before it expires.
 * Apple's travel times always include traffic. It can only avoid tolls and has no motorcycle routes.
 */
public class AppleMaps private constructor(
    private val http: HttpClient,
    mapsTokens: MapsTokenSource,
) : RouteService {

    /** Uses a Maps auth token made in the Apple Developer portal or by your server. */
    @JvmOverloads
    public constructor(token: String, http: HttpClient = HttpClient.Default) :
        this(http, MapsTokenSource { token })

    /**
     * Signs Maps auth tokens with a Maps ID private key, the text of its .p8 file.
     *
     * Anyone who has the key can spend your quota, so apps you ship should get tokens from your server instead.
     */
    @JvmOverloads
    public constructor(teamId: String, keyId: String, privateKey: String, http: HttpClient = HttpClient.Default) :
        this(http, MapsTokenSigner(teamId, keyId, privateKey))

    /** Asks [tokenProvider] for a Maps auth token each time the access token has to be renewed. */
    public constructor(http: HttpClient = HttpClient.Default, tokenProvider: suspend () -> String) :
        this(http, MapsTokenSource { tokenProvider() })

    override val name: String = "apple"

    internal var clock: () -> Long = System::currentTimeMillis

    private val accessTokens = AccessTokens(mapsTokens, http) { clock() }

    override suspend fun routes(request: RouteRequest): List<Route> {
        val url = directionsUrl(request)
        var token = accessTokens.token()
        var response = get(url, token)
        if (response.status == 401) {
            token = accessTokens.token(rejected = token)
            response = get(url, token)
        }
        if (!response.isSuccess) throw failure(response)
        return parseRoutes(response.text)
    }

    private fun directionsUrl(request: RouteRequest): String {
        val options = request.options
        val transportType = when (options.mode) {
            TravelMode.DRIVING -> "Automobile"
            TravelMode.WALKING -> "Walking"
            TravelMode.CYCLING -> "Cycling"
            TravelMode.MOTORCYCLE -> throw RouteException.UnsupportedMode(options.mode)
        }
        val query = buildList {
            add("origin" to Format.coordinate(request.origin))
            add("destination" to Format.coordinate(request.destination))
            add("transportType" to transportType)
            add("requestsAlternateRoutes" to "true")
            if (Avoid.TOLLS in options.avoid) add("avoid" to "Tolls")
            val departure = options.departureTimeMillis
            if (departure != null && departure > clock()) add("departureDate" to Format.timestamp(departure))
            if (!options.language.isNullOrEmpty()) add("lang" to options.language)
        }
        return "$DIRECTIONS_URL?${Query.encode(query)}"
    }

    private suspend fun get(url: String, token: String): HttpResponse =
        http.send(HttpRequest("GET", url, mapOf("Authorization" to "Bearer $token")))
}

internal class AccessTokens(
    private val mapsTokens: MapsTokenSource,
    private val http: HttpClient,
    private val clock: () -> Long,
) {
    private val mutex = Mutex()
    private var accessToken: String? = null
    private var expiresAtMillis = 0L

    suspend fun token(rejected: String? = null): String = mutex.withLock {
        val current = accessToken
        if (current != null && current != rejected && expiresAtMillis - clock() > RENEWAL_MARGIN_MILLIS) current else exchange()
    }

    private suspend fun exchange(): String {
        val mapsToken = mapsTokens.mapsToken(clock())
        val response = http.send(HttpRequest("GET", TOKEN_URL, mapOf("Authorization" to "Bearer $mapsToken")))
        if (!response.isSuccess) throw failure(response, exchangingToken = true)
        val json = jsonOrNull(response.text)
        val token = json?.string("accessToken")
        if (json == null || token.isNullOrEmpty()) throw RouteException.InvalidResponse("Apple's token answer has no access token.")
        accessToken = token
        expiresAtMillis = clock() + (json.int("expiresInSeconds") ?: DEFAULT_LIFETIME_SECONDS) * 1000L
        return token
    }
}

private const val DIRECTIONS_URL = "https://maps-api.apple.com/v1/directions"
private const val TOKEN_URL = "https://maps-api.apple.com/v1/token"
private const val RENEWAL_MARGIN_MILLIS = 60_000L
private const val DEFAULT_LIFETIME_SECONDS = 1800

private fun parseRoutes(text: String): List<Route> {
    val json = parseJson(text, "Apple's answer isn't the expected JSON.")
    val steps = json.optJSONArray("steps").items().map { it as? JSONObject }
    val paths = json.optJSONArray("stepPaths").items().map { path ->
        (path as? JSONArray).items().mapNotNull { (it as? JSONObject)?.coordinate() }
    }
    return json.objects("routes").map { route ->
        val coordinates = ArrayList<Coordinate>()
        val routeSteps = ArrayList<RouteStep>()
        for (step in route.ints("stepIndexes").mapNotNull { steps.getOrNull(it) }) {
            val points = step.int("stepPathIndex")?.let { paths.getOrNull(it) }.orEmpty()
            for (point in points) {
                if (point != coordinates.lastOrNull()) coordinates += point
            }
            val instruction = step.string("instructions").orEmpty()
            val distance = step.int("distanceMeters") ?: 0
            if (instruction.isNotEmpty() || distance > 0) {
                routeSteps += RouteStep(instruction, distance, step.int("durationSeconds"), points)
            }
        }
        Route(
            distanceMeters = route.int("distanceMeters") ?: 0,
            durationSeconds = route.int("durationSeconds") ?: 0,
            coordinates = coordinates,
            name = route.string("name")?.ifEmpty { null },
            hasTolls = route.boolean("hasTolls"),
            steps = routeSteps,
        )
    }
}

private fun JSONObject.coordinate(): Coordinate? {
    val latitude = double("latitude") ?: return null
    val longitude = double("longitude") ?: return null
    return Coordinate(latitude, longitude)
}

private fun failure(response: HttpResponse, exchangingToken: Boolean = false): RouteException {
    val json = jsonOrNull(response.text)
    val message = json?.optJSONObject("error")?.string("message") ?: json?.string("message") ?: response.text.take(300)
    return when (response.status) {
        401, 403 -> RouteException.BadCredentials(if (exchangingToken) "Apple didn't accept the Maps token ($message)." else message)
        429 -> RouteException.QuotaExceeded(message)
        else -> RouteException.RequestFailed(response.status, message)
    }
}
