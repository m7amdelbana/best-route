import Foundation

/// Why a search, or one service in it, failed.
public enum RouteError: Error, Sendable, Equatable {
    /// ``RouteFinder`` was given no services.
    case noServices

    /// A coordinate is out of range or isn't a number.
    case invalidCoordinate(Coordinate)

    /// The service doesn't offer routes for the travel mode.
    case unsupportedMode(TravelMode)

    /// The service refused the key or token, or the key isn't allowed to call it.
    case badCredentials(String)

    /// The service's rate limit or quota was reached.
    case quotaExceeded(String)

    /// The service answered with an error, or a custom service threw. `status` is 0 when there was no HTTP answer.
    case requestFailed(status: Int, message: String)

    /// The answer wasn't in the expected format.
    case invalidResponse(String)

    /// The request didn't reach the service, or its answer didn't arrive in time.
    case network(String)

    /// No service answered. The list has each service's error.
    case allServicesFailed([ServiceFailure])
}

extension RouteError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .noServices:
            "No route services are set up. Give RouteFinder GoogleRoutes, AppleMaps or your own RouteService."
        case .invalidCoordinate(let coordinate):
            "\(coordinate.latitude),\(coordinate.longitude) isn't a valid coordinate."
        case .unsupportedMode(let mode):
            "This service doesn't offer \(mode.rawValue) routes."
        case .badCredentials(let detail):
            "The service didn't accept the credentials: \(detail)"
        case .quotaExceeded(let detail):
            "The service's request limit was reached: \(detail)"
        case .requestFailed(let status, let detail):
            status > 0 ? "The service answered with HTTP \(status): \(detail)" : "The request failed: \(detail)"
        case .invalidResponse(let detail):
            "The service's answer couldn't be read: \(detail)"
        case .network(let detail):
            "The network request failed: \(detail)"
        case .allServicesFailed(let failures):
            "Every route service failed. " + failures.map(\.message).joined(separator: " ")
        }
    }
}
