import XCTest
@testable import BestRoute

final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var failure: URLError?
    nonisolated(unsafe) static var lastRequest: URLRequest?
    nonisolated(unsafe) static var lastBody: Data?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastRequest = request
        Self.lastBody = request.httpBody ?? request.httpBodyStream.map(Self.read)
        if let failure = Self.failure {
            client?.urlProtocol(self, didFailWithError: failure)
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

final class SessionClientTests: XCTestCase {
    var session: URLSession!

    override func setUp() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        session = URLSession(configuration: configuration)
        StubURLProtocol.status = 200
        StubURLProtocol.body = Data()
        StubURLProtocol.failure = nil
    }

    func testGoogleThroughURLSession() async throws {
        StubURLProtocol.body = try Fixtures.data("google/routes.json")
        let google = GoogleRoutes(apiKey: "real-session-key", bundleIdentifier: "com.example.app", session: session)
        let routes = try await google.routes(for: RouteRequest(origin: Coordinate(latitude: 30.0444, longitude: 31.2357), destination: Coordinate(latitude: 29.9792, longitude: 31.1342)))
        XCTAssertEqual(routes.count, 2)
        XCTAssertEqual(StubURLProtocol.lastRequest?.value(forHTTPHeaderField: "X-Goog-Api-Key"), "real-session-key")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(StubURLProtocol.lastBody)) as? [String: Any])
        XCTAssertEqual(body["travelMode"] as? String, "DRIVE")
    }

    func testStatusAndBodyReachTheService() async throws {
        StubURLProtocol.status = 429
        StubURLProtocol.body = try Fixtures.data("google/error-quota.json")
        let google = GoogleRoutes(apiKey: "k", session: session)
        await assertThrows(.quotaExceeded("Quota exceeded for quota metric 'Compute Routes requests' and limit 'Compute Routes requests per minute'.")) {
            try await google.routes(for: RouteRequest(origin: Coordinate(latitude: 1, longitude: 1), destination: Coordinate(latitude: 2, longitude: 2)))
        }
    }

    func testNetworkFailuresBecomeRouteErrors() async throws {
        StubURLProtocol.failure = URLError(.notConnectedToInternet)
        let apple = AppleMaps(token: "t", session: session)
        do {
            _ = try await apple.routes(for: RouteRequest(origin: Coordinate(latitude: 1, longitude: 1), destination: Coordinate(latitude: 2, longitude: 2)))
            XCTFail("Expected a network error")
        } catch RouteError.network {
        } catch {
            XCTFail("Unexpected \(error)")
        }
    }
}
