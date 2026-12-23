import Foundation
#if canImport(MapKit)
import MapKit
#endif

/// What stands out about a route among the ones returned.
public enum RouteLabel: String, Sendable, CaseIterable, Codable {
    /// First in the ranking.
    case best

    /// Shortest travel time.
    case fastest

    /// Shortest distance.
    case shortest

    /// Has no tolls while another returned route has them.
    case noTolls
}

/// One maneuver of a route and the path it covers.
public struct RouteStep: Hashable, Sendable {
    public var instruction: String
    public var distanceMeters: Int
    public var durationSeconds: Int?
    public var coordinates: [Coordinate]

    public init(instruction: String, distanceMeters: Int, durationSeconds: Int? = nil, coordinates: [Coordinate] = []) {
        self.instruction = instruction
        self.distanceMeters = distanceMeters
        self.durationSeconds = durationSeconds
        self.coordinates = coordinates
    }
}

/// A route between the two points.
///
/// Services fill in the route itself; ``RouteFinder`` sets ``id``, ``service``, ``labels`` and ``alsoFoundBy``.
public struct Route: Hashable, Sendable, Identifiable {
    /// Unique within one result, such as `google-1`.
    public internal(set) var id = ""

    /// The name of the service that found the route.
    public internal(set) var service = ""

    public var name: String?
    public var distanceMeters: Int

    /// Expected travel time, with traffic when the service takes it into account.
    public var durationSeconds: Int

    /// Travel time without traffic, when the service reports it.
    public var typicalDurationSeconds: Int?

    /// Whether the route has tolls, or `nil` when the service doesn't say.
    public var hasTolls: Bool?

    /// Whether the route uses highways, or `nil` when the service doesn't say.
    public var hasHighways: Bool?

    public var coordinates: [Coordinate]
    public var steps: [RouteStep]

    /// Notices the service asks apps to show with the route.
    public var warnings: [String]

    public internal(set) var labels: Set<RouteLabel> = []

    /// The other services that found the same road.
    public internal(set) var alsoFoundBy: [String] = []

    public init(
        distanceMeters: Int,
        durationSeconds: Int,
        coordinates: [Coordinate],
        name: String? = nil,
        typicalDurationSeconds: Int? = nil,
        hasTolls: Bool? = nil,
        hasHighways: Bool? = nil,
        steps: [RouteStep] = [],
        warnings: [String] = []
    ) {
        self.distanceMeters = distanceMeters
        self.durationSeconds = durationSeconds
        self.coordinates = coordinates
        self.name = name
        self.typicalDurationSeconds = typicalDurationSeconds
        self.hasTolls = hasTolls
        self.hasHighways = hasHighways
        self.steps = steps
        self.warnings = warnings
    }

    /// The path in Google's encoded polyline format, which the Maps SDKs and Static Maps accept.
    public var encodedPolyline: String {
        Polyline.encode(coordinates)
    }
}

#if canImport(MapKit) && !os(watchOS)
extension Route {
    /// The path as an overlay for a MapKit map view.
    public var mapKitPolyline: MKPolyline {
        let points = coordinates.map(\.locationCoordinate)
        return MKPolyline(coordinates: points, count: points.count)
    }
}
#endif

/// The ranked routes, and the services that failed while others answered.
public struct RouteResult: Sendable {
    public let routes: [Route]
    public let failures: [ServiceFailure]

    public init(routes: [Route], failures: [ServiceFailure]) {
        self.routes = routes
        self.failures = failures
    }

    /// The first route, or `nil` when no service found one.
    public var best: Route? {
        routes.first
    }
}

/// A service that failed while others answered.
public struct ServiceFailure: Sendable, Equatable {
    public let service: String
    public let error: RouteError

    public init(service: String, error: RouteError) {
        self.service = service
        self.error = error
    }

    /// The service's name and error, such as `apple: The service didn't accept the credentials: Not Authorized`.
    public var message: String {
        "\(service): \(error.localizedDescription)"
    }
}
