package io.github.m7amdelbana.bestroute

/** A source of routes. Implement it to give [RouteFinder] a service of your own. */
public interface RouteService {
    /** A short name for [Route.service] and route ids, such as `google`. */
    public val name: String

    /** Returns the routes the service found, or an empty list. Throws [RouteException] when the service fails. */
    public suspend fun routes(request: RouteRequest): List<Route>
}

/** The two points and the options of one search. */
public data class RouteRequest @JvmOverloads constructor(
    val origin: Coordinate,
    val destination: Coordinate,
    val options: RouteOptions = RouteOptions(),
)
