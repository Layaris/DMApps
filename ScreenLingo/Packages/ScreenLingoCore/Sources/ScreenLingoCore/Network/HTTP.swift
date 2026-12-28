import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct HTTPRequest: Sendable {
    public var url: URL
    public var method: String
    public var headers: [String: String]
    public var body: Data?
    public var timeout: TimeInterval

    public init(
        url: URL, method: String = "GET", headers: [String: String] = [:], body: Data? = nil,
        timeout: TimeInterval = 30
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.timeout = timeout
    }

    public static func json(
        _ url: URL, headers: [String: String], body: JSONValue, timeout: TimeInterval = 30
    ) throws -> HTTPRequest {
        var headers = headers
        headers["Content-Type"] = "application/json"
        return HTTPRequest(
            url: url, method: "POST", headers: headers, body: try body.encoded(), timeout: timeout
        )
    }
}

public struct HTTPResponse: Sendable {
    public var status: Int
    /// Header names are lowercased.
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    public var isSuccess: Bool { (200..<300).contains(status) }
}

/// The network as the engines see it; tests replace it with canned answers.
public protocol HTTPTransport: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
    /// Streams the lines of a successful response. An error status throws `TranslationFailure`.
    func lines(_ request: HTTPRequest) -> AsyncThrowingStream<String, any Error>
}

public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        do {
            let (data, response) = try await session.data(for: urlRequest(request))
            return Self.response(response, body: data)
        } catch {
            throw TranslationFailure(networkError: error)
        }
    }

    public func lines(_ request: HTTPRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    #if canImport(FoundationNetworking)
                    let response = try await send(request)
                    guard response.isSuccess else { throw TranslationFailure(response: response) }
                    for line in String(decoding: response.body, as: UTF8.self).split(whereSeparator: \.isNewline) {
                        continuation.yield(String(line))
                    }
                    #else
                    let (bytes, raw) = try await session.bytes(for: urlRequest(request))
                    var response = Self.response(raw, body: Data())
                    if response.isSuccess {
                        for try await line in bytes.lines { continuation.yield(line) }
                    } else {
                        for try await byte in bytes { response.body.append(byte) }
                        throw TranslationFailure(response: response)
                    }
                    #endif
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: TranslationFailure(networkError: error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func urlRequest(_ request: HTTPRequest) -> URLRequest {
        var result = URLRequest(url: request.url, timeoutInterval: request.timeout)
        result.httpMethod = request.method
        result.httpBody = request.body
        for (name, value) in request.headers { result.setValue(value, forHTTPHeaderField: name) }
        return result
    }

    private static func response(_ response: URLResponse, body: Data) -> HTTPResponse {
        guard let http = response as? HTTPURLResponse else { return HTTPResponse(status: 0, body: body) }
        var headers: [String: String] = [:]
        for (name, value) in http.allHeaderFields {
            headers["\(name)".lowercased()] = "\(value)"
        }
        return HTTPResponse(status: http.statusCode, headers: headers, body: body)
    }
}

/// Repeats requests that failed for a passing reason: a busy server or a rate limit about to lift.
public struct RetryingTransport: HTTPTransport {
    private let base: any HTTPTransport
    private let attempts: Int
    /// A longer wait than this is reported at once, so that another engine can step in.
    private let longestWait: TimeInterval

    public init(_ base: any HTTPTransport, attempts: Int = 3, longestWait: TimeInterval = 4) {
        self.base = base
        self.attempts = attempts
        self.longestWait = longestWait
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var attempt = 1
        while true {
            let response = try await base.send(request)
            guard [408, 429, 500, 502, 503, 504, 529].contains(response.status), attempt < attempts else {
                return response
            }
            let backoff = 0.4 * pow(2, Double(attempt - 1)) + Double.random(in: 0...0.2)
            let wait = response.headers["retry-after"].flatMap(TimeInterval.init) ?? backoff
            guard wait <= longestWait else { return response }
            try await Task.sleep(for: .seconds(wait))
            attempt += 1
        }
    }

    public func lines(_ request: HTTPRequest) -> AsyncThrowingStream<String, any Error> {
        base.lines(request)
    }
}
