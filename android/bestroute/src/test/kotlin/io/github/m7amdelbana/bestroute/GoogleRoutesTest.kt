package io.github.m7amdelbana.bestroute

import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

class GoogleRoutesTest {
    private val origin = Coordinate(30.0444, 31.2357)
    private val destination = Coordinate(29.9792, 31.1342)
    private val now = 1_800_000_000_000L
    private val path = "/directions/v2:computeRoutes"

    private fun google(http: StubHttp, androidPackage: String? = "com.example.app", certificate: String? = "aa:bb:cc:dd") =
        GoogleRoutes("test-key", androidPackage, certificate, http).apply { clock = { now } }

    private fun answering(vararg responses: HttpResponse) = stub(path to responses.toList())

    @Test
    fun sendsTheKeyFieldMaskAndOptions() = runTest {
        val http = answering(Fixtures.response("google/routes.json"))
        val options = RouteOptions(avoid = setOf(Avoid.TOLLS, Avoid.FERRIES), departureTimeMillis = now + 3_600_000, language = "ar")
        google(http).routes(RouteRequest(origin, destination, options))

        val request = http.requests.single()
        assertEquals("https://routes.googleapis.com/directions/v2:computeRoutes", request.url)
        assertEquals("POST", request.method)
        assertEquals("test-key", request.headers["X-Goog-Api-Key"])
        assertEquals("com.example.app", request.headers["X-Android-Package"])
        assertEquals("AABBCCDD", request.headers["X-Android-Cert"])
        assertEquals("application/json", request.headers["Content-Type"])
        assertEquals(
            "routes.distanceMeters,routes.duration,routes.staticDuration,routes.polyline.encodedPolyline,routes.description," +
                "routes.warnings,routes.legs.steps.distanceMeters,routes.legs.steps.staticDuration," +
                "routes.legs.steps.polyline.encodedPolyline,routes.legs.steps.navigationInstruction.instructions",
            request.headers["X-Goog-FieldMask"],
        )

        val body = request.jsonBody()
        val latLng = body.getJSONObject("origin").getJSONObject("location").getJSONObject("latLng")
        assertEquals(30.0444, latLng.getDouble("latitude"), 0.0)
        assertEquals(31.2357, latLng.getDouble("longitude"), 0.0)
        assertEquals("DRIVE", body.getString("travelMode"))
        assertEquals("TRAFFIC_AWARE", body.getString("routingPreference"))
        assertEquals(true, body.getBoolean("computeAlternativeRoutes"))
        assertEquals("HIGH_QUALITY", body.getString("polylineQuality"))
        assertEquals("2027-01-15T09:00:00Z", body.getString("departureTime"))
        assertEquals("ar", body.getString("languageCode"))
        assertEquals(setOf("avoidTolls", "avoidFerries"), body.getJSONObject("routeModifiers").keys().asSequence().toSet())
    }

    @Test
    fun walkingSendsNoTrafficOrRoadOptions() = runTest {
        val http = answering(Fixtures.response("google/routes.json"))
        val options = RouteOptions(mode = TravelMode.WALKING, avoid = setOf(Avoid.TOLLS, Avoid.HIGHWAYS), departureTimeMillis = now + 3_600_000)
        google(http).routes(RouteRequest(origin, destination, options))

        val body = http.requests.single().jsonBody()
        assertEquals("WALK", body.getString("travelMode"))
        assertFalse(body.has("routingPreference"))
        assertFalse(body.has("routeModifiers"))
        assertFalse(body.has("departureTime"))
    }

    @Test
    fun travelModesTrafficAndDepartureTimes() = runTest {
        val http = answering(Fixtures.response("google/routes.json"))
        val google = google(http, androidPackage = null, certificate = null)
        for (options in listOf(
            RouteOptions(mode = TravelMode.CYCLING),
            RouteOptions(mode = TravelMode.MOTORCYCLE, avoid = setOf(Avoid.HIGHWAYS)),
            RouteOptions(departureTimeMillis = now + 600_000, trafficAware = false),
            RouteOptions(departureTimeMillis = now - 600_000),
        )) {
            google.routes(RouteRequest(origin, destination, options))
        }

        val requests = http.requests
        val bodies = requests.map { it.jsonBody() }
        assertNull(requests[0].headers["X-Android-Package"])
        assertNull(requests[0].headers["X-Android-Cert"])
        assertEquals("BICYCLE", bodies[0].getString("travelMode"))
        assertEquals("TWO_WHEELER", bodies[1].getString("travelMode"))
        assertEquals("TRAFFIC_AWARE", bodies[1].getString("routingPreference"))
        assertEquals(setOf("avoidHighways"), bodies[1].getJSONObject("routeModifiers").keys().asSequence().toSet())
        assertFalse(bodies[2].has("routingPreference"))
        assertFalse(bodies[2].has("departureTime"))
        assertEquals("TRAFFIC_AWARE", bodies[3].getString("routingPreference"))
        assertFalse(bodies[3].has("departureTime"))
    }

    @Test
    fun readsRoutesAndSteps() = runTest {
        val routes = google(answering(Fixtures.response("google/routes.json"))).routes(RouteRequest(origin, destination))
        assertEquals(2, routes.size)

        val main = routes[0]
        assertEquals(10000, main.distanceMeters)
        assertEquals(1300, main.durationSeconds)
        assertEquals(1100, main.typicalDurationSeconds)
        assertEquals("Main Street", main.name)
        assertEquals(Fixtures.path("P"), main.coordinates)
        assertNull(main.hasTolls)
        assertEquals(emptyList<String>(), main.warnings)
        assertEquals(listOf("Head east on Main Street", "Continue onto Ring Road"), main.steps.map { it.instruction })
        assertEquals(listOf(2000, 8000), main.steps.map { it.distanceMeters })
        assertEquals(listOf(220, 880), main.steps.map { it.durationSeconds })
        assertEquals(5, main.steps[0].coordinates.size)

        val north = routes[1]
        assertEquals(1251, north.durationSeconds)
        assertEquals(1190, north.typicalDurationSeconds)
        assertEquals(listOf("This route has restricted usage or private roads."), north.warnings)
        assertEquals(listOf("Turn left onto North Road"), north.steps.map { it.instruction })
    }

    @Test
    fun anEmptyAnswerMeansNoRoute() = runTest {
        assertEquals(emptyList<Route>(), google(answering(Fixtures.response("google/empty.json"))).routes(RouteRequest(origin, destination)))
    }

    @Test
    fun errors() = runTest {
        suspend fun routesWith(response: HttpResponse) = google(answering(response)).routes(RouteRequest(origin, destination))

        assertRouteException<RouteException.BadCredentials>(
            "The service didn't accept the credentials: API key not valid. Please pass a valid API key.",
        ) { routesWith(Fixtures.response("google/error-api-key.json", 400)) }
        assertRouteException<RouteException.BadCredentials>("The service didn't accept the credentials: Permission denied on the service.") {
            routesWith(response(403, """{"error":{"code":403,"message":"Permission denied on the service.","status":"PERMISSION_DENIED"}}"""))
        }
        assertRouteException<RouteException.QuotaExceeded>(
            "The service's request limit was reached: Quota exceeded for quota metric 'Compute Routes requests' and limit " +
                "'Compute Routes requests per minute'.",
        ) { routesWith(Fixtures.response("google/error-quota.json", 429)) }
        assertRouteException<RouteException.RequestFailed>("The service answered with HTTP 400: Origin and destination must be different.") {
            routesWith(response(400, """{"error":{"code":400,"message":"Origin and destination must be different.","status":"INVALID_ARGUMENT"}}"""))
        }
        assertRouteException<RouteException.RequestFailed>("The service answered with HTTP 502: Bad Gateway") {
            routesWith(response(502, "Bad Gateway"))
        }
        assertRouteException<RouteException.InvalidResponse>("The service's answer couldn't be read: Google's answer isn't the expected JSON.") {
            routesWith(response(200, "<html>"))
        }
    }
}
