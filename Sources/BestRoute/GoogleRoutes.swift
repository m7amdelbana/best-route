import Foundation

/// Routes from the Google Routes API.
///
/// Enable the Routes API in the key's Google Cloud project. When the key only accepts iOS apps, Google checks the
/// bundle identifier sent with each request, which is the app's own unless you pass another.
public struct GoogleRoutes: RouteService {
    public let name = "google"

    private let apiKey: String
    private let bundleIdentifier: String?
    private let client: any HTTPClient
    private let now: @Sendable () -> Date

    public init(apiKey: String, bundleIdentifier: String? = Bundle.main.bundleIdentifier, session: URLSession = .shared) {
        self.init(apiKey: apiKey, bundleIdentifier: bundleIdentifier, client: SessionClient(session: session))
    }

    init(apiKey: String, bundleIdentifier: String?, client: any HTTPClient, now: @escaping @Sendable () -> Date = Date.init) {
        self.apiKey = apiKey
        self.bundleIdentifier = bundleIdentifier
        self.client = client
        self.now = now
    }

    public func routes(for request: RouteRequest) async throws -> [Route] {
        var urlRequest = URLRequest(url: Self.endpoint)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue(apiKey, forHTTPHeaderField: "X-Goog-Api-Key")
        urlRequest.setValue(Self.fieldMask, forHTTPHeaderField: "X-Goog-FieldMask")
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            urlRequest.setValue(bundleIdentifier, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        urlRequest.httpBody = try encoder.encode(RequestBody(request, now: now()))

        let response = try await client.send(urlRequest)
        guard response.isSuccess else { throw Self.failure(response) }
        return try Self.parseRoutes(response.body)
    }
}

private extension GoogleRoutes {
    static let endpoint = URL(string: "https://routes.googleapis.com/directions/v2:computeRoutes")!

    static let fieldMask = [
        "routes.distanceMeters",
        "routes.duration",
        "routes.staticDuration",
        "routes.polyline.encodedPolyline",
        "routes.description",
        "routes.warnings",
        "routes.legs.steps.distanceMeters",
        "routes.legs.steps.staticDuration",
        "routes.legs.steps.polyline.encodedPolyline",
        "routes.legs.steps.navigationInstruction.instructions",
    ].joined(separator: ",")

    struct RequestBody: Encodable {
        let origin: Waypoint
        let destination: Waypoint
        let travelMode: String
        let computeAlternativeRoutes = true
        let polylineQuality = "HIGH_QUALITY"
        let routingPreference: String?
        let departureTime: String?
        let routeModifiers: RouteModifiers?
        let languageCode: String?

        init(_ request: RouteRequest, now: Date) {
            let options = request.options
            let onRoads = options.mode == .driving || options.mode == .motorcycle
            let trafficAware = onRoads && options.trafficAware
            origin = Waypoint(request.origin)
            destination = Waypoint(request.destination)
            travelMode = switch options.mode {
            case .driving: "DRIVE"
            case .walking: "WALK"
            case .cycling: "BICYCLE"
            case .motorcycle: "TWO_WHEELER"
            }
            routingPreference = trafficAware ? "TRAFFIC_AWARE" : nil
            if trafficAware, let departure = options.departure, departure > now {
                departureTime = Format.timestamp(departure)
            } else {
                departureTime = nil
            }
            routeModifiers = onRoads ? RouteModifiers(options.avoid) : nil
            languageCode = options.language.flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    struct Waypoint: Encodable {
        struct Location: Encodable {
            let latLng: LatLng
        }

        struct LatLng: Encodable {
            let latitude: Double
            let longitude: Double
        }

        let location: Location

        init(_ coordinate: Coordinate) {
            location = Location(latLng: LatLng(latitude: coordinate.latitude, longitude: coordinate.longitude))
        }
    }

    struct RouteModifiers: Encodable {
        let avoidTolls: Bool?
        let avoidHighways: Bool?
        let avoidFerries: Bool?

        init?(_ avoid: Set<Avoid>) {
            guard !avoid.isEmpty else { return nil }
            avoidTolls = avoid.contains(.tolls) ? true : nil
            avoidHighways = avoid.contains(.highways) ? true : nil
            avoidFerries = avoid.contains(.ferries) ? true : nil
        }
    }

    struct Response: Decodable {
        let routes: [ResponseRoute]?
    }

    struct ResponseRoute: Decodable {
        let distanceMeters: Int?
        let duration: String?
        let staticDuration: String?
        let polyline: EncodedPolyline?
        let description: String?
        let warnings: [String]?
        let legs: [Leg]?
    }

    struct EncodedPolyline: Decodable {
        let encodedPolyline: String?

        var coordinates: [Coordinate] {
            Polyline.decode(encodedPolyline ?? "")
        }
    }

    struct Leg: Decodable {
        let steps: [Step]?
    }

    struct Step: Decodable {
        struct Instruction: Decodable {
            let instructions: String?
        }

        let distanceMeters: Int?
        let staticDuration: String?
        let polyline: EncodedPolyline?
        let navigationInstruction: Instruction?
    }

    struct ErrorBody: Decodable {
        struct Content: Decodable {
            let message: String?
            let status: String?
            let details: [Detail]?
        }

        struct Detail: Decodable {
            let reason: String?
        }

        let error: Content?
    }

    static func parseRoutes(_ data: Data) throws -> [Route] {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw RouteError.invalidResponse("Google's answer isn't the expected JSON.")
        }
        return (response.routes ?? []).map { route in
            Route(
                distanceMeters: route.distanceMeters ?? 0,
                durationSeconds: seconds(route.duration) ?? seconds(route.staticDuration) ?? 0,
                coordinates: route.polyline?.coordinates ?? [],
                name: route.description.flatMap { $0.isEmpty ? nil : $0 },
                typicalDurationSeconds: seconds(route.staticDuration),
                steps: (route.legs ?? []).flatMap { $0.steps ?? [] }.compactMap(routeStep),
                warnings: route.warnings ?? []
            )
        }
    }

    static func routeStep(_ step: Step) -> RouteStep? {
        let instruction = step.navigationInstruction?.instructions ?? ""
        let distance = step.distanceMeters ?? 0
        guard !instruction.isEmpty || distance > 0 else { return nil }
        return RouteStep(
            instruction: instruction,
            distanceMeters: distance,
            durationSeconds: seconds(step.staticDuration),
            coordinates: step.polyline?.coordinates ?? []
        )
    }

    static func seconds(_ duration: String?) -> Int? {
        guard let duration, duration.hasSuffix("s"), let value = Double(duration.dropLast()) else { return nil }
        return Int(exactly: value.rounded())
    }

    static func failure(_ response: HTTPResponse) -> RouteError {
        let error = (try? JSONDecoder().decode(ErrorBody.self, from: response.body))?.error
        let message = error?.message ?? String(response.text.prefix(300))
        let status = error?.status
        let reasons = error?.details?.compactMap(\.reason) ?? []
        if response.status == 401 || response.status == 403 || status == "PERMISSION_DENIED" || status == "UNAUTHENTICATED"
            || reasons.contains(where: { $0.hasPrefix("API_KEY_") }) {
            return .badCredentials(message)
        }
        if response.status == 429 || status == "RESOURCE_EXHAUSTED" {
            return .quotaExceeded(message)
        }
        return .requestFailed(status: response.status, message: message)
    }
}
