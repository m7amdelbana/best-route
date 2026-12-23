package io.github.m7amdelbana.bestroute

import android.content.Context
import org.json.JSONObject
import kotlin.math.roundToInt

/**
 * Routes from the Google Routes API.
 *
 * Enable the Routes API in the key's Google Cloud project. When the key only accepts Android apps, pass the
 * app's package name and SHA-1 signing certificate fingerprint, or use the [Context] constructor, which reads both.
 */
public class GoogleRoutes @JvmOverloads constructor(
    apiKey: String,
    androidPackage: String? = null,
    androidCertificate: String? = null,
    private val http: HttpClient = HttpClient.Default,
) : RouteService {

    /** Sends the app's own package name and signing certificate with each request. */
    @JvmOverloads
    public constructor(context: Context, apiKey: String, http: HttpClient = HttpClient.Default) :
        this(apiKey, context.packageName, SigningCertificate.sha1(context), http)

    override val name: String = "google"

    internal var clock: () -> Long = System::currentTimeMillis

    private val headers: Map<String, String> = buildMap {
        put("Content-Type", "application/json")
        put("X-Goog-Api-Key", apiKey)
        put("X-Goog-FieldMask", FIELD_MASK)
        if (!androidPackage.isNullOrEmpty()) put("X-Android-Package", androidPackage)
        val certificate = androidCertificate?.replace(":", "")?.uppercase()
        if (!certificate.isNullOrEmpty()) put("X-Android-Cert", certificate)
    }

    override suspend fun routes(request: RouteRequest): List<Route> {
        val body = requestBody(request).toString().toByteArray()
        val response = http.send(HttpRequest("POST", ENDPOINT, headers, body))
        if (!response.isSuccess) throw failure(response)
        return parseRoutes(response.text)
    }

    private fun requestBody(request: RouteRequest): JSONObject {
        val options = request.options
        val body = JSONObject()
            .put("origin", waypoint(request.origin))
            .put("destination", waypoint(request.destination))
            .put("travelMode", travelMode(options.mode))
            .put("computeAlternativeRoutes", true)
            .put("polylineQuality", "HIGH_QUALITY")
        if (options.mode == TravelMode.DRIVING || options.mode == TravelMode.MOTORCYCLE) {
            if (options.trafficAware) {
                body.put("routingPreference", "TRAFFIC_AWARE")
                val departure = options.departureTimeMillis
                if (departure != null && departure > clock()) body.put("departureTime", Format.timestamp(departure))
            }
            val modifiers = JSONObject()
            if (Avoid.TOLLS in options.avoid) modifiers.put("avoidTolls", true)
            if (Avoid.HIGHWAYS in options.avoid) modifiers.put("avoidHighways", true)
            if (Avoid.FERRIES in options.avoid) modifiers.put("avoidFerries", true)
            if (modifiers.length() > 0) body.put("routeModifiers", modifiers)
        }
        if (!options.language.isNullOrEmpty()) body.put("languageCode", options.language)
        return body
    }
}

private const val ENDPOINT = "https://routes.googleapis.com/directions/v2:computeRoutes"

private val FIELD_MASK = listOf(
    "routes.distanceMeters",
    "routes.duration",
    "routes.staticDuration",
    "routes.polyline.encodedPolyline",
    "routes.description",
    "routes.warnings",
    "routes.legs.steps.distanceMeters",
    "routes.legs.steps.staticDuration",
    "routes.legs.steps.polyline.encodedPolyline",
    "routes.legs.steps.navigationInstruction.instructions",
).joinToString(",")

private fun waypoint(coordinate: Coordinate): JSONObject {
    val latLng = JSONObject().put("latitude", coordinate.latitude).put("longitude", coordinate.longitude)
    return JSONObject().put("location", JSONObject().put("latLng", latLng))
}

private fun travelMode(mode: TravelMode): String = when (mode) {
    TravelMode.DRIVING -> "DRIVE"
    TravelMode.WALKING -> "WALK"
    TravelMode.CYCLING -> "BICYCLE"
    TravelMode.MOTORCYCLE -> "TWO_WHEELER"
}

private fun parseRoutes(text: String): List<Route> =
    parseJson(text, "Google's answer isn't the expected JSON.").objects("routes").map { route ->
        Route(
            distanceMeters = route.int("distanceMeters") ?: 0,
            durationSeconds = seconds(route.string("duration")) ?: seconds(route.string("staticDuration")) ?: 0,
            coordinates = route.polyline(),
            name = route.string("description")?.ifEmpty { null },
            typicalDurationSeconds = seconds(route.string("staticDuration")),
            steps = route.objects("legs").flatMap { it.objects("steps") }.mapNotNull(::parseStep),
            warnings = route.strings("warnings"),
        )
    }

private fun parseStep(step: JSONObject): RouteStep? {
    val instruction = step.optJSONObject("navigationInstruction")?.string("instructions").orEmpty()
    val distance = step.int("distanceMeters") ?: 0
    if (instruction.isEmpty() && distance <= 0) return null
    return RouteStep(instruction, distance, seconds(step.string("staticDuration")), step.polyline())
}

private fun JSONObject.polyline(): List<Coordinate> =
    Polyline.decode(optJSONObject("polyline")?.string("encodedPolyline").orEmpty())

private fun seconds(duration: String?): Int? {
    if (duration == null || !duration.endsWith('s')) return null
    val value = duration.dropLast(1).toDoubleOrNull() ?: return null
    return if (value.isFinite()) value.roundToInt() else null
}

private fun failure(response: HttpResponse): RouteException {
    val error = jsonOrNull(response.text)?.optJSONObject("error")
    val message = error?.string("message") ?: response.text.take(300)
    val status = error?.string("status")
    val reasons = error?.objects("details")?.mapNotNull { it.string("reason") }.orEmpty()
    return when {
        response.status == 401 || response.status == 403 || status == "PERMISSION_DENIED" || status == "UNAUTHENTICATED" ||
            reasons.any { it.startsWith("API_KEY_") } -> RouteException.BadCredentials(message)
        response.status == 429 || status == "RESOURCE_EXHAUSTED" -> RouteException.QuotaExceeded(message)
        else -> RouteException.RequestFailed(response.status, message)
    }
}
