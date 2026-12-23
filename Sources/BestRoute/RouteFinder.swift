import Foundation

/// Asks every service at the same time, merges routes that follow the same road and ranks the rest.
///
/// A search succeeds when at least one service answers. The services that failed are listed in ``RouteResult/failures``.
public struct RouteFinder: Sendable {
    public let services: [any RouteService]

    public init(services: [any RouteService]) {
        self.services = services
    }

    public init(_ services: any RouteService...) {
        self.init(services: services)
    }

    /// Finds routes between the two points.
    ///
    /// Throws ``RouteError/allServicesFailed(_:)`` when no service answers, and `CancellationError` when the task is cancelled.
    public func routes(from origin: Coordinate, to destination: Coordinate, options: RouteOptions = RouteOptions()) async throws -> RouteResult {
        guard !services.isEmpty else { throw RouteError.noServices }
        guard origin.isValid else { throw RouteError.invalidCoordinate(origin) }
        guard destination.isValid else { throw RouteError.invalidCoordinate(destination) }

        let request = RouteRequest(origin: origin, destination: destination, options: options)
        let answers = await withTaskGroup(of: (Int, Answer).self) { group in
            for (index, service) in services.enumerated() {
                group.addTask { (index, await Self.ask(service, for: request)) }
            }
            return await group.reduce(into: [(Int, Answer)]()) { $0.append($1) }.sorted { $0.0 < $1.0 }.map(\.1)
        }
        try Task.checkCancellation()

        var routes: [Route] = []
        var failures: [ServiceFailure] = []
        for (service, answer) in zip(Self.uniqueNames(services.map(\.name)), answers) {
            switch answer {
            case .success(let found):
                for (number, var route) in found.enumerated() {
                    route.id = "\(service)-\(number + 1)"
                    route.service = service
                    route.labels = []
                    route.alsoFoundBy = []
                    routes.append(route)
                }
            case .failure(let error):
                failures.append(ServiceFailure(service: service, error: error))
            }
        }
        if failures.count == services.count {
            throw RouteError.allServicesFailed(failures)
        }
        return RouteResult(routes: Ranking.rank(routes, for: request), failures: failures)
    }

    static func uniqueNames(_ names: [String]) -> [String] {
        var used = Set<String>()
        return names.map { name in
            var candidate = name
            var number = 1
            while !used.insert(candidate).inserted {
                number += 1
                candidate = "\(name)\(number)"
            }
            return candidate
        }
    }

    private typealias Answer = Result<[Route], RouteError>

    private static func ask(_ service: any RouteService, for request: RouteRequest) async -> Answer {
        do {
            return .success(try await service.routes(for: request))
        } catch let error as RouteError {
            return .failure(error)
        } catch is CancellationError {
            return .failure(.requestFailed(status: 0, message: "The service stopped before it answered."))
        } catch {
            return .failure(.requestFailed(status: 0, message: error.localizedDescription))
        }
    }
}
