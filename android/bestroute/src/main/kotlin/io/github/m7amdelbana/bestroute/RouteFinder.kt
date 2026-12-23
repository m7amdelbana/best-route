package io.github.m7amdelbana.bestroute

import android.os.Handler
import android.os.Looper
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import java.util.concurrent.atomic.AtomicBoolean

/** Receives the outcome of a search on the main thread. */
public interface RouteCallback {
    public fun onRoutes(result: RouteResult)

    public fun onError(error: RouteException)
}

/** Stops a search started with a [RouteCallback]. The callback isn't called after [cancel]. */
public fun interface Cancellable {
    public fun cancel()
}

/**
 * Asks every service at the same time, merges routes that follow the same road and ranks the rest.
 *
 * A search succeeds when at least one service answers. The services that failed are listed in [RouteResult.failures].
 */
public class RouteFinder(public val services: List<RouteService>) {

    public constructor(vararg services: RouteService) : this(services.toList())

    internal var deliver: (() -> Unit) -> Unit = { block -> mainHandler.post { block() } }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    /** Finds routes between the two points. Throws [RouteException.AllServicesFailed] when no service answers. */
    public suspend fun routes(from: Coordinate, to: Coordinate, options: RouteOptions = RouteOptions()): RouteResult {
        if (services.isEmpty()) throw RouteException.NoServices()
        if (!from.isValid) throw RouteException.InvalidCoordinate(from)
        if (!to.isValid) throw RouteException.InvalidCoordinate(to)

        val request = RouteRequest(from, to, options)
        val names = uniqueNames(services.map { it.name })
        val answers = coroutineScope {
            services.map { service -> async { service.ask(request) } }.awaitAll()
        }

        val routes = ArrayList<Route>()
        val failures = ArrayList<ServiceFailure>()
        answers.forEachIndexed { index, answer ->
            val service = names[index]
            answer
                .onSuccess { found ->
                    found.mapIndexedTo(routes) { number, route ->
                        route.copy(id = "$service-${number + 1}", service = service, labels = emptySet(), alsoFoundBy = emptyList())
                    }
                }
                .onFailure { failures += ServiceFailure(service, it.asRouteException()) }
        }
        if (failures.size == services.size) throw RouteException.AllServicesFailed(failures)
        return RouteResult(Ranking.rank(routes, request), failures)
    }

    /** Finds routes in the background and calls [callback] on the main thread, for code that doesn't use coroutines. */
    @JvmOverloads
    public fun routes(
        from: Coordinate,
        to: Coordinate,
        options: RouteOptions = RouteOptions(),
        callback: RouteCallback,
    ): Cancellable {
        val cancelled = AtomicBoolean(false)
        val job = scope.launch {
            val outcome = try {
                Result.success(routes(from, to, options))
            } catch (error: Exception) {
                ensureActive()
                Result.failure(error)
            }
            deliver {
                if (!cancelled.get()) outcome.fold(callback::onRoutes) { callback.onError(it.asRouteException()) }
            }
        }
        return Cancellable {
            cancelled.set(true)
            job.cancel()
        }
    }
}

internal fun uniqueNames(names: List<String>): List<String> {
    val used = HashSet<String>()
    return names.map { name ->
        var candidate = name
        var number = 1
        while (!used.add(candidate)) candidate = "$name${++number}"
        candidate
    }
}

private val mainHandler by lazy { Handler(Looper.getMainLooper()) }

private suspend fun RouteService.ask(request: RouteRequest): Result<List<Route>> = try {
    Result.success(routes(request))
} catch (error: Exception) {
    currentCoroutineContext().ensureActive()
    Result.failure(error)
}

private fun Throwable.asRouteException(): RouteException =
    this as? RouteException ?: RouteException.RequestFailed(0, message ?: javaClass.simpleName)
