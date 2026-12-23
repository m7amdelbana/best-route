#if canImport(MapKit)
import Foundation
import MapKit

enum MapKitDirections {
    static func routes(for request: RouteRequest) async throws -> [Route] {
        let directions = MKDirections(request: try directionsRequest(for: request))
        nonisolated(unsafe) let running = directions
        let response: MKDirections.Response
        do {
            response = try await withTaskCancellationHandler {
                try await directions.calculate()
            } onCancel: {
                running.cancel()
            }
        } catch {
            try Task.checkCancellation()
            switch (error as? MKError)?.code {
            case .directionsNotFound?:
                return []
            case .loadingThrottled?:
                throw RouteError.quotaExceeded(error.localizedDescription)
            case .some:
                throw RouteError.requestFailed(status: 0, message: error.localizedDescription)
            case nil:
                throw RouteError.network(error.localizedDescription)
            }
        }
        return response.routes.map(route)
    }

    private static func directionsRequest(for request: RouteRequest) throws -> MKDirections.Request {
        let options = request.options
        let directionsRequest = MKDirections.Request()
        directionsRequest.source = mapItem(request.origin)
        directionsRequest.destination = mapItem(request.destination)
        directionsRequest.transportType = switch options.mode {
        case .driving: .automobile
        case .walking: .walking
        #if compiler(>=6.2)
        case .cycling: .cycling
        case .motorcycle: throw RouteError.unsupportedMode(options.mode)
        #else
        case .cycling, .motorcycle: throw RouteError.unsupportedMode(options.mode)
        #endif
        }
        directionsRequest.requestsAlternateRoutes = true
        if let departure = options.departure, departure > Date() {
            directionsRequest.departureDate = departure
        }
        if #available(iOS 16, macOS 13, tvOS 16, watchOS 9, visionOS 1, *) {
            if options.avoid.contains(.tolls) { directionsRequest.tollPreference = .avoid }
            if options.avoid.contains(.highways) { directionsRequest.highwayPreference = .avoid }
        }
        return directionsRequest
    }

    private static func mapItem(_ coordinate: Coordinate) -> MKMapItem {
        #if compiler(>=6.2)
        if #available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *) {
            return MKMapItem(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude), address: nil)
        }
        #endif
        return MKMapItem(placemark: MKPlacemark(coordinate: coordinate.locationCoordinate))
    }

    private static func route(_ route: MKRoute) -> Route {
        var hasTolls: Bool?
        var hasHighways: Bool?
        if #available(iOS 16, macOS 13, tvOS 16, watchOS 9, visionOS 1, *) {
            hasTolls = route.hasTolls
            hasHighways = route.hasHighways
        }
        return Route(
            distanceMeters: whole(route.distance),
            durationSeconds: whole(route.expectedTravelTime),
            coordinates: coordinates(of: route.polyline),
            name: route.name.isEmpty ? nil : route.name,
            hasTolls: hasTolls,
            hasHighways: hasHighways,
            steps: route.steps.compactMap(routeStep),
            warnings: route.advisoryNotices
        )
    }

    private static func routeStep(_ step: MKRoute.Step) -> RouteStep? {
        let distance = whole(step.distance)
        guard !step.instructions.isEmpty || distance > 0 else { return nil }
        return RouteStep(instruction: step.instructions, distanceMeters: distance, coordinates: coordinates(of: step.polyline))
    }

    private static func coordinates(of polyline: MKPolyline) -> [Coordinate] {
        var points = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: polyline.pointCount)
        polyline.getCoordinates(&points, range: NSRange(location: 0, length: polyline.pointCount))
        return points.map(Coordinate.init)
    }

    private static func whole(_ value: Double) -> Int {
        Int(exactly: value.rounded()) ?? 0
    }
}
#endif
