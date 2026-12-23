import XCTest
@testable import BestRoute

final class RouteFinderTests: XCTestCase {
    let origin = Coordinate(latitude: 30.0444, longitude: 31.2357)
    let destination = Coordinate(latitude: 30.0444, longitude: 31.3395)

    func testAsksEveryServiceAndRanksTheirRoutesTogether() async throws {
        let p = try Fixtures.path("P"), q = try Fixtures.path("Q"), p2 = try Fixtures.path("P2"), r = try Fixtures.path("R")
        let google = FakeService(name: "google") {
            [Route(distanceMeters: 10000, durationSeconds: 1300, coordinates: p), Route(distanceMeters: 13000, durationSeconds: 1250, coordinates: q)]
        }
        let apple = FakeService(name: "apple") {
            [Route(distanceMeters: 10050, durationSeconds: 1180, coordinates: p2), Route(distanceMeters: 12000, durationSeconds: 1400, coordinates: r)]
        }

        let result = try await RouteFinder(google, apple).routes(from: origin, to: destination)

        XCTAssertEqual(result.routes.map(\.id), ["apple-1", "google-2", "apple-2"])
        XCTAssertEqual(result.routes.map(\.service), ["apple", "google", "apple"])
        XCTAssertEqual(result.best?.alsoFoundBy, ["google"])
        XCTAssertEqual(result.best?.labels, [.best, .fastest, .shortest])
        XCTAssertEqual(result.failures, [])
    }

    func testKeepsTheRoutesWhenAServiceFails() async throws {
        let p = try Fixtures.path("P")
        let google = FakeService(name: "google") { [Route(distanceMeters: 10000, durationSeconds: 1300, coordinates: p)] }
        let apple = FakeService(name: "apple") { throw RouteError.badCredentials("Not Authorized") }

        let result = try await RouteFinder(services: [google, apple]).routes(from: origin, to: destination)

        XCTAssertEqual(result.routes.map(\.id), ["google-1"])
        XCTAssertEqual(result.failures, [ServiceFailure(service: "apple", error: .badCredentials("Not Authorized"))])
        XCTAssertEqual(result.failures.first?.message, "apple: The service didn't accept the credentials: Not Authorized")
    }

    func testThrowsWhenEveryServiceFails() async {
        let google = FakeService(name: "google") { throw RouteError.quotaExceeded("slow down") }
        let apple = FakeService(name: "apple") { throw URLError(.timedOut) }
        do {
            _ = try await RouteFinder(google, apple).routes(from: origin, to: destination)
            XCTFail("Expected every service to fail")
        } catch let RouteError.allServicesFailed(failures) {
            XCTAssertEqual(failures.map(\.service), ["google", "apple"])
            XCTAssertEqual(failures[0].error, .quotaExceeded("slow down"))
            guard case .requestFailed(status: 0, _) = failures[1].error else {
                return XCTFail("Unexpected \(failures[1].error)")
            }
        } catch {
            XCTFail("Unexpected \(error)")
        }
    }

    func testAServiceThatCancelsItselfCountsAsAFailure() async throws {
        let p = try Fixtures.path("P")
        let google = FakeService(name: "google") { [Route(distanceMeters: 10000, durationSeconds: 1300, coordinates: p)] }
        let apple = FakeService(name: "apple") { throw CancellationError() }

        let result = try await RouteFinder(google, apple).routes(from: origin, to: destination)

        XCTAssertEqual(result.routes.map(\.id), ["google-1"])
        XCTAssertEqual(result.failures, [ServiceFailure(service: "apple", error: .requestFailed(status: 0, message: "The service stopped before it answered."))])
    }

    func testCancellingTheSearchStopsTheServices() async {
        let slow = FakeService(name: "google") {
            try await Task.sleep(nanoseconds: 30_000_000_000)
            return []
        }
        let search = Task { [origin, destination] in
            try await RouteFinder(slow).routes(from: origin, to: destination)
        }
        let started = Date()
        search.cancel()
        do {
            _ = try await search.value
            XCTFail("Expected the search to be cancelled")
        } catch is CancellationError {
            XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        } catch {
            XCTFail("Unexpected \(error)")
        }
    }

    func testNoRoutesIsAnEmptyResult() async throws {
        let result = try await RouteFinder(FakeService(name: "google") { [] }).routes(from: origin, to: destination)
        XCTAssertEqual(result.routes, [])
        XCTAssertNil(result.best)
        XCTAssertEqual(result.failures, [])
    }

    func testChecksItsInput() async {
        await assertThrows(.noServices) {
            try await RouteFinder(services: []).routes(from: self.origin, to: self.destination)
        }
        let finder = RouteFinder(FakeService(name: "google") { [] })
        await assertThrows(.invalidCoordinate(Coordinate(latitude: 91, longitude: 0))) {
            try await finder.routes(from: Coordinate(latitude: 91, longitude: 0), to: self.destination)
        }
        do {
            _ = try await finder.routes(from: origin, to: Coordinate(latitude: 0, longitude: .nan))
            XCTFail("Expected an invalid coordinate")
        } catch let RouteError.invalidCoordinate(coordinate) {
            XCTAssertTrue(coordinate.longitude.isNaN)
        } catch {
            XCTFail("Unexpected \(error)")
        }
    }

    func testServicesWithTheSameNameGetNumbered() async throws {
        let google = FakeService(name: "google") { [Route(distanceMeters: 1, durationSeconds: 1, coordinates: [])] }
        let result = try await RouteFinder(google, google, google).routes(from: origin, to: destination)
        XCTAssertEqual(result.routes.map(\.id), ["google-1", "google2-1", "google3-1"])
        XCTAssertEqual(RouteFinder.uniqueNames(["a", "a2", "a"]), ["a", "a2", "a3"])
    }

    func testAsksTheServicesAtTheSameTime() async throws {
        let gate = Gate(expected: 2)
        let waitForTheOther: @Sendable () async throws -> [Route] = {
            try await gate.arriveAndWait()
            return []
        }
        let finder = RouteFinder(FakeService(name: "google", answer: waitForTheOther), FakeService(name: "apple", answer: waitForTheOther))

        let result = try await finder.routes(from: origin, to: destination)

        XCTAssertEqual(result.failures, [])
    }

    func testErrorMessages() {
        XCTAssertEqual(RouteError.noServices.localizedDescription, "No route services are set up. Give RouteFinder GoogleRoutes, AppleMaps or your own RouteService.")
        XCTAssertEqual(RouteError.unsupportedMode(.motorcycle).localizedDescription, "This service doesn't offer motorcycle routes.")
        XCTAssertEqual(RouteError.requestFailed(status: 0, message: "boom").localizedDescription, "The request failed: boom")
        XCTAssertEqual(RouteError.requestFailed(status: 502, message: "Bad Gateway").localizedDescription, "The service answered with HTTP 502: Bad Gateway")
        XCTAssertEqual(
            RouteError.allServicesFailed([ServiceFailure(service: "google", error: .network("offline"))]).localizedDescription,
            "Every route service failed. google: The network request failed: offline"
        )
    }
}

private actor Gate {
    private let expected: Int
    private var arrived = 0

    init(expected: Int) {
        self.expected = expected
    }

    func arriveAndWait() async throws {
        arrived += 1
        let deadline = Date().addingTimeInterval(2)
        while arrived < expected, Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        guard arrived >= expected else {
            throw RouteError.network("The services were asked one after another.")
        }
    }
}
