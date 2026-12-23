import Foundation

/// Routes from Apple Maps.
///
/// `AppleMaps()` asks MapKit on the device and needs no credentials. The other initializers use the Apple Maps
/// Server API, which trades a Maps auth token for an access token and reuses it until a minute before it expires.
/// Apple's travel times always include traffic, and it has no motorcycle routes.
public struct AppleMaps: RouteService {
    public let name = "apple"

    private let backend: Backend

    #if canImport(MapKit)
    /// Asks MapKit on the device, which needs no credentials and answers in the device's language.
    public init() {
        backend = .mapKit
    }
    #endif

    /// Uses a Maps auth token made in the Apple Developer portal or by your server.
    public init(token: String, session: URLSession = .shared) {
        self.init(source: .fixed(token), client: SessionClient(session: session))
    }

    /// Signs Maps auth tokens with a Maps ID private key, the text of its .p8 file.
    ///
    /// Anyone who has the key can spend your quota, so apps you ship should get tokens from your server instead.
    public init(teamID: String, keyID: String, privateKey: String, session: URLSession = .shared) {
        let signer = MapsTokenSigner(teamID: teamID, keyID: keyID, privateKey: privateKey)
        self.init(source: .signed(signer), client: SessionClient(session: session))
    }

    /// Asks `tokenProvider` for a Maps auth token each time the access token has to be renewed.
    public init(session: URLSession = .shared, tokenProvider: @escaping @Sendable () async throws -> String) {
        self.init(source: .provider(tokenProvider), client: SessionClient(session: session))
    }

    init(source: AccessTokens.Source, client: any HTTPClient, now: @escaping @Sendable () -> Date = Date.init) {
        let tokens = AccessTokens(source: source, client: client, now: now)
        backend = .server(AppleMapsServer(tokens: tokens, client: client, now: now))
    }

    public func routes(for request: RouteRequest) async throws -> [Route] {
        switch backend {
        #if canImport(MapKit)
        case .mapKit:
            return try await MapKitDirections.routes(for: request)
        #endif
        case .server(let server):
            return try await server.routes(for: request)
        }
    }

    private enum Backend: Sendable {
        #if canImport(MapKit)
        case mapKit
        #endif
        case server(AppleMapsServer)
    }
}

private struct AppleMapsServer: Sendable {
    static let tokenURL = URL(string: "https://maps-api.apple.com/v1/token")!
    private static let directionsURL = "https://maps-api.apple.com/v1/directions"

    let tokens: AccessTokens
    let client: any HTTPClient
    let now: @Sendable () -> Date

    func routes(for request: RouteRequest) async throws -> [Route] {
        let url = try directionsURL(for: request)
        var token = try await tokens.token()
        var response = try await get(url, token: token)
        if response.status == 401 {
            token = try await tokens.token(rejected: token)
            response = try await get(url, token: token)
        }
        guard response.isSuccess else { throw Self.failure(response) }
        return try Self.parseRoutes(response.body)
    }

    static func failure(_ response: HTTPResponse, exchangingToken: Bool = false) -> RouteError {
        let body = try? JSONDecoder().decode(ErrorBody.self, from: response.body)
        let message = body?.error?.message ?? body?.message ?? String(response.text.prefix(300))
        switch response.status {
        case 401, 403:
            return .badCredentials(exchangingToken ? "Apple didn't accept the Maps token (\(message))." : message)
        case 429:
            return .quotaExceeded(message)
        default:
            return .requestFailed(status: response.status, message: message)
        }
    }

    private func directionsURL(for request: RouteRequest) throws -> URL {
        let options = request.options
        let transportType = switch options.mode {
        case .driving: "Automobile"
        case .walking: "Walking"
        case .cycling: "Cycling"
        case .motorcycle: throw RouteError.unsupportedMode(options.mode)
        }
        var query: [(name: String, value: String)] = [
            ("origin", Format.coordinate(request.origin)),
            ("destination", Format.coordinate(request.destination)),
            ("transportType", transportType),
            ("requestsAlternateRoutes", "true"),
        ]
        if options.avoid.contains(.tolls) {
            query.append(("avoid", "Tolls"))
        }
        if let departure = options.departure, departure > now() {
            query.append(("departureDate", Format.timestamp(departure)))
        }
        if let language = options.language, !language.isEmpty {
            query.append(("lang", language))
        }
        return URL(string: "\(Self.directionsURL)?\(Query.encode(query))")!
    }

    private func get(_ url: URL, token: String) async throws -> HTTPResponse {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await client.send(request)
    }

    private static func parseRoutes(_ data: Data) throws -> [Route] {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw RouteError.invalidResponse("Apple's answer isn't the expected JSON.")
        }
        let steps = response.steps ?? []
        let paths = (response.stepPaths ?? []).map { $0.compactMap(\.coordinate) }
        return (response.routes ?? []).map { route in
            var coordinates: [Coordinate] = []
            var routeSteps: [RouteStep] = []
            for step in (route.stepIndexes ?? []).compactMap({ steps[safe: $0] }) {
                let points = step.stepPathIndex.flatMap { paths[safe: $0] } ?? []
                for point in points where point != coordinates.last {
                    coordinates.append(point)
                }
                let instruction = step.instructions ?? ""
                let distance = step.distanceMeters ?? 0
                if !instruction.isEmpty || distance > 0 {
                    routeSteps.append(RouteStep(instruction: instruction, distanceMeters: distance, durationSeconds: step.durationSeconds, coordinates: points))
                }
            }
            return Route(
                distanceMeters: route.distanceMeters ?? 0,
                durationSeconds: route.durationSeconds ?? 0,
                coordinates: coordinates,
                name: route.name.flatMap { $0.isEmpty ? nil : $0 },
                hasTolls: route.hasTolls,
                steps: routeSteps
            )
        }
    }

    private struct Response: Decodable {
        let routes: [ResponseRoute]?
        let steps: [Step]?
        let stepPaths: [[Location]]?
    }

    private struct ResponseRoute: Decodable {
        let name: String?
        let distanceMeters: Int?
        let durationSeconds: Int?
        let hasTolls: Bool?
        let stepIndexes: [Int]?
    }

    private struct Step: Decodable {
        let stepPathIndex: Int?
        let distanceMeters: Int?
        let durationSeconds: Int?
        let instructions: String?
    }

    private struct Location: Decodable {
        let latitude: Double?
        let longitude: Double?

        var coordinate: Coordinate? {
            guard let latitude, let longitude else { return nil }
            return Coordinate(latitude: latitude, longitude: longitude)
        }
    }

    private struct ErrorBody: Decodable {
        struct Content: Decodable {
            let message: String?
        }

        let error: Content?
        let message: String?
    }
}

actor AccessTokens {
    enum Source: Sendable {
        case fixed(String)
        case provider(@Sendable () async throws -> String)
        case signed(MapsTokenSigner)
    }

    private static let renewalMargin: TimeInterval = 60
    private static let defaultLifetime: TimeInterval = 1800

    private let source: Source
    private let client: any HTTPClient
    private let now: @Sendable () -> Date
    private var current: AccessToken?
    private var renewal: Task<AccessToken, Error>?

    init(source: Source, client: any HTTPClient, now: @escaping @Sendable () -> Date) {
        self.source = source
        self.client = client
        self.now = now
    }

    func token(rejected: String? = nil) async throws -> String {
        if let current, current.value != rejected, current.expires.timeIntervalSince(now()) > Self.renewalMargin {
            return current.value
        }
        if let renewal {
            return try await renewal.value.value
        }
        let task = Task { try await exchange() }
        renewal = task
        defer { renewal = nil }
        let fresh = try await task.value
        current = fresh
        return fresh.value
    }

    private func exchange() async throws -> AccessToken {
        let mapsToken: String
        switch source {
        case .fixed(let token):
            mapsToken = token
        case .provider(let provider):
            mapsToken = try await provider()
        case .signed(let signer):
            mapsToken = try signer.token(at: now())
        }
        var request = URLRequest(url: AppleMapsServer.tokenURL)
        request.setValue("Bearer \(mapsToken)", forHTTPHeaderField: "Authorization")
        let response = try await client.send(request)
        guard response.isSuccess else { throw AppleMapsServer.failure(response, exchangingToken: true) }
        guard let body = try? JSONDecoder().decode(TokenResponse.self, from: response.body), !body.accessToken.isEmpty else {
            throw RouteError.invalidResponse("Apple's token answer has no access token.")
        }
        let lifetime = body.expiresInSeconds.map(TimeInterval.init) ?? Self.defaultLifetime
        return AccessToken(value: body.accessToken, expires: now().addingTimeInterval(lifetime))
    }

    private struct AccessToken: Sendable {
        let value: String
        let expires: Date
    }

    private struct TokenResponse: Decodable {
        let accessToken: String
        let expiresInSeconds: Int?
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
