package io.github.m7amdelbana.bestroute

/** Why a search, or one service in it, failed. */
public sealed class RouteException(message: String, cause: Throwable? = null) : Exception(message, cause) {
    /** [RouteFinder] was given no services. */
    public class NoServices : RouteException(
        "No route services are set up. Give RouteFinder GoogleRoutes, AppleMaps or your own RouteService.",
    )

    /** A coordinate is out of range or isn't a number. */
    public class InvalidCoordinate(public val coordinate: Coordinate) :
        RouteException("${coordinate.latitude},${coordinate.longitude} isn't a valid coordinate.")

    /** The service doesn't offer routes for the travel mode. */
    public class UnsupportedMode(public val mode: TravelMode) :
        RouteException("This service doesn't offer ${mode.name.lowercase()} routes.")

    /** The service refused the key or token, or the key isn't allowed to call it. */
    public class BadCredentials(public val detail: String) :
        RouteException("The service didn't accept the credentials: $detail")

    /** The service's rate limit or quota was reached. */
    public class QuotaExceeded(public val detail: String) :
        RouteException("The service's request limit was reached: $detail")

    /** The service answered with an error, or a custom service threw. [status] is 0 when there was no HTTP answer. */
    public class RequestFailed(public val status: Int, public val detail: String) :
        RouteException(if (status > 0) "The service answered with HTTP $status: $detail" else "The request failed: $detail")

    /** The answer wasn't in the expected format. */
    public class InvalidResponse(public val detail: String) :
        RouteException("The service's answer couldn't be read: $detail")

    /** The request didn't reach the service, or its answer didn't arrive in time. */
    public class Network(public val detail: String, cause: Throwable? = null) :
        RouteException("The network request failed: $detail", cause)

    /** No service answered. [failures] has each service's error. */
    public class AllServicesFailed(public val failures: List<ServiceFailure>) :
        RouteException("Every route service failed. " + failures.joinToString(" ") { it.message })
}
