import XCTest
@testable import BestRoute

final class PolylineTests: XCTestCase {
    let example = [
        Coordinate(latitude: 38.5, longitude: -120.2),
        Coordinate(latitude: 40.7, longitude: -120.95),
        Coordinate(latitude: 43.252, longitude: -126.453),
    ]
    let encodedExample = "_p~iF~ps|U_ulLnnqC_mqNvxq`@"

    func testEncodesGooglesExample() {
        XCTAssertEqual(Polyline.encode(example), encodedExample)
    }

    func testDecodesGooglesExample() {
        XCTAssertEqual(Polyline.decode(encodedExample), example)
    }

    func testRoundTripKeepsFiveDecimals() {
        let points = [
            Coordinate(latitude: 0, longitude: 0),
            Coordinate(latitude: -33.86785, longitude: 151.20732),
            Coordinate(latitude: 64.1, longitude: -21.9),
            Coordinate(latitude: 30.044419, longitude: 31.235711),
        ]
        let decoded = Polyline.decode(Polyline.encode(points))
        XCTAssertEqual(decoded.count, points.count)
        for (original, copy) in zip(points, decoded) {
            XCTAssertEqual(original.latitude, copy.latitude, accuracy: 0.000006)
            XCTAssertEqual(original.longitude, copy.longitude, accuracy: 0.000006)
        }
    }

    func testRoundsHalvesAwayFromZero() {
        XCTAssertEqual(Polyline.encode([Coordinate(latitude: -12.345675, longitude: 12.345675)]), "ngjjAogjjA")
    }

    func testEncodeLeavesOutInvalidCoordinates() {
        let points = [example[0], Coordinate(latitude: .nan, longitude: 0), example[1], Coordinate(latitude: 91, longitude: 0), example[2]]
        XCTAssertEqual(Polyline.encode(points), encodedExample)
    }

    func testDecodeStopsAtTheLastWholePoint() {
        XCTAssertEqual(Polyline.decode(""), [])
        XCTAssertEqual(Polyline.decode("_p~iF~ps|U_"), [example[0]])
        XCTAssertEqual(Polyline.decode("_p~iF~ps|U\u{7f}"), [example[0]])
    }

    func testDecodeStopsAtCoordinatesOutOfRange() {
        let hugeValue = "~~~~~~~~~~~^"
        XCTAssertEqual(Polyline.decode(String(repeating: hugeValue, count: 40)), [])
        XCTAssertEqual(Polyline.decode("_p~iF~ps|U" + String(repeating: hugeValue, count: 2)), [example[0]])
    }

    func testRoutesEncodeTheirCoordinates() {
        XCTAssertEqual(Route(distanceMeters: 1, durationSeconds: 1, coordinates: example).encodedPolyline, encodedExample)
    }

    func testFixturePathsSurviveARoundTrip() throws {
        let paths = try XCTUnwrap(Fixtures.object("ranking.json")["paths"] as? [String: String])
        XCTAssertEqual(try ["P", "P2", "Q", "R"].map { try Fixtures.path($0).count }, [21, 41, 27, 25])
        for (name, encoded) in paths {
            XCTAssertEqual(Polyline.encode(Polyline.decode(encoded)), encoded, name)
        }
    }
}
