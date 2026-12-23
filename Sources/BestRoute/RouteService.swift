import Foundation

/// A source of routes. Conform to it to give ``RouteFinder`` a service of your own.
public protocol RouteService: Sendable {
    /// A short name for ``Route/service`` and route ids, such as `google`.
    var name: String { get }

    /// Returns the routes the service found, or an empty array. Throws ``RouteError`` when the service fails.
    func routes(for request: RouteRequest) async throws -> [Route]
}

/// The two points and the options of one search.
public struct RouteRequest: Sendable {
    public var origin: Coordinate
    public var destination: Coordinate
    public var options: RouteOptions

    public init(origin: Coordinate, destination: Coordinate, options: RouteOptions = RouteOptions()) {
        self.origin = origin
        self.destination = destination
        self.options = options
    }
}
