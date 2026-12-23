import Foundation
import XCTest
@testable import BestRoute

final class LiveTests: XCTestCase {
    let origin = Coordinate(latitude: 30.0444, longitude: 31.2357)
    let destination = Coordinate(latitude: 29.9792, longitude: 31.1342)
    let environment = ProcessInfo.processInfo.environment

    override func setUpWithError() throws {
        try XCTSkipUnless(environment["BESTROUTE_LIVE"] == "1", "Set BESTROUTE_LIVE=1 to call the real services.")
    }

    #if canImport(MapKit)
    func testMapKit() async throws {
        let result = try await RouteFinder(AppleMaps()).routes(from: origin, to: destination)
        report(result)
        let best = try XCTUnwrap(result.best)
        XCTAssertGreaterThan(best.distanceMeters, 5000)
        XCTAssertGreaterThan(best.durationSeconds, 300)
        XCTAssertGreaterThan(best.coordinates.count, 10)
        XCTAssertFalse(best.steps.isEmpty)
    }

    func testCancellingAMapKitSearchEndsIt() async throws {
        let ended = expectation(description: "The search ended")
        let search = Task { [origin, destination] in
            defer { ended.fulfill() }
            return try await RouteFinder(AppleMaps()).routes(from: origin, to: destination)
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        search.cancel()
        await fulfillment(of: [ended], timeout: 5)
        switch await search.result {
        case .success(let result):
            print("live: MapKit answered before the cancel landed with \(result.routes.count) routes")
        case .failure(let error):
            XCTAssertTrue(error is CancellationError, "Unexpected \(error)")
        }
    }
    #endif

    func testGoogle() async throws {
        guard let key = environment["GOOGLE_MAPS_API_KEY"] else {
            throw XCTSkip("Set GOOGLE_MAPS_API_KEY, and GOOGLE_BUNDLE_ID for keys limited to iOS apps, to check Google.")
        }
        let result = try await RouteFinder(GoogleRoutes(apiKey: key, bundleIdentifier: environment["GOOGLE_BUNDLE_ID"])).routes(from: origin, to: destination)
        report(result)
        XCTAssertNotNil(result.best)
    }

    func testAppleMapsServer() async throws {
        let service: AppleMaps
        if let token = environment["APPLE_MAPS_TOKEN"] {
            service = AppleMaps(token: token)
        } else if let team = environment["APPLE_TEAM_ID"], let key = environment["APPLE_KEY_ID"], let privateKey = environment["APPLE_PRIVATE_KEY"] {
            service = AppleMaps(teamID: team, keyID: key, privateKey: privateKey)
        } else {
            throw XCTSkip("Set APPLE_MAPS_TOKEN, or APPLE_TEAM_ID, APPLE_KEY_ID and APPLE_PRIVATE_KEY, to check the Apple Maps Server API.")
        }
        let result = try await RouteFinder(service).routes(from: origin, to: destination)
        report(result)
        XCTAssertNotNil(result.best)
    }

    func testWrongCredentialsAreReportedAsSuch() async throws {
        let finder = RouteFinder(GoogleRoutes(apiKey: "not-a-real-key"), AppleMaps(token: "not-a-real-token"))
        do {
            _ = try await finder.routes(from: origin, to: destination)
            XCTFail("Expected both services to refuse")
        } catch let RouteError.allServicesFailed(failures) {
            failures.forEach { print("live failure:", $0.message) }
            XCTAssertEqual(failures, [
                ServiceFailure(service: "google", error: .badCredentials("API key not valid. Please pass a valid API key.")),
                ServiceFailure(service: "apple", error: .badCredentials("Apple didn't accept the Maps token (Not Authorized).")),
            ])
        }
    }

    private func report(_ result: RouteResult) {
        for route in result.routes {
            print("live:", route.id, route.name ?? "-", "\(route.distanceMeters) m", "\(route.durationSeconds) s", "\(route.coordinates.count) points", route.labels.map(\.rawValue).sorted(), "also:", route.alsoFoundBy)
        }
        for failure in result.failures {
            print("live failure:", failure.message)
        }
    }
}
