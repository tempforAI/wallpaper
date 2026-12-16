import Foundation

public struct Endpoint: Sendable {
    public enum Method: String, Sendable {
        case get = "GET"
        case post = "POST"
        case put = "PUT"
        case patch = "PATCH"
        case delete = "DELETE"
    }

    public enum Auth: Sendable {
        /// Never send a token (login, refresh, public data).
        case none
        /// Send a token when available; on an expired session fall back to anonymous.
        case optional
        /// A token is required; fail with `unauthorized` without one.
        case required
    }

    public var method: Method
    public var path: String
    public var query: [URLQueryItem]
    public var body: Data?
    public var auth: Auth

    public init(_ method: Method, _ path: String, query: [URLQueryItem] = [], auth: Auth = .optional) {
        self.method = method
        self.path = path
        self.query = query
        self.body = nil
        self.auth = auth
    }

    public init<Body: Encodable>(_ method: Method, _ path: String, query: [URLQueryItem] = [], body: Body, auth: Auth = .optional) {
        self.method = method
        self.path = path
        self.query = query
        self.body = try? JSONCoding.makeEncoder().encode(body)
        self.auth = auth
    }
}

/// Builds query items, dropping `nil` / empty values.
public func makeQuery(_ pairs: (String, String?)...) -> [URLQueryItem] {
    pairs.compactMap { pair -> URLQueryItem? in
        guard let value = pair.1, !value.isEmpty else { return nil }
        return URLQueryItem(name: pair.0, value: value)
    }
}

/// Serialises concurrent refreshes so a burst of 401s triggers a single
/// `POST /v1/auth/refresh`.
actor TokenRefresher {
    private var current: Task<AuthTokens, Error>?

    func refresh(_ operation: @escaping @Sendable () async throws -> AuthTokens) async throws -> AuthTokens {
        if let current {
            return try await current.value
        }
        let task = Task { try await operation() }
        current = task
        defer { current = nil }
        return try await task.value
    }
}

/// HTTP client for the Wallpaper API (`docs/api.md`).
///
/// - Adds `Authorization: Bearer` for authenticated endpoints.
/// - On a 401 it refreshes the access token once and retries the request.
/// - Non-2xx responses are decoded into `APIError.http` from the error envelope.
public final class APIClient: @unchecked Sendable {
    public let baseURL: URL
    public let tokenStore: TokenStore
    public let events: AuthEvents
    let session: URLSession
    private let refresher = TokenRefresher()
    private let decoder = JSONCoding.makeDecoder()

    public init(baseURL: URL, tokenStore: TokenStore, events: AuthEvents = AuthEvents(), session: URLSession? = nil) {
        self.baseURL = baseURL
        self.tokenStore = tokenStore
        self.events = events
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.timeoutIntervalForRequest = 30
            configuration.waitsForConnectivity = false
            self.session = URLSession(configuration: configuration)
        }
    }

    /// Accepts `https://host`, `https://host/`, `https://host/v1` or `host:8080`
    /// and returns the origin the `/v1/...` paths are appended to.
    public static func normalizedBaseURL(from input: String) -> URL? {
        var string = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !string.isEmpty else { return nil }
        if !string.contains("://") {
            string = "https://" + string
        }
        while string.hasSuffix("/") { string.removeLast() }
        if string.hasSuffix("/v1") { string.removeLast(3) }
        while string.hasSuffix("/") { string.removeLast() }
        guard let components = URLComponents(string: string),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              let url = components.url
        else { return nil }
        return url
    }

    // MARK: - Public API

    public func send<T: Decodable>(_ endpoint: Endpoint, as type: T.Type = T.self) async throws -> T {
        let data = try await perform(endpoint)
        return try decode(type, from: data)
    }

    /// For endpoints answering `204 No Content` or whose body is irrelevant.
    public func sendWithoutResponse(_ endpoint: Endpoint) async throws {
        _ = try await perform(endpoint)
    }

    /// Stores tokens from a login/refresh response.
    public func store(_ response: AuthResponse) {
        tokenStore.save(AuthTokens(response))
    }

    public func clearTokens() {
        tokenStore.save(nil)
    }

    public func makeRequest(_ endpoint: Endpoint, accessToken: String?) throws -> URLRequest {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw APIError.invalidURL
        }
        var basePath = components.path
        while basePath.hasSuffix("/") { basePath.removeLast() }
        let path = endpoint.path.hasPrefix("/") ? endpoint.path : "/" + endpoint.path
        components.path = basePath + path
        let items = endpoint.query.filter { $0.value != nil }
        if items.isEmpty {
            components.queryItems = nil
        } else {
            components.queryItems = items
            // URLComponents leaves "+" unescaped, which servers read as a space.
            components.percentEncodedQuery = components.percentEncodedQuery?
                .replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else { throw APIError.invalidURL }

        var request = URLRequest(url: url)
        request.httpMethod = endpoint.method.rawValue
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let language = Locale.preferredLanguages.first {
            request.setValue(language, forHTTPHeaderField: "Accept-Language")
        }
        if let body = endpoint.body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let accessToken {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    // MARK: - Pipeline

    func perform(_ endpoint: Endpoint) async throws -> Data {
        let storedTokens: AuthTokens? = endpoint.auth == .none ? nil : tokenStore.load()
        if endpoint.auth == .required && storedTokens == nil {
            throw APIError.unauthorized()
        }

        let (data, response) = try await execute(endpoint, accessToken: storedTokens?.accessToken)
        guard response.statusCode == 401, let tokens = storedTokens else {
            return try validate(data: data, response: response)
        }

        // The access token was rejected: refresh once and retry.
        let refreshed: AuthTokens
        do {
            refreshed = try await refreshTokens(after: tokens)
        } catch let error as APIError where error.isUnauthorized {
            if endpoint.auth == .optional {
                let (retryData, retryResponse) = try await execute(endpoint, accessToken: nil)
                return try validate(data: retryData, response: retryResponse)
            }
            throw error
        }
        let (retryData, retryResponse) = try await execute(endpoint, accessToken: refreshed.accessToken)
        return try validate(data: retryData, response: retryResponse)
    }

    func refreshTokens(after rejected: AuthTokens) async throws -> AuthTokens {
        // Another request may already have refreshed while this one was in flight.
        if let current = tokenStore.load(), current.accessToken != rejected.accessToken {
            return current
        }
        do {
            return try await refresher.refresh { [self] in
                let endpoint = Endpoint(.post, "/v1/auth/refresh", body: RefreshBody(refreshToken: rejected.refreshToken), auth: .none)
                let (data, response) = try await execute(endpoint, accessToken: nil)
                let body = try validate(data: data, response: response)
                let auth = try decode(AuthResponse.self, from: body)
                let tokens = AuthTokens(auth)
                tokenStore.save(tokens)
                events.userUpdated(auth.user)
                return tokens
            }
        } catch let error as APIError {
            // Only a rejected refresh token ends the session; network errors do not.
            if let status = error.status, (400..<500).contains(status), status != 429 {
                tokenStore.save(nil)
                events.sessionExpired()
                throw APIError.unauthorized(error.serverMessage ?? "")
            }
            throw error
        }
    }

    func execute(_ endpoint: Endpoint, accessToken: String?) async throws -> (Data, HTTPURLResponse) {
        let request = try makeRequest(endpoint, accessToken: accessToken)
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
            return (data, http)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw APIError.network(code: error.code.rawValue, message: error.localizedDescription)
        }
    }

    func validate(data: Data, response: HTTPURLResponse) throws -> Data {
        guard (200..<300).contains(response.statusCode) else {
            throw decodeError(data: data, status: response.statusCode)
        }
        return data
    }

    func decodeError(data: Data, status: Int) -> APIError {
        if let envelope = try? decoder.decode(ErrorEnvelope.self, from: data) {
            return .http(status: status, code: envelope.error.code, message: envelope.error.message)
        }
        return .http(status: status, code: APIError.defaultCode(for: status), message: "")
    }

    func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw APIError.decoding(message: String(describing: error))
        }
    }
}

struct RefreshBody: Encodable {
    var refreshToken: String
}
