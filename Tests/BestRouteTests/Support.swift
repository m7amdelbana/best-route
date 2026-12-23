import Foundation
import XCTest
@testable import BestRoute

enum Fixtures {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("fixtures")

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: root.appendingPathComponent(name))
    }

    static func object(_ name: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data(name)) as? [String: Any])
    }

    static func response(_ name: String, status: Int = 200) throws -> HTTPResponse {
        HTTPResponse(status: status, body: try data(name))
    }

    static func path(_ name: String) throws -> [Coordinate] {
        let paths = try XCTUnwrap(object("ranking.json")["paths"] as? [String: String])
        return Polyline.decode(try XCTUnwrap(paths[name]))
    }

    static func rankingRequest(_ options: RouteOptions = RouteOptions()) throws -> RouteRequest {
        let fixture = try object("ranking.json")
        return RouteRequest(origin: try coordinate(fixture["origin"]), destination: try coordinate(fixture["destination"]), options: options)
    }

    private static func coordinate(_ value: Any?) throws -> Coordinate {
        let object = try XCTUnwrap(value as? [String: Double])
        return Coordinate(latitude: try XCTUnwrap(object["latitude"]), longitude: try XCTUnwrap(object["longitude"]))
    }
}

final class StubClient: HTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var queues: [String: [HTTPResponse]]
    private var log: [URLRequest] = []

    init(_ queues: [String: [HTTPResponse]]) {
        self.queues = queues
    }

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return log
    }

    func requests(to path: String) -> [URLRequest] {
        requests.filter { $0.url?.path == path }
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        try answer(request)
    }

    private func answer(_ request: URLRequest) throws -> HTTPResponse {
        lock.lock()
        defer { lock.unlock() }
        log.append(request)
        let path = request.url?.path ?? ""
        guard var queue = queues[path], !queue.isEmpty else {
            throw RouteError.network("No stub answer for \(path)")
        }
        let next = queue.count > 1 ? queue.removeFirst() : queue[0]
        queues[path] = queue
        return next
    }
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ date: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
        current = date
    }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        current = current.addingTimeInterval(seconds)
    }
}

struct FakeService: RouteService {
    let name: String
    let answer: @Sendable () async throws -> [Route]

    func routes(for request: RouteRequest) async throws -> [Route] {
        try await answer()
    }
}

func jsonBody(_ request: URLRequest) throws -> [String: Any] {
    try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
}

func assertThrows<T>(_ expected: RouteError, file: StaticString = #filePath, line: UInt = #line, _ body: () async throws -> T) async {
    do {
        _ = try await body()
        XCTFail("Expected \(expected) but nothing was thrown", file: file, line: line)
    } catch let error as RouteError {
        XCTAssertEqual(error, expected, file: file, line: line)
    } catch {
        XCTFail("Expected \(expected) but got \(error)", file: file, line: line)
    }
}
