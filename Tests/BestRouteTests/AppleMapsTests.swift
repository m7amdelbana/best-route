import CryptoKit
import XCTest
@testable import BestRoute

final class AppleMapsTests: XCTestCase {
    let origin = Coordinate(latitude: 30.0444, longitude: 31.2357)
    let destination = Coordinate(latitude: 29.9792, longitude: 31.1342)
    let clock = TestClock()
    let tokenPath = "/v1/token"
    let directionsPath = "/v1/directions"

    func apple(_ client: StubClient, source: AccessTokens.Source = .fixed("maps-token")) -> AppleMaps {
        let clock = clock
        return AppleMaps(source: source, client: client, now: { clock.now })
    }

    func answering(directions: [HTTPResponse]? = nil) throws -> StubClient {
        StubClient([
            tokenPath: [try Fixtures.response("apple/token.json")],
            directionsPath: try directions ?? [Fixtures.response("apple/directions.json")],
        ])
    }

    func testTradesTheTokenAndAsksForDirections() async throws {
        let client = try answering()
        let options = RouteOptions(avoid: [.tolls, .highways], departure: clock.now.addingTimeInterval(3600), language: "en-US")
        _ = try await apple(client).routes(for: RouteRequest(origin: origin, destination: destination, options: options))

        let tokenRequest = try XCTUnwrap(client.requests(to: tokenPath).first)
        XCTAssertEqual(tokenRequest.url?.absoluteString, "https://maps-api.apple.com/v1/token")
        XCTAssertEqual(tokenRequest.value(forHTTPHeaderField: "Authorization"), "Bearer maps-token")

        let directionsRequest = try XCTUnwrap(client.requests(to: directionsPath).first)
        XCTAssertEqual(directionsRequest.value(forHTTPHeaderField: "Authorization"), "Bearer access-token-1")
        XCTAssertEqual(
            directionsRequest.url?.absoluteString,
            "https://maps-api.apple.com/v1/directions?origin=30.044400,31.235700&destination=29.979200,31.134200&transportType=Automobile&requestsAlternateRoutes=true&avoid=Tolls&departureDate=2027-01-15T09:00:00Z&lang=en-US"
        )
    }

    func testTravelModes() async throws {
        let client = try answering()
        let maps = apple(client)
        _ = try await maps.routes(for: RouteRequest(origin: origin, destination: destination, options: RouteOptions(mode: .walking)))
        _ = try await maps.routes(for: RouteRequest(origin: origin, destination: destination, options: RouteOptions(mode: .cycling, departure: clock.now.addingTimeInterval(-60))))

        let urls = client.requests(to: directionsPath).compactMap { $0.url?.absoluteString }
        XCTAssertEqual(urls.count, 2)
        XCTAssertTrue(urls[0].hasSuffix("&transportType=Walking&requestsAlternateRoutes=true"), urls[0])
        XCTAssertTrue(urls[1].hasSuffix("&transportType=Cycling&requestsAlternateRoutes=true"), urls[1])
        await assertThrows(.unsupportedMode(.motorcycle)) {
            try await maps.routes(for: RouteRequest(origin: self.origin, destination: self.destination, options: RouteOptions(mode: .motorcycle)))
        }
        XCTAssertEqual(client.requests.count, 3)
    }

    func testReadsRoutesAndJoinsTheirStepPaths() async throws {
        let routes = try await apple(try answering()).routes(for: RouteRequest(origin: origin, destination: destination))
        XCTAssertEqual(routes.count, 2)

        let first = routes[0]
        XCTAssertEqual(first.name, "Main Street")
        XCTAssertEqual(first.distanceMeters, 10050)
        XCTAssertEqual(first.durationSeconds, 1180)
        XCTAssertEqual(first.hasTolls, false)
        XCTAssertEqual(first.coordinates.count, 41)
        XCTAssertEqual(Set(first.coordinates).count, 41)
        XCTAssertEqual(first.steps.map(\.instruction), ["Head east on Main Street", "The destination is on your right"])
        XCTAssertEqual(first.steps.map(\.durationSeconds), [350, 830])
        XCTAssertEqual(first.steps.map(\.coordinates.count), [13, 29])
        for (point, expected) in zip(first.coordinates, try Fixtures.path("P2")) {
            XCTAssertEqual(point.latitude, expected.latitude, accuracy: 0.00001)
            XCTAssertEqual(point.longitude, expected.longitude, accuracy: 0.00001)
        }

        let second = routes[1]
        XCTAssertNil(second.hasTolls)
        XCTAssertEqual(second.coordinates.count, 25)
        XCTAssertEqual(second.steps.count, 2)
    }

    func testReusesTheAccessTokenUntilAMinuteBeforeItExpires() async throws {
        let client = try answering()
        let maps = apple(client)
        let request = RouteRequest(origin: origin, destination: destination)

        _ = try await maps.routes(for: request)
        clock.advance(by: 1730)
        _ = try await maps.routes(for: request)
        XCTAssertEqual(client.requests(to: tokenPath).count, 1)

        clock.advance(by: 20)
        _ = try await maps.routes(for: request)
        XCTAssertEqual(client.requests(to: tokenPath).count, 2)
    }

    func testConcurrentSearchesShareOneTokenTrade() async throws {
        let client = try answering()
        let maps = apple(client)
        let request = RouteRequest(origin: origin, destination: destination)

        try await withThrowingTaskGroup(of: [Route].self) { group in
            for _ in 0..<4 {
                group.addTask { try await maps.routes(for: request) }
            }
            for try await routes in group {
                XCTAssertEqual(routes.count, 2)
            }
        }

        XCTAssertEqual(client.requests(to: tokenPath).count, 1)
        XCTAssertEqual(client.requests(to: directionsPath).count, 4)
    }

    func testRenewsTheAccessTokenOnceWhenDirectionsAnswer401() async throws {
        let client = try answering(directions: [Fixtures.response("apple/error-401.json", status: 401), Fixtures.response("apple/directions.json")])
        let routes = try await apple(client).routes(for: RouteRequest(origin: origin, destination: destination))
        XCTAssertEqual(routes.count, 2)
        XCTAssertEqual(client.requests(to: tokenPath).count, 2)
        XCTAssertEqual(client.requests(to: directionsPath).count, 2)
    }

    func testErrors() async throws {
        let request = RouteRequest(origin: origin, destination: destination)
        let cases: [(StubClient, RouteError)] = [
            (StubClient([tokenPath: [try Fixtures.response("apple/error-401.json", status: 401)]]), .badCredentials("Apple didn't accept the Maps token (Not Authorized).")),
            (try answering(directions: [Fixtures.response("apple/error-401.json", status: 401)]), .badCredentials("Not Authorized")),
            (try answering(directions: [HTTPResponse(status: 429, body: Data(#"{"error":{"message":"Too Many Requests","details":[]}}"#.utf8))]), .quotaExceeded("Too Many Requests")),
            (try answering(directions: [HTTPResponse(status: 500, body: Data("oops".utf8))]), .requestFailed(status: 500, message: "oops")),
            (try answering(directions: [HTTPResponse(status: 200, body: Data("<html>".utf8))]), .invalidResponse("Apple's answer isn't the expected JSON.")),
            (StubClient([tokenPath: [HTTPResponse(status: 200, body: Data("{}".utf8))]]), .invalidResponse("Apple's token answer has no access token.")),
        ]
        for (client, expected) in cases {
            await assertThrows(expected) {
                try await self.apple(client).routes(for: request)
            }
        }
    }

    func testAsksTheTokenProviderForMapsTokens() async throws {
        let client = try answering()
        _ = try await apple(client, source: .provider { "from-my-server" }).routes(for: RouteRequest(origin: origin, destination: destination))
        let tokenRequest = try XCTUnwrap(client.requests(to: tokenPath).first)
        XCTAssertEqual(tokenRequest.value(forHTTPHeaderField: "Authorization"), "Bearer from-my-server")
    }

    func testSignsMapsTokensApplesServerAccepts() throws {
        let key = P256.Signing.PrivateKey()
        let token = try MapsTokenSigner(teamID: "TEAM123456", keyID: "KEY1234567", privateKey: key.pemRepresentation).token(at: clock.now)
        let parts = token.split(separator: ".").map(String.init)
        XCTAssertEqual(parts.count, 3)

        let header = try decodeSegment(parts[0])
        XCTAssertEqual(header["alg"] as? String, "ES256")
        XCTAssertEqual(header["kid"] as? String, "KEY1234567")
        XCTAssertEqual(header["typ"] as? String, "JWT")

        let claims = try decodeSegment(parts[1])
        XCTAssertEqual(claims["iss"] as? String, "TEAM123456")
        XCTAssertEqual(claims["iat"] as? Int, 1_800_000_000)
        XCTAssertEqual(claims["exp"] as? Int, 1_800_000_600)
        XCTAssertEqual(claims["scope"] as? String, "server_api")

        XCTAssertEqual(try segmentData(parts[2]).count, 64)
        XCTAssertTrue(try verifies(token, with: key))
    }

    func testAcceptsKeysPastedBareOnOneLineOrWithEscapedNewlines() throws {
        let key = P256.Signing.PrivateKey()
        let bare = key.derRepresentation.base64EncodedString()
        let oneLine = key.pemRepresentation.replacingOccurrences(of: "\n", with: "")
        let escaped = key.pemRepresentation.replacingOccurrences(of: "\n", with: "\\n")
        for pasted in [bare, oneLine, escaped] {
            let token = try MapsTokenSigner(teamID: "T", keyID: "K", privateKey: pasted).token(at: clock.now)
            XCTAssertTrue(try verifies(token, with: key))
        }
    }

    func testRefusesABadPrivateKeyBeforeCallingApple() async throws {
        XCTAssertThrowsError(try MapsTokenSigner(teamID: "T", keyID: "K", privateKey: "not a key").token(at: clock.now)) { error in
            XCTAssertEqual(error as? RouteError, .badCredentials("The private key isn't a valid .p8 key."))
        }
        let client = try answering()
        await assertThrows(.badCredentials("The private key isn't a valid .p8 key.")) {
            try await self.apple(client, source: .signed(MapsTokenSigner(teamID: "T", keyID: "K", privateKey: "not a key")))
                .routes(for: RouteRequest(origin: self.origin, destination: self.destination))
        }
        XCTAssertEqual(client.requests.count, 0)
    }

    private func verifies(_ token: String, with key: P256.Signing.PrivateKey) throws -> Bool {
        let parts = token.split(separator: ".").map(String.init)
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: try segmentData(parts[2]))
        return key.publicKey.isValidSignature(signature, for: Data("\(parts[0]).\(parts[1])".utf8))
    }

    private func segmentData(_ segment: String) throws -> Data {
        var text = segment.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        return try XCTUnwrap(Data(base64Encoded: text))
    }

    private func decodeSegment(_ segment: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: segmentData(segment)) as? [String: Any])
    }
}
