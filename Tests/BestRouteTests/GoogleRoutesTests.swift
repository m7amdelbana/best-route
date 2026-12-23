import XCTest
@testable import BestRoute

final class GoogleRoutesTests: XCTestCase {
    let origin = Coordinate(latitude: 30.0444, longitude: 31.2357)
    let destination = Coordinate(latitude: 29.9792, longitude: 31.1342)
    let clock = TestClock()
    let path = "/directions/v2:computeRoutes"

    func google(_ client: StubClient, bundle: String? = "com.example.app") -> GoogleRoutes {
        let clock = clock
        return GoogleRoutes(apiKey: "test-key", bundleIdentifier: bundle, client: client, now: { clock.now })
    }

    func answering() throws -> StubClient {
        StubClient([path: [try Fixtures.response("google/routes.json")]])
    }

    func testSendsTheKeyFieldMaskAndOptions() async throws {
        let client = try answering()
        let options = RouteOptions(avoid: [.tolls, .ferries], departure: clock.now.addingTimeInterval(3600), language: "ar")
        _ = try await google(client).routes(for: RouteRequest(origin: origin, destination: destination, options: options))

        let request = try XCTUnwrap(client.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://routes.googleapis.com/directions/v2:computeRoutes")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Goog-Api-Key"), "test-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier"), "com.example.app")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "X-Goog-FieldMask"),
            "routes.distanceMeters,routes.duration,routes.staticDuration,routes.polyline.encodedPolyline,routes.description,routes.warnings,routes.legs.steps.distanceMeters,routes.legs.steps.staticDuration,routes.legs.steps.polyline.encodedPolyline,routes.legs.steps.navigationInstruction.instructions"
        )

        let body = try jsonBody(request)
        XCTAssertEqual(Set(body.keys), ["origin", "destination", "travelMode", "routingPreference", "computeAlternativeRoutes", "polylineQuality", "departureTime", "languageCode", "routeModifiers"])
        let latLng = ((body["origin"] as? [String: Any])?["location"] as? [String: Any])?["latLng"] as? [String: Double]
        XCTAssertEqual(latLng, ["latitude": 30.0444, "longitude": 31.2357])
        XCTAssertEqual(body["travelMode"] as? String, "DRIVE")
        XCTAssertEqual(body["routingPreference"] as? String, "TRAFFIC_AWARE")
        XCTAssertEqual(body["computeAlternativeRoutes"] as? Bool, true)
        XCTAssertEqual(body["polylineQuality"] as? String, "HIGH_QUALITY")
        XCTAssertEqual(body["departureTime"] as? String, "2027-01-15T09:00:00Z")
        XCTAssertEqual(body["languageCode"] as? String, "ar")
        XCTAssertEqual(body["routeModifiers"] as? [String: Bool], ["avoidTolls": true, "avoidFerries": true])
    }

    func testWalkingSendsNoTrafficOrRoadOptions() async throws {
        let client = try answering()
        let options = RouteOptions(mode: .walking, avoid: [.tolls, .highways], departure: clock.now.addingTimeInterval(3600))
        _ = try await google(client).routes(for: RouteRequest(origin: origin, destination: destination, options: options))

        let body = try jsonBody(try XCTUnwrap(client.requests.first))
        XCTAssertEqual(body["travelMode"] as? String, "WALK")
        XCTAssertNil(body["routingPreference"])
        XCTAssertNil(body["routeModifiers"])
        XCTAssertNil(body["departureTime"])
    }

    func testTravelModesTrafficAndDepartureTimes() async throws {
        let client = try answering()
        let google = google(client, bundle: nil)
        for options in [
            RouteOptions(mode: .cycling),
            RouteOptions(mode: .motorcycle, avoid: [.highways]),
            RouteOptions(departure: clock.now.addingTimeInterval(600), trafficAware: false),
            RouteOptions(departure: clock.now.addingTimeInterval(-600)),
        ] {
            _ = try await google.routes(for: RouteRequest(origin: origin, destination: destination, options: options))
        }

        let requests = client.requests
        let bodies = try requests.map(jsonBody)
        XCTAssertNil(requests[0].value(forHTTPHeaderField: "X-Ios-Bundle-Identifier"))
        XCTAssertEqual(bodies[0]["travelMode"] as? String, "BICYCLE")
        XCTAssertEqual(bodies[1]["travelMode"] as? String, "TWO_WHEELER")
        XCTAssertEqual(bodies[1]["routingPreference"] as? String, "TRAFFIC_AWARE")
        XCTAssertEqual(bodies[1]["routeModifiers"] as? [String: Bool], ["avoidHighways": true])
        XCTAssertNil(bodies[2]["routingPreference"])
        XCTAssertNil(bodies[2]["departureTime"])
        XCTAssertEqual(bodies[3]["routingPreference"] as? String, "TRAFFIC_AWARE")
        XCTAssertNil(bodies[3]["departureTime"])
    }

    func testReadsRoutesAndSteps() async throws {
        let routes = try await google(try answering()).routes(for: RouteRequest(origin: origin, destination: destination))
        XCTAssertEqual(routes.count, 2)

        let first = routes[0]
        XCTAssertEqual(first.distanceMeters, 10000)
        XCTAssertEqual(first.durationSeconds, 1300)
        XCTAssertEqual(first.typicalDurationSeconds, 1100)
        XCTAssertEqual(first.name, "Main Street")
        XCTAssertEqual(first.coordinates, try Fixtures.path("P"))
        XCTAssertNil(first.hasTolls)
        XCTAssertEqual(first.warnings, [])
        XCTAssertEqual(first.steps.map(\.instruction), ["Head east on Main Street", "Continue onto Ring Road"])
        XCTAssertEqual(first.steps.map(\.distanceMeters), [2000, 8000])
        XCTAssertEqual(first.steps.map(\.durationSeconds), [220, 880])
        XCTAssertEqual(first.steps.first?.coordinates.count, 5)

        let second = routes[1]
        XCTAssertEqual(second.durationSeconds, 1251)
        XCTAssertEqual(second.typicalDurationSeconds, 1190)
        XCTAssertEqual(second.warnings, ["This route has restricted usage or private roads."])
        XCTAssertEqual(second.steps.map(\.instruction), ["Turn left onto North Road"])
    }

    func testAnEmptyAnswerMeansNoRoute() async throws {
        let client = StubClient([path: [try Fixtures.response("google/empty.json")]])
        let routes = try await google(client).routes(for: RouteRequest(origin: origin, destination: destination))
        XCTAssertEqual(routes, [])
    }

    func testErrors() async throws {
        let cases: [(HTTPResponse, RouteError)] = [
            (try Fixtures.response("google/error-api-key.json", status: 400), .badCredentials("API key not valid. Please pass a valid API key.")),
            (HTTPResponse(status: 403, body: Data(#"{"error":{"code":403,"message":"Permission denied on the service.","status":"PERMISSION_DENIED"}}"#.utf8)), .badCredentials("Permission denied on the service.")),
            (try Fixtures.response("google/error-quota.json", status: 429), .quotaExceeded("Quota exceeded for quota metric 'Compute Routes requests' and limit 'Compute Routes requests per minute'.")),
            (HTTPResponse(status: 400, body: Data(#"{"error":{"code":400,"message":"Origin and destination must be different.","status":"INVALID_ARGUMENT"}}"#.utf8)), .requestFailed(status: 400, message: "Origin and destination must be different.")),
            (HTTPResponse(status: 502, body: Data("Bad Gateway".utf8)), .requestFailed(status: 502, message: "Bad Gateway")),
            (HTTPResponse(status: 200, body: Data("<html>".utf8)), .invalidResponse("Google's answer isn't the expected JSON.")),
        ]
        for (response, expected) in cases {
            let client = StubClient([path: [response]])
            await assertThrows(expected) {
                try await self.google(client).routes(for: RouteRequest(origin: self.origin, destination: self.destination))
            }
        }
    }
}
