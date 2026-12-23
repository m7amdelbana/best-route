import XCTest
@testable import BestRoute

final class RankingTests: XCTestCase {
    func testSharedCases() throws {
        let fixture = try Fixtures.object("ranking.json")
        let paths = try XCTUnwrap(fixture["paths"] as? [String: String])
        let cases = try XCTUnwrap(fixture["cases"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 9)

        for testCase in cases {
            let name = try XCTUnwrap(testCase["name"] as? String)
            let routes = try XCTUnwrap(testCase["routes"] as? [[String: Any]]).map { item -> Route in
                var route = Route(
                    distanceMeters: item["distanceMeters"] as? Int ?? 0,
                    durationSeconds: item["durationSeconds"] as? Int ?? 0,
                    coordinates: (item["path"] as? String).flatMap { paths[$0] }.map(Polyline.decode) ?? [],
                    hasTolls: item["hasTolls"] as? Bool,
                    hasHighways: item["hasHighways"] as? Bool
                )
                route.id = item["id"] as? String ?? ""
                route.service = item["service"] as? String ?? ""
                return route
            }
            let ranked = Ranking.rank(routes, for: try Fixtures.rankingRequest(options(from: testCase["options"])))
            let expected = try XCTUnwrap(testCase["expected"] as? [[String: Any]])
            XCTAssertEqual(ranked.map(\.id), expected.compactMap { $0["id"] as? String }, name)
            for (route, want) in zip(ranked, expected) {
                let labels = Set((want["labels"] as? [String] ?? []).compactMap(RouteLabel.init(rawValue:)))
                XCTAssertEqual(route.labels, labels, "\(name): labels of \(route.id)")
                XCTAssertEqual(route.alsoFoundBy, want["alsoFoundBy"] as? [String] ?? [], "\(name): alsoFoundBy of \(route.id)")
            }
        }
    }

    func testCustomScore() throws {
        let routes = [
            route("google-1", duration: 1000, distance: 10000, path: try Fixtures.path("P"), tolls: true),
            route("apple-1", duration: 1150, distance: 12000, path: try Fixtures.path("R"), tolls: false),
        ]
        let preferTollFree = RoutePreference.custom { Double($0.durationSeconds) + ($0.hasTolls == true ? 600 : 0) }
        let ranked = Ranking.rank(routes, for: try Fixtures.rankingRequest(RouteOptions(preference: preferTollFree)))
        XCTAssertEqual(ranked.map(\.id), ["apple-1", "google-1"])
        XCTAssertEqual(ranked[0].labels, [.best, .noTolls])
        XCTAssertEqual(ranked[1].labels, [.fastest, .shortest])
    }

    func testCustomScoreThatIsNotANumberGoesLast() throws {
        let routes = [
            route("google-1", duration: 900, distance: 10000, path: try Fixtures.path("P")),
            route("apple-1", duration: 1200, distance: 12000, path: try Fixtures.path("R")),
        ]
        let preference = RoutePreference.custom { $0.id == "google-1" ? .nan : 1 }
        let ranked = Ranking.rank(routes, for: try Fixtures.rankingRequest(RouteOptions(preference: preference)))
        XCTAssertEqual(ranked.map(\.id), ["apple-1", "google-1"])
    }

    func testParallelRoadsMergeOnLongTripsOnly() {
        func ranked(toLongitude longitude: Double) -> [Route] {
            func road(_ latitude: Double) -> [Coordinate] {
                [Coordinate(latitude: latitude, longitude: 31.0), Coordinate(latitude: latitude, longitude: longitude)]
            }
            let routes = [
                route("google-1", duration: 1000, distance: 10000, path: road(30.0)),
                route("apple-1", duration: 1010, distance: 10000, path: road(30.0027)),
            ]
            let request = RouteRequest(origin: Coordinate(latitude: 30.0, longitude: 31.0), destination: Coordinate(latitude: 30.0, longitude: longitude))
            return Ranking.rank(routes, for: request)
        }
        XCTAssertEqual(ranked(toLongitude: 31.1).map(\.id), ["google-1", "apple-1"])
        XCTAssertEqual(ranked(toLongitude: 36.0).map(\.id), ["google-1"])
        XCTAssertEqual(ranked(toLongitude: 36.0).first?.alsoFoundBy, ["apple"])
    }

    func testShapeSimilarity() throws {
        let request = try Fixtures.rankingRequest()
        let grid = Grid(from: request.origin, to: request.destination)
        let main = RouteShape(try Fixtures.path("P"), grid: grid)
        let copy = RouteShape(try Fixtures.path("P2"), grid: grid)
        let north = RouteShape(try Fixtures.path("Q"), grid: grid)
        let south = RouteShape(try Fixtures.path("R"), grid: grid)
        XCTAssertEqual(grid.cellMeters, 25)
        XCTAssertGreaterThan(main.similarity(to: copy), 0.95)
        XCTAssertLessThan(main.similarity(to: north), 0.45)
        XCTAssertEqual(main.similarity(to: south), 0.5, accuracy: 0.06)
        XCTAssertEqual(main.similarity(to: south), south.similarity(to: main))
        XCTAssertEqual(RouteShape([], grid: grid).similarity(to: main), 0)
        XCTAssertEqual(RouteShape([Coordinate(latitude: .nan, longitude: 0)], grid: grid).similarity(to: main), 0)
    }

    private func route(_ id: String, duration: Int, distance: Int, path: [Coordinate], tolls: Bool? = nil) -> Route {
        var route = Route(distanceMeters: distance, durationSeconds: duration, coordinates: path, hasTolls: tolls)
        route.id = id
        route.service = String(id.prefix { $0 != "-" })
        return route
    }

    private func options(from value: Any?) -> RouteOptions {
        let object = value as? [String: Any] ?? [:]
        var options = RouteOptions()
        switch object["preference"] as? String {
        case "shortest": options.preference = .shortest
        case "balanced": options.preference = .balanced
        default: options.preference = .fastest
        }
        options.avoid = Set((object["avoid"] as? [String] ?? []).compactMap(Avoid.init(rawValue:)))
        options.limit = object["limit"] as? Int
        if let threshold = object["mergeThreshold"] as? Double {
            options.mergeThreshold = threshold
        }
        return options
    }
}
