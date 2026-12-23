package io.github.m7amdelbana.bestroute

/** What stands out about a route among the ones returned. */
public enum class RouteLabel {
    /** First in the ranking. */
    BEST,

    /** Shortest travel time. */
    FASTEST,

    /** Shortest distance. */
    SHORTEST,

    /** Has no tolls while another returned route has them. */
    NO_TOLLS,
}

/** One maneuver of a route and the path it covers. */
public data class RouteStep @JvmOverloads constructor(
    val instruction: String,
    val distanceMeters: Int,
    val durationSeconds: Int? = null,
    val coordinates: List<Coordinate> = emptyList(),
)

/**
 * A route between the two points.
 *
 * Services fill in the route itself; [RouteFinder] sets [id], [service], [labels] and [alsoFoundBy].
 *
 * @property durationSeconds Expected travel time, with traffic when the service takes it into account.
 * @property typicalDurationSeconds Travel time without traffic, when the service reports it.
 * @property hasTolls Whether the route has tolls, or `null` when the service doesn't say.
 * @property hasHighways Whether the route uses highways, or `null` when the service doesn't say.
 * @property warnings Notices the service asks apps to show with the route.
 * @property id Unique within one result, such as `google-1`.
 * @property service The name of the service that found the route.
 * @property alsoFoundBy The other services that found the same road.
 */
public data class Route @JvmOverloads constructor(
    val distanceMeters: Int,
    val durationSeconds: Int,
    val coordinates: List<Coordinate>,
    val name: String? = null,
    val typicalDurationSeconds: Int? = null,
    val hasTolls: Boolean? = null,
    val hasHighways: Boolean? = null,
    val steps: List<RouteStep> = emptyList(),
    val warnings: List<String> = emptyList(),
    val id: String = "",
    val service: String = "",
    val labels: Set<RouteLabel> = emptySet(),
    val alsoFoundBy: List<String> = emptyList(),
) {
    /** The path in Google's encoded polyline format, which the Maps SDKs and Static Maps accept. */
    public val encodedPolyline: String
        get() = Polyline.encode(coordinates)
}

/** The ranked routes, and the services that failed while others answered. */
public data class RouteResult(val routes: List<Route>, val failures: List<ServiceFailure>) {
    /** The first route, or `null` when no service found one. */
    public val best: Route?
        get() = routes.firstOrNull()
}

/** A service that failed while others answered. */
public data class ServiceFailure(val service: String, val error: RouteException) {
    /** The service's name and error, such as `apple: The service didn't accept the credentials: Not Authorized`. */
    public val message: String
        get() = "$service: ${error.message}"
}
