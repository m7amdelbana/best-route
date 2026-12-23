package io.github.m7amdelbana.bestroute

import kotlin.math.PI
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.sqrt

internal object Ranking {
    private const val BALANCED_SLACK_SHARE = 0.05
    private const val BALANCED_SLACK_SECONDS = 120.0

    fun rank(routes: List<Route>, request: RouteRequest): List<Route> {
        val options = request.options
        val grid = Grid(request.origin, request.destination)
        val keys = sortKeys(routes, options)
        val kept = ArrayList<Route>()
        val shapes = ArrayList<RouteShape>()
        for (index in routes.indices.sortedBy { keys[it] }) {
            val route = routes[index]
            val shape = RouteShape(route.coordinates, grid)
            val match = shapes.indexOfFirst { it.similarity(shape) >= options.mergeThreshold }
            if (match < 0) {
                kept += route
                shapes += shape
            } else if (route.service != kept[match].service && route.service !in kept[match].alsoFoundBy) {
                kept[match] = kept[match].copy(alsoFoundBy = kept[match].alsoFoundBy + route.service)
            }
        }
        return labeled(options.limit?.let { kept.take(it.coerceAtLeast(1)) } ?: kept)
    }

    private class SortKey(
        val breaksAvoid: Boolean,
        val tier: Int,
        val primary: Double,
        val duration: Int,
        val distance: Int,
        val position: Int,
    ) : Comparable<SortKey> {
        override fun compareTo(other: SortKey): Int =
            compareValuesBy(this, other, { it.breaksAvoid }, { it.tier }, { it.primary }, { it.duration }, { it.distance }, { it.position })
    }

    private fun sortKeys(routes: List<Route>, options: RouteOptions): List<SortKey> {
        val breaks = routes.map { it.breaksAvoid(options.avoid) }
        val fastestByGroup = routes.indices.groupBy { breaks[it] }.mapValues { (_, group) -> group.minOf { routes[it].durationSeconds } }
        return routes.mapIndexed { position, route ->
            val duration = route.durationSeconds.toDouble()
            val distance = route.distanceMeters.toDouble()
            val (tier, primary) = when (val preference = options.preference) {
                RoutePreference.Fastest -> 0 to duration
                RoutePreference.Shortest -> 0 to distance
                RoutePreference.Balanced -> {
                    val fastest = fastestByGroup.getValue(breaks[position]).toDouble()
                    val slack = maxOf(fastest * BALANCED_SLACK_SHARE, BALANCED_SLACK_SECONDS)
                    if (duration <= fastest + slack) 0 to distance else 1 to duration
                }
                is RoutePreference.Custom -> 0 to preference.score(route).let { if (it.isNaN()) Double.POSITIVE_INFINITY else it }
            }
            SortKey(breaks[position], tier, primary, route.durationSeconds, route.distanceMeters, position)
        }
    }

    private fun labeled(routes: List<Route>): List<Route> {
        val fastest = routes.indices.minByOrNull { routes[it].durationSeconds }
        val shortest = routes.indices.minByOrNull { routes[it].distanceMeters }
        val someHaveTolls = routes.any { it.hasTolls == true }
        return routes.mapIndexed { index, route ->
            route.copy(
                labels = buildSet {
                    if (index == 0) add(RouteLabel.BEST)
                    if (index == fastest) add(RouteLabel.FASTEST)
                    if (index == shortest) add(RouteLabel.SHORTEST)
                    if (someHaveTolls && route.hasTolls == false) add(RouteLabel.NO_TOLLS)
                },
            )
        }
    }

    private fun Route.breaksAvoid(avoid: Set<Avoid>): Boolean =
        (Avoid.TOLLS in avoid && hasTolls == true) || (Avoid.HIGHWAYS in avoid && hasHighways == true)
}

internal class Grid(origin: Coordinate, destination: Coordinate) {
    private val metersPerLongitudeDegree = METERS_PER_DEGREE * cos(origin.latitude * PI / 180)

    val cellMeters: Double

    init {
        val dx = (destination.longitude - origin.longitude) * metersPerLongitudeDegree
        val dy = (destination.latitude - origin.latitude) * METERS_PER_DEGREE
        cellMeters = maxOf(MIN_CELL_METERS, sqrt(dx * dx + dy * dy) / CELLS_PER_TRIP)
    }

    fun x(coordinate: Coordinate): Double = coordinate.longitude * metersPerLongitudeDegree

    fun y(coordinate: Coordinate): Double = coordinate.latitude * METERS_PER_DEGREE

    private companion object {
        const val METERS_PER_DEGREE = 111_320.0
        const val MIN_CELL_METERS = 25.0
        const val CELLS_PER_TRIP = 1_000.0
    }
}

internal class RouteShape(coordinates: List<Coordinate>, private val grid: Grid) {
    private val cells: Set<Long> = cells(coordinates.filter { it.isValid })

    fun similarity(other: RouteShape): Double = minOf(overlap(other), other.overlap(this))

    private fun overlap(other: RouteShape): Double {
        if (cells.isEmpty() || other.cells.isEmpty()) return 0.0
        return cells.count(other::hasCellNear).toDouble() / cells.size
    }

    private fun hasCellNear(cell: Long): Boolean {
        val column = cell shr 32
        val row = cell.toInt().toLong()
        return NEIGHBORS.any { columnStep -> NEIGHBORS.any { rowStep -> key(column + columnStep, row + rowStep) in cells } }
    }

    private fun cells(points: List<Coordinate>): Set<Long> = buildSet {
        val xs = points.map(grid::x)
        val ys = points.map(grid::y)
        if (points.size == 1) add(cell(xs[0], ys[0]))
        val dxs = (1 until points.size).map { xs[it] - xs[it - 1] }
        val dys = (1 until points.size).map { ys[it] - ys[it - 1] }
        val lengths = dxs.zip(dys) { dx, dy -> sqrt(dx * dx + dy * dy) }
        val spacing = maxOf(grid.cellMeters / SAMPLES_PER_CELL, lengths.sum() / MAX_SAMPLES)
        for (segment in lengths.indices) {
            val samples = ceil(lengths[segment] / spacing).toInt().coerceAtLeast(1)
            for (sample in 0..samples) {
                val fraction = sample.toDouble() / samples
                add(cell(xs[segment] + dxs[segment] * fraction, ys[segment] + dys[segment] * fraction))
            }
        }
    }

    private fun cell(x: Double, y: Double): Long =
        key(floor(x / grid.cellMeters).toLong(), floor(y / grid.cellMeters).toLong())

    private companion object {
        const val SAMPLES_PER_CELL = 2.5
        const val MAX_SAMPLES = 20_000
        val NEIGHBORS = longArrayOf(-1, 0, 1)

        fun key(column: Long, row: Long): Long = (column shl 32) or (row and 0xFFFF_FFFFL)
    }
}
