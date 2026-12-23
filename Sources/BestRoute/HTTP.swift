import Foundation

struct HTTPResponse: Sendable {
    let status: Int
    let body: Data

    var isSuccess: Bool {
        (200..<300).contains(status)
    }

    var text: String {
        String(decoding: body, as: UTF8.self)
    }
}

protocol HTTPClient: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPResponse
}

struct SessionClient: HTTPClient {
    let session: URLSession

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw RouteError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw RouteError.invalidResponse("The answer wasn't an HTTP response.")
        }
        return HTTPResponse(status: http.statusCode, body: data)
    }
}

enum Query {
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~,:")

    static func encode(_ items: [(name: String, value: String)]) -> String {
        items
            .map { "\($0.name)=\($0.value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? $0.value)" }
            .joined(separator: "&")
    }
}

enum Format {
    static func coordinate(_ coordinate: Coordinate) -> String {
        String(format: "%.6f,%.6f", coordinate.latitude, coordinate.longitude)
    }

    static func timestamp(_ date: Date) -> String {
        date.formatted(.iso8601)
    }
}
