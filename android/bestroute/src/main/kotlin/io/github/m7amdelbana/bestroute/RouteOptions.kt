package io.github.m7amdelbana.bestroute

/** How the trip is made. Apple Maps has no motorcycle routes. */
public enum class TravelMode { DRIVING, WALKING, CYCLING, MOTORCYCLE }

/** Road features to stay off. Google avoids all three on driving and motorcycle routes; Apple Maps only avoids tolls. */
public enum class Avoid { TOLLS, HIGHWAYS, FERRIES }

/** How [RouteFinder] orders the routes it found. */
public sealed interface RoutePreference {
    /** Shortest travel time first. */
    public data object Fastest : RoutePreference

    /** Shortest distance first. */
    public data object Shortest : RoutePreference

    /**
     * The shortest of the routes that are at most 5% or 2 minutes (whichever is more) slower than the fastest,
     * followed by the slower routes, fastest first.
     */
    public data object Balanced : RoutePreference

    /** Lowest [score] first. A score that isn't a number puts the route last. */
    public class Custom(public val score: (Route) -> Double) : RoutePreference
}

/**
 * What to ask the services for and how to rank their answers.
 *
 * @property departureTimeMillis When to leave, in epoch milliseconds. `null` or a time in the past means now.
 * @property trafficAware Whether Google takes traffic into account, which it bills as Routes Pro. Apple always does.
 * @property language A BCP 47 language code for names and instructions, such as `ar` or `en-US`.
 * @property limit The most routes to return, at least 1. `null` returns all of them.
 * @property mergeThreshold The share of their paths two routes must have in common to be merged into one.
 * A value above 1 keeps every route.
 */
public data class RouteOptions @JvmOverloads constructor(
    val mode: TravelMode = TravelMode.DRIVING,
    val preference: RoutePreference = RoutePreference.Fastest,
    val avoid: Set<Avoid> = emptySet(),
    val departureTimeMillis: Long? = null,
    val trafficAware: Boolean = true,
    val language: String? = null,
    val limit: Int? = null,
    val mergeThreshold: Double = 0.9,
)
