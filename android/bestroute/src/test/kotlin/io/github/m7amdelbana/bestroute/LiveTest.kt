package io.github.m7amdelbana.bestroute

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.AssumptionViolatedException
import org.junit.Before
import org.junit.Test

class LiveTest {
    private val cairo = Coordinate(30.0444, 31.2357)
    private val giza = Coordinate(29.9792, 31.1342)

    @Before
    fun onlyWhenAsked() {
        assumeTrue("Set BESTROUTE_LIVE=1 to call the real services.", System.getenv("BESTROUTE_LIVE") == "1")
    }

    @Test
    fun google() = runBlocking {
        val key = environment("GOOGLE_MAPS_API_KEY") ?: throw AssumptionViolatedException("Set GOOGLE_MAPS_API_KEY.")
        val google = GoogleRoutes(key, environment("GOOGLE_ANDROID_PACKAGE"), environment("GOOGLE_ANDROID_CERT"))
        assertFoundRoutes(RouteFinder(google).routes(cairo, giza))
    }

    @Test
    fun appleMaps() = runBlocking {
        val token = environment("APPLE_MAPS_TOKEN")
        val teamId = environment("APPLE_TEAM_ID")
        val keyId = environment("APPLE_KEY_ID")
        val privateKey = environment("APPLE_PRIVATE_KEY")
        val apple = when {
            token != null -> AppleMaps(token)
            teamId != null && keyId != null && privateKey != null -> AppleMaps(teamId, keyId, privateKey)
            else -> throw AssumptionViolatedException("Set APPLE_MAPS_TOKEN, or APPLE_TEAM_ID, APPLE_KEY_ID and APPLE_PRIVATE_KEY.")
        }
        assertFoundRoutes(RouteFinder(apple).routes(cairo, giza))
    }

    @Test
    fun wrongCredentialsAreReportedAsSuch() = runBlocking {
        val error = assertRouteException<RouteException.AllServicesFailed> {
            RouteFinder(GoogleRoutes("not-a-key"), AppleMaps("not-a-token")).routes(cairo, giza)
        }
        assertEquals(
            listOf(
                "google: The service didn't accept the credentials: API key not valid. Please pass a valid API key.",
                "apple: The service didn't accept the credentials: Apple didn't accept the Maps token (Not Authorized).",
            ),
            error.failures.map { it.message },
        )
    }

    private fun assertFoundRoutes(result: RouteResult) {
        for (route in result.routes) {
            println("${route.id} ${route.name} ${route.distanceMeters} m ${route.durationSeconds} s ${route.coordinates.size} points ${route.labels} ${route.alsoFoundBy}")
        }
        result.failures.forEach { println(it.message) }
        assertTrue(result.routes.isNotEmpty())
    }

    private fun environment(name: String): String? = System.getenv(name)?.ifEmpty { null }
}
