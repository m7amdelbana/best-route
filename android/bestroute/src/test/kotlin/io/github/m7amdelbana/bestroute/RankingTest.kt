package io.github.m7amdelbana.bestroute

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class RankingTest {
    private val fixture = Fixtures.json("ranking.json")
    private val origin = fixture.getJSONObject("origin").toCoordinate()
    private val destination = fixture.getJSONObject("destination").toCoordinate()
    private val labelNames = mapOf(
        "best" to RouteLabel.BEST,
        "fastest" to RouteLabel.FASTEST,
        "shortest" to RouteLabel.SHORTEST,
        "noTolls" to RouteLabel.NO_TOLLS,
    )

    @Test
    fun sharedCases() {
        val paths = fixture.getJSONObject("paths")
        val cases = fixture.objects("cases")
        assertEquals(9, cases.size)

        for (testCase in cases) {
            val name = testCase.getString("name")
            val routes = testCase.objects("routes").map { item ->
                Route(
                    distanceMeters = item.getInt("distanceMeters"),
                    durationSeconds = item.getInt("durationSeconds"),
                    coordinates = item.string("path")?.let { Polyline.decode(paths.getString(it)) }.orEmpty(),
                    hasTolls = item.boolean("hasTolls"),
                    hasHighways = item.boolean("hasHighways"),
                    id = item.getString("id"),
                    service = item.getString("service"),
                )
            }
            val ranked = Ranking.rank(routes, RouteRequest(origin, destination, options(testCase.optJSONObject("options"))))
            val expected = testCase.objects("expected")
            assertEquals(name, expected.map { it.getString("id") }, ranked.map { it.id })
            for ((route, want) in ranked.zip(expected)) {
                assertEquals("$name: labels of ${route.id}", want.strings("labels").map(labelNames::getValue).toSet(), route.labels)
                assertEquals("$name: alsoFoundBy of ${route.id}", want.strings("alsoFoundBy"), route.alsoFoundBy)
            }
        }
    }

    @Test
    fun customScore() {
        val routes = listOf(
            route("google-1", 1000, 10000, Fixtures.path("P"), tolls = true),
            route("apple-1", 1150, 12000, Fixtures.path("R"), tolls = false),
        )
        val preferTollFree = RoutePreference.Custom { it.durationSeconds + if (it.hasTolls == true) 600.0 else 0.0 }
        val ranked = Ranking.rank(routes, RouteRequest(origin, destination, RouteOptions(preference = preferTollFree)))
        assertEquals(listOf("apple-1", "google-1"), ranked.map { it.id })
        assertEquals(setOf(RouteLabel.BEST, RouteLabel.NO_TOLLS), ranked[0].labels)
        assertEquals(setOf(RouteLabel.FASTEST, RouteLabel.SHORTEST), ranked[1].labels)
    }

    @Test
    fun customScoreThatIsNotANumberGoesLast() {
        val routes = listOf(route("google-1", 900, 10000, Fixtures.path("P")), route("apple-1", 1200, 12000, Fixtures.path("R")))
        val preference = RoutePreference.Custom { if (it.id == "google-1") Double.NaN else 1.0 }
        val ranked = Ranking.rank(routes, RouteRequest(origin, destination, RouteOptions(preference = preference)))
        assertEquals(listOf("apple-1", "google-1"), ranked.map { it.id })
    }

    @Test
    fun parallelRoadsMergeOnLongTripsOnly() {
        fun ranked(destinationLongitude: Double): List<Route> {
            fun road(latitude: Double) = listOf(Coordinate(latitude, 31.0), Coordinate(latitude, destinationLongitude))
            val routes = listOf(route("google-1", 1000, 10000, road(30.0)), route("apple-1", 1010, 10000, road(30.0027)))
            return Ranking.rank(routes, RouteRequest(Coordinate(30.0, 31.0), Coordinate(30.0, destinationLongitude)))
        }
        assertEquals(listOf("google-1", "apple-1"), ranked(31.1).map { it.id })
        assertEquals(listOf("google-1"), ranked(36.0).map { it.id })
        assertEquals(listOf("apple"), ranked(36.0).single().alsoFoundBy)
    }

    @Test
    fun shapeSimilarity() {
        val grid = Grid(origin, destination)
        val main = RouteShape(Fixtures.path("P"), grid)
        val copy = RouteShape(Fixtures.path("P2"), grid)
        val north = RouteShape(Fixtures.path("Q"), grid)
        val south = RouteShape(Fixtures.path("R"), grid)
        assertEquals(25.0, grid.cellMeters, 0.0)
        assertTrue(main.similarity(copy) > 0.95)
        assertTrue(main.similarity(north) < 0.45)
        assertEquals(0.5, main.similarity(south), 0.06)
        assertEquals(main.similarity(south), south.similarity(main), 0.0)
        assertEquals(0.0, RouteShape(emptyList(), grid).similarity(main), 0.0)
        assertEquals(0.0, RouteShape(listOf(Coordinate(Double.NaN, 0.0)), grid).similarity(main), 0.0)
    }

    private fun route(id: String, duration: Int, distance: Int, path: List<Coordinate>, tolls: Boolean? = null) =
        Route(distance, duration, path, hasTolls = tolls, id = id, service = id.substringBefore('-'))

    private fun options(json: JSONObject?): RouteOptions = RouteOptions(
        preference = when (json?.string("preference")) {
            "shortest" -> RoutePreference.Shortest
            "balanced" -> RoutePreference.Balanced
            else -> RoutePreference.Fastest
        },
        avoid = json?.strings("avoid")?.map { Avoid.valueOf(it.uppercase()) }?.toSet().orEmpty(),
        limit = json?.int("limit"),
        mergeThreshold = json?.double("mergeThreshold") ?: 0.9,
    )

    private fun JSONObject.toCoordinate() = Coordinate(getDouble("latitude"), getDouble("longitude"))
}
