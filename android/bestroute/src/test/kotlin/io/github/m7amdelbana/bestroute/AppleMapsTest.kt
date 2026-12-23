package io.github.m7amdelbana.bestroute

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.util.Base64

class AppleMapsTest {
    private val origin = Coordinate(30.0444, 31.2357)
    private val destination = Coordinate(29.9792, 31.1342)
    private var now = 1_800_000_000_000L
    private val tokenPath = "/v1/token"
    private val directionsPath = "/v1/directions"

    private fun answering(directions: List<HttpResponse> = listOf(Fixtures.response("apple/directions.json"))) =
        stub(tokenPath to listOf(Fixtures.response("apple/token.json")), directionsPath to directions)

    private fun apple(http: StubHttp) = AppleMaps("maps-token", http).apply { clock = { now } }

    @Test
    fun tradesTheTokenAndAsksForDirections() = runTest {
        val http = answering()
        val options = RouteOptions(avoid = setOf(Avoid.TOLLS, Avoid.HIGHWAYS), departureTimeMillis = now + 3_600_000, language = "en-US")
        apple(http).routes(RouteRequest(origin, destination, options))

        val tokenRequest = http.requestsTo(tokenPath).single()
        assertEquals("https://maps-api.apple.com/v1/token", tokenRequest.url)
        assertEquals("Bearer maps-token", tokenRequest.headers["Authorization"])

        val directionsRequest = http.requestsTo(directionsPath).single()
        assertEquals("Bearer access-token-1", directionsRequest.headers["Authorization"])
        assertEquals(
            "https://maps-api.apple.com/v1/directions?origin=30.044400,31.235700&destination=29.979200,31.134200" +
                "&transportType=Automobile&requestsAlternateRoutes=true&avoid=Tolls&departureDate=2027-01-15T09:00:00Z&lang=en-US",
            directionsRequest.url,
        )
    }

    @Test
    fun travelModes() = runTest {
        val http = answering()
        val apple = apple(http)
        apple.routes(RouteRequest(origin, destination, RouteOptions(mode = TravelMode.WALKING)))
        apple.routes(RouteRequest(origin, destination, RouteOptions(mode = TravelMode.CYCLING, departureTimeMillis = now - 60_000)))

        val urls = http.requestsTo(directionsPath).map { it.url }
        assertTrue(urls[0].endsWith("&transportType=Walking&requestsAlternateRoutes=true"))
        assertTrue(urls[1].endsWith("&transportType=Cycling&requestsAlternateRoutes=true"))
        assertRouteException<RouteException.UnsupportedMode>("This service doesn't offer motorcycle routes.") {
            apple.routes(RouteRequest(origin, destination, RouteOptions(mode = TravelMode.MOTORCYCLE)))
        }
        assertEquals(3, http.requests.size)
    }

    @Test
    fun readsRoutesAndJoinsTheirStepPaths() = runTest {
        val routes = apple(answering()).routes(RouteRequest(origin, destination))
        assertEquals(2, routes.size)

        val main = routes[0]
        assertEquals("Main Street", main.name)
        assertEquals(10050, main.distanceMeters)
        assertEquals(1180, main.durationSeconds)
        assertEquals(false, main.hasTolls)
        assertEquals(41, main.coordinates.size)
        assertEquals(41, main.coordinates.toSet().size)
        assertEquals(listOf("Head east on Main Street", "The destination is on your right"), main.steps.map { it.instruction })
        assertEquals(listOf(350, 830), main.steps.map { it.durationSeconds })
        assertEquals(listOf(13, 29), main.steps.map { it.coordinates.size })
        for ((point, expected) in main.coordinates.zip(Fixtures.path("P2"))) {
            assertEquals(expected.latitude, point.latitude, 0.00001)
            assertEquals(expected.longitude, point.longitude, 0.00001)
        }

        val south = routes[1]
        assertNull(south.hasTolls)
        assertEquals(25, south.coordinates.size)
        assertEquals(2, south.steps.size)
    }

    @Test
    fun reusesTheAccessTokenUntilAMinuteBeforeItExpires() = runTest {
        val http = answering()
        val apple = apple(http)
        val request = RouteRequest(origin, destination)
        apple.routes(request)
        now += 1_730_000
        apple.routes(request)
        assertEquals(1, http.requestsTo(tokenPath).size)
        now += 20_000
        apple.routes(request)
        assertEquals(2, http.requestsTo(tokenPath).size)
    }

    @Test
    fun concurrentSearchesShareOneTokenTrade() = runTest {
        val http = answering()
        val apple = apple(http)
        val request = RouteRequest(origin, destination)
        List(4) { async(Dispatchers.Default) { apple.routes(request) } }.awaitAll()
        assertEquals(1, http.requestsTo(tokenPath).size)
    }

    @Test
    fun renewsTheAccessTokenOnceWhenDirectionsAnswer401() = runTest {
        val http = answering(listOf(Fixtures.response("apple/error-401.json", 401), Fixtures.response("apple/directions.json")))
        assertEquals(2, apple(http).routes(RouteRequest(origin, destination)).size)
        assertEquals(2, http.requestsTo(tokenPath).size)
        assertEquals(2, http.requestsTo(directionsPath).size)
    }

    @Test
    fun errors() = runTest {
        suspend fun routesWith(http: StubHttp) = apple(http).routes(RouteRequest(origin, destination))

        assertRouteException<RouteException.BadCredentials>(
            "The service didn't accept the credentials: Apple didn't accept the Maps token (Not Authorized).",
        ) { routesWith(stub(tokenPath to listOf(Fixtures.response("apple/error-401.json", 401)))) }
        assertRouteException<RouteException.BadCredentials>("The service didn't accept the credentials: Not Authorized") {
            routesWith(answering(listOf(Fixtures.response("apple/error-401.json", 401))))
        }
        assertRouteException<RouteException.QuotaExceeded>("The service's request limit was reached: Too Many Requests") {
            routesWith(answering(listOf(response(429, """{"error":{"message":"Too Many Requests","details":[]}}"""))))
        }
        assertRouteException<RouteException.RequestFailed>("The service answered with HTTP 500: oops") {
            routesWith(answering(listOf(response(500, "oops"))))
        }
        assertRouteException<RouteException.InvalidResponse>("The service's answer couldn't be read: Apple's token answer has no access token.") {
            routesWith(stub(tokenPath to listOf(response(200, "{}"))))
        }
    }

    @Test
    fun asksTheTokenProviderForMapsTokens() = runTest {
        val http = answering()
        AppleMaps(http) { "from-my-server" }.routes(RouteRequest(origin, destination))
        assertEquals("Bearer from-my-server", http.requestsTo(tokenPath).single().headers["Authorization"])
    }

    @Test
    fun signsMapsTokensApplesServerAccepts() = runTest {
        val keys = newKeyPair()
        val token = MapsTokenSigner("TEAM123456", "KEY1234567", pem(keys)).mapsToken(now)
        val (header, claims, signature) = token.split(".")

        val headerJson = JSONObject(String(Base64.getUrlDecoder().decode(header)))
        assertEquals("ES256", headerJson.getString("alg"))
        assertEquals("KEY1234567", headerJson.getString("kid"))
        assertEquals("JWT", headerJson.getString("typ"))

        val claimsJson = JSONObject(String(Base64.getUrlDecoder().decode(claims)))
        assertEquals("TEAM123456", claimsJson.getString("iss"))
        assertEquals(1_800_000_000L, claimsJson.getLong("iat"))
        assertEquals(1_800_000_600L, claimsJson.getLong("exp"))
        assertEquals("server_api", claimsJson.getString("scope"))

        assertEquals(64, Base64.getUrlDecoder().decode(signature).size)
        assertTrue(verifies(token, keys))
    }

    @Test
    fun acceptsKeysPastedBareOnOneLineOrWithEscapedNewlines() = runTest {
        val keys = newKeyPair()
        val bare = Base64.getEncoder().encodeToString(keys.private.encoded)
        val oneLine = pem(keys).replace("\n", "")
        val escaped = pem(keys).replace("\n", "\\n")
        for (pasted in listOf(bare, oneLine, escaped)) {
            assertTrue(verifies(MapsTokenSigner("T", "K", pasted).mapsToken(now), keys))
        }
    }

    @Test
    fun refusesABadPrivateKeyBeforeCallingApple() = runTest {
        assertRouteException<RouteException.BadCredentials>("The service didn't accept the credentials: The private key isn't a valid .p8 key.") {
            MapsTokenSigner("T", "K", "not a key").mapsToken(now)
        }
        val http = answering()
        assertRouteException<RouteException.BadCredentials> {
            AppleMaps("T", "K", "not a key", http).routes(RouteRequest(origin, destination))
        }
        assertEquals(0, http.requests.size)
    }

    @Test
    fun base64UrlMatchesTheJdk() {
        for (size in 0..40) {
            val bytes = ByteArray(size) { (it * 37 + 11).toByte() }
            assertEquals(Base64.getUrlEncoder().withoutPadding().encodeToString(bytes), Base64Url.encode(bytes))
            assertTrue(bytes.contentEquals(Base64Url.decode(Base64.getEncoder().encodeToString(bytes))))
        }
    }

    private fun newKeyPair(): KeyPair =
        KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }.generateKeyPair()

    private fun pem(keys: KeyPair): String =
        "-----BEGIN PRIVATE KEY-----\n" +
            Base64.getMimeEncoder(64, "\n".toByteArray()).encodeToString(keys.private.encoded) +
            "\n-----END PRIVATE KEY-----"

    private fun verifies(token: String, keys: KeyPair): Boolean {
        val signingInput = token.substringBeforeLast('.')
        val raw = Base64.getUrlDecoder().decode(token.substringAfterLast('.'))
        return Signature.getInstance("SHA256withECDSA").run {
            initVerify(keys.public)
            update(signingInput.toByteArray())
            verify(der(raw))
        }
    }

    private fun der(raw: ByteArray): ByteArray {
        fun integer(bytes: ByteArray): ByteArray {
            var value = bytes.dropWhile { it == 0.toByte() }.toByteArray()
            if (value.isEmpty() || value[0] < 0) value = byteArrayOf(0) + value
            return byteArrayOf(0x02, value.size.toByte()) + value
        }
        val sequence = integer(raw.copyOfRange(0, 32)) + integer(raw.copyOfRange(32, 64))
        return byteArrayOf(0x30, sequence.size.toByte()) + sequence
    }
}
