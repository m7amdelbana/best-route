import Foundation

enum Ranking {
    private static let balancedSlackShare = 0.05
    private static let balancedSlackSeconds = 120.0

    static func rank(_ routes: [Route], for request: RouteRequest) -> [Route] {
        let options = request.options
        let grid = Grid(from: request.origin, to: request.destination)
        let keys = sortKeys(for: routes, options: options)
        var kept: [Route] = []
        var shapes: [RouteShape] = []
        for index in routes.indices.sorted(by: { keys[$0] < keys[$1] }) {
            let route = routes[index]
            let shape = RouteShape(route.coordinates, grid: grid)
            if let match = shapes.firstIndex(where: { $0.similarity(to: shape) >= options.mergeThreshold }) {
                if route.service != kept[match].service, !kept[match].alsoFoundBy.contains(route.service) {
                    kept[match].alsoFoundBy.append(route.service)
                }
            } else {
                kept.append(route)
                shapes.append(shape)
            }
        }
        if let limit = options.limit {
            kept = Array(kept.prefix(max(1, limit)))
        }
        return labeled(kept)
    }

    private struct SortKey: Comparable {
        let breaksAvoid: Bool
        let tier: Int
        let primary: Double
        let duration: Int
        let distance: Int
        let position: Int

        static func < (lhs: SortKey, rhs: SortKey) -> Bool {
            (lhs.breaksAvoid ? 1 : 0, lhs.tier, lhs.primary, lhs.duration, lhs.distance, lhs.position)
                < (rhs.breaksAvoid ? 1 : 0, rhs.tier, rhs.primary, rhs.duration, rhs.distance, rhs.position)
        }
    }

    private static func sortKeys(for routes: [Route], options: RouteOptions) -> [SortKey] {
        let breaks = routes.map { $0.breaksAvoid(options.avoid) }
        var fastestByGroup: [Bool: Int] = [:]
        for (route, breaksAvoid) in zip(routes, breaks) {
            fastestByGroup[breaksAvoid] = min(fastestByGroup[breaksAvoid, default: .max], route.durationSeconds)
        }
        return routes.enumerated().map { position, route in
            let duration = Double(route.durationSeconds)
            let distance = Double(route.distanceMeters)
            let ranking: (tier: Int, primary: Double)
            switch options.preference {
            case .fastest:
                ranking = (0, duration)
            case .shortest:
                ranking = (0, distance)
            case .balanced:
                let fastest = Double(fastestByGroup[breaks[position], default: route.durationSeconds])
                let slack = max(fastest * balancedSlackShare, balancedSlackSeconds)
                ranking = duration <= fastest + slack ? (0, distance) : (1, duration)
            case .custom(let score):
                let value = score(route)
                ranking = (0, value.isNaN ? .infinity : value)
            }
            return SortKey(
                breaksAvoid: breaks[position],
                tier: ranking.tier,
                primary: ranking.primary,
                duration: route.durationSeconds,
                distance: route.distanceMeters,
                position: position
            )
        }
    }

    private static func labeled(_ routes: [Route]) -> [Route] {
        let fastest = routes.indices.min { routes[$0].durationSeconds < routes[$1].durationSeconds }
        let shortest = routes.indices.min { routes[$0].distanceMeters < routes[$1].distanceMeters }
        let someHaveTolls = routes.contains { $0.hasTolls == true }
        return routes.enumerated().map { index, route in
            var route = route
            route.labels = []
            if index == 0 { route.labels.insert(.best) }
            if index == fastest { route.labels.insert(.fastest) }
            if index == shortest { route.labels.insert(.shortest) }
            if someHaveTolls, route.hasTolls == false { route.labels.insert(.noTolls) }
            return route
        }
    }
}

private extension Route {
    func breaksAvoid(_ avoid: Set<Avoid>) -> Bool {
        (avoid.contains(.tolls) && hasTolls == true) || (avoid.contains(.highways) && hasHighways == true)
    }
}

struct Grid {
    private static let metersPerDegree = 111_320.0
    private static let minimumCellMeters = 25.0
    private static let cellsPerTrip = 1_000.0

    let cellMeters: Double
    private let metersPerLongitudeDegree: Double

    init(from origin: Coordinate, to destination: Coordinate) {
        metersPerLongitudeDegree = Self.metersPerDegree * cos(origin.latitude * .pi / 180)
        let dx = (destination.longitude - origin.longitude) * metersPerLongitudeDegree
        let dy = (destination.latitude - origin.latitude) * Self.metersPerDegree
        cellMeters = max(Self.minimumCellMeters, (dx * dx + dy * dy).squareRoot() / Self.cellsPerTrip)
    }

    func x(_ coordinate: Coordinate) -> Double {
        coordinate.longitude * metersPerLongitudeDegree
    }

    func y(_ coordinate: Coordinate) -> Double {
        coordinate.latitude * Self.metersPerDegree
    }
}

struct RouteShape {
    private static let samplesPerCell = 2.5
    private static let maximumSamples = 20_000.0
    private static let neighbors: [Int64] = [-1, 0, 1]

    private let cells: Set<Int64>

    init(_ coordinates: [Coordinate], grid: Grid) {
        func cell(_ x: Double, _ y: Double) -> Int64 {
            Self.key(Int64((x / grid.cellMeters).rounded(.down)), Int64((y / grid.cellMeters).rounded(.down)))
        }

        let points = coordinates.filter(\.isValid)
        let xs = points.map(grid.x)
        let ys = points.map(grid.y)
        var cells = Set<Int64>()
        if points.count == 1 {
            cells.insert(cell(xs[0], ys[0]))
        }
        let dxs = zip(xs, xs.dropFirst()).map { $1 - $0 }
        let dys = zip(ys, ys.dropFirst()).map { $1 - $0 }
        let lengths = zip(dxs, dys).map { ($0 * $0 + $1 * $1).squareRoot() }
        let spacing = max(grid.cellMeters / Self.samplesPerCell, lengths.reduce(0, +) / Self.maximumSamples)
        for segment in lengths.indices {
            let samples = max(1, Int((lengths[segment] / spacing).rounded(.up)))
            for sample in 0...samples {
                let fraction = Double(sample) / Double(samples)
                cells.insert(cell(xs[segment] + dxs[segment] * fraction, ys[segment] + dys[segment] * fraction))
            }
        }
        self.cells = cells
    }

    func similarity(to other: RouteShape) -> Double {
        min(overlap(with: other), other.overlap(with: self))
    }

    private func overlap(with other: RouteShape) -> Double {
        guard !cells.isEmpty, !other.cells.isEmpty else { return 0 }
        let near = cells.reduce(0) { count, cell in other.hasCell(near: cell) ? count + 1 : count }
        return Double(near) / Double(cells.count)
    }

    private func hasCell(near cell: Int64) -> Bool {
        let column = cell >> 32
        let row = Int64(Int32(truncatingIfNeeded: cell))
        return Self.neighbors.contains { columnStep in
            Self.neighbors.contains { rowStep in cells.contains(Self.key(column + columnStep, row + rowStep)) }
        }
    }

    private static func key(_ column: Int64, _ row: Int64) -> Int64 {
        column << 32 | (row & 0xFFFF_FFFF)
    }
}
