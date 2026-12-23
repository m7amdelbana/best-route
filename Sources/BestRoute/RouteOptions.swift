import Foundation

/// How the trip is made. Apple Maps has no motorcycle routes.
public enum TravelMode: String, Sendable, CaseIterable, Codable {
    case driving
    case walking
    case cycling
    case motorcycle
}

/// Road features to stay off.
///
/// Google avoids all three on driving and motorcycle routes. The Apple Maps Server API avoids only tolls,
/// and MapKit avoids tolls and highways on iOS 16, macOS 13 and later.
public enum Avoid: String, Sendable, CaseIterable, Codable {
    case tolls
    case highways
    case ferries
}

/// How ``RouteFinder`` orders the routes it found.
public enum RoutePreference: Sendable {
    /// Shortest travel time first.
    case fastest

    /// Shortest distance first.
    case shortest

    /// The shortest of the routes that are at most 5% or 2 minutes (whichever is more) slower than the fastest,
    /// followed by the slower routes, fastest first.
    case balanced

    /// Lowest score first. A score that isn't a number puts the route last.
    case custom(@Sendable (Route) -> Double)
}

/// What to ask the services for and how to rank their answers.
public struct RouteOptions: Sendable {
    public var mode: TravelMode
    public var preference: RoutePreference

    /// Road features to stay off. Routes known to use one anyway are ranked after the others.
    public var avoid: Set<Avoid>

    /// When to leave. `nil` or a time in the past means now.
    public var departure: Date?

    /// Whether Google takes traffic into account, which it bills as Routes Pro. Apple always does.
    public var trafficAware: Bool

    /// A BCP 47 language code for names and instructions, such as `ar` or `en-US`. MapKit uses the device's language.
    public var language: String?

    /// The most routes to return, at least 1. `nil` returns all of them.
    public var limit: Int?

    /// The share of their paths two routes must have in common to be merged into one. A value above 1 keeps every route.
    public var mergeThreshold: Double

    public init(
        mode: TravelMode = .driving,
        preference: RoutePreference = .fastest,
        avoid: Set<Avoid> = [],
        departure: Date? = nil,
        trafficAware: Bool = true,
        language: String? = nil,
        limit: Int? = nil,
        mergeThreshold: Double = 0.9
    ) {
        self.mode = mode
        self.preference = preference
        self.avoid = avoid
        self.departure = departure
        self.trafficAware = trafficAware
        self.language = language
        self.limit = limit
        self.mergeThreshold = mergeThreshold
    }
}
