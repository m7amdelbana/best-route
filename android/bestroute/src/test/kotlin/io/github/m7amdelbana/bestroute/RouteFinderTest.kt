package io.github.m7amdelbana.bestroute

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.BlockingQueue
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

class RouteFinderTest {
    private val origin = Coordinate(30.0444, 31.2357)
    private val destination = Coordinate(30.0444, 31.3395)

    @Test
    fun asksEveryServiceAndRanksTheirRoutesTogether() = runTest {
        val google = FakeService("google") { listOf(Route(10000, 1300, Fixtures.path("P")), Route(13000, 1250, Fixtures.path("Q"))) }
        val apple = FakeService("apple") { listOf(Route(10050, 1180, Fixtures.path("P2")), Route(12000, 1400, Fixtures.path("R"))) }

        val result = RouteFinder(google, apple).routes(origin, destination)

        assertEquals(listOf("apple-1", "google-2", "apple-2"), result.routes.map { it.id })
        assertEquals(listOf("apple", "google", "apple"), result.routes.map { it.service })
        assertEquals(listOf("google"), result.best?.alsoFoundBy)
        assertEquals(setOf(RouteLabel.BEST, RouteLabel.FASTEST, RouteLabel.SHORTEST), result.best?.labels)
        assertEquals(emptyList<ServiceFailure>(), result.failures)
    }

    @Test
    fun keepsTheRoutesWhenAServiceFails() = runTest {
        val google = FakeService("google") { listOf(Route(10000, 1300, Fixtures.path("P"))) }
        val apple = FakeService("apple") { throw RouteException.BadCredentials("Not Authorized") }

        val result = RouteFinder(google, apple).routes(origin, destination)

        assertEquals(listOf("google-1"), result.routes.map { it.id })
        assertEquals("apple: The service didn't accept the credentials: Not Authorized", result.failures.single().message)
    }

    @Test
    fun throwsWhenEveryServiceFails() = runTest {
        val google = FakeService("google") { throw RouteException.QuotaExceeded("slow down") }
        val apple = FakeService("apple") { throw IllegalStateException("timed out") }

        val error = assertRouteException<RouteException.AllServicesFailed>(
            "Every route service failed. google: The service's request limit was reached: slow down apple: The request failed: timed out",
        ) { RouteFinder(google, apple).routes(origin, destination) }

        assertEquals(listOf("google", "apple"), error.failures.map { it.service })
        assertTrue(error.failures[1].error is RouteException.RequestFailed)
    }

    @Test
    fun aServiceThatTimesOutOnItsOwnCountsAsAFailure() = runTest {
        val google = FakeService("google") { listOf(Route(10000, 1300, Fixtures.path("P"))) }
        val apple = FakeService("apple") { withTimeout(10) { awaitCancellation() } }

        val result = RouteFinder(google, apple).routes(origin, destination)

        assertEquals(listOf("google-1"), result.routes.map { it.id })
        assertTrue(result.failures.single().error is RouteException.RequestFailed)
    }

    @Test
    fun noRoutesIsAnEmptyResult() = runTest {
        val result = RouteFinder(FakeService("google") { emptyList() }).routes(origin, destination)
        assertEquals(emptyList<Route>(), result.routes)
        assertNull(result.best)
        assertEquals(emptyList<ServiceFailure>(), result.failures)
    }

    @Test
    fun checksItsInput() = runTest {
        assertRouteException<RouteException.NoServices>(
            "No route services are set up. Give RouteFinder GoogleRoutes, AppleMaps or your own RouteService.",
        ) { RouteFinder(emptyList()).routes(origin, destination) }

        val finder = RouteFinder(FakeService("google") { emptyList() })
        assertRouteException<RouteException.InvalidCoordinate>("91.0,0.0 isn't a valid coordinate.") {
            finder.routes(Coordinate(91.0, 0.0), destination)
        }
        assertRouteException<RouteException.InvalidCoordinate>("0.0,NaN isn't a valid coordinate.") {
            finder.routes(origin, Coordinate(0.0, Double.NaN))
        }
    }

    @Test
    fun servicesWithTheSameNameGetNumbered() = runTest {
        val google = FakeService("google") { listOf(Route(1, 1, emptyList())) }
        val result = RouteFinder(google, google, google).routes(origin, destination)
        assertEquals(listOf("google-1", "google2-1", "google3-1"), result.routes.map { it.id })
        assertEquals(listOf("a", "a2", "a3"), uniqueNames(listOf("a", "a2", "a")))
    }

    @Test
    fun asksTheServicesAtTheSameTime() = runTest {
        val bothAsked = CompletableDeferred<Unit>()
        var asked = 0
        val waitForTheOther: suspend () -> List<Route> = {
            if (++asked == 2) bothAsked.complete(Unit)
            bothAsked.await()
            emptyList()
        }
        val finder = RouteFinder(FakeService("google", waitForTheOther), FakeService("apple", waitForTheOther))

        val result = withTimeout(1_000) { finder.routes(origin, destination) }

        assertEquals(emptyList<ServiceFailure>(), result.failures)
    }

    @Test
    fun callbacksReceiveRoutes() {
        val finder = RouteFinder(FakeService("google") { listOf(Route(10000, 1300, Fixtures.path("P"))) })
        finder.deliver = { it() }
        val delivered = LinkedBlockingQueue<Any>()

        finder.routes(origin, destination, callback = Recorder(delivered))

        val result = delivered.poll(5, TimeUnit.SECONDS) as RouteResult
        assertEquals(listOf("google-1"), result.routes.map { it.id })
    }

    @Test
    fun callbacksReceiveErrors() {
        val finder = RouteFinder(FakeService("google") { emptyList() })
        finder.deliver = { it() }
        val delivered = LinkedBlockingQueue<Any>()

        finder.routes(Coordinate(100.0, 0.0), destination, callback = Recorder(delivered))

        assertTrue(delivered.poll(5, TimeUnit.SECONDS) is RouteException.InvalidCoordinate)
    }

    @Test
    fun cancelledSearchesNeverCallBack() {
        val started = CountDownLatch(1)
        val finder = RouteFinder(
            FakeService("google") {
                started.countDown()
                awaitCancellation()
            },
        )
        finder.deliver = { it() }
        val delivered = LinkedBlockingQueue<Any>()

        val search = finder.routes(origin, destination, callback = Recorder(delivered))
        assertTrue(started.await(5, TimeUnit.SECONDS))
        search.cancel()

        assertNull(delivered.poll(300, TimeUnit.MILLISECONDS))
    }

    @Test
    fun errorMessages() {
        assertEquals("This service doesn't offer motorcycle routes.", RouteException.UnsupportedMode(TravelMode.MOTORCYCLE).message)
        assertEquals("The request failed: boom", RouteException.RequestFailed(0, "boom").message)
        assertEquals(
            "Every route service failed. google: The network request failed: offline",
            RouteException.AllServicesFailed(listOf(ServiceFailure("google", RouteException.Network("offline")))).message,
        )
    }

    private class Recorder(private val delivered: BlockingQueue<Any>) : RouteCallback {
        override fun onRoutes(result: RouteResult) = delivered.put(result)

        override fun onError(error: RouteException) = delivered.put(error)
    }
}
