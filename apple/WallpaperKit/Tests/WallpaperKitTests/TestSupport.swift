import Foundation
@testable import WallpaperKit

/// URLProtocol stub: every request goes to `handler`, which returns a status, headers and body.
final class StubURLProtocol: URLProtocol {
    struct Response {
        var status: Int
        var body: Data
        var headers: [String: String] = ["Content-Type": "application/json"]

        static func json(_ status: Int, _ body: String) -> Response {
            Response(status: status, body: Data(body.utf8))
        }
    }

    typealias Handler = (URLRequest, Data?) throws -> Response

    private static let lock = NSLock()
    nonisolated(unsafe) private static var storedHandler: Handler?
    nonisolated(unsafe) private static var storedRequests: [(request: URLRequest, body: Data?)] = []

    static var handler: Handler? {
        get { lock.lock(); defer { lock.unlock() }; return storedHandler }
        set { lock.lock(); defer { lock.unlock() }; storedHandler = newValue }
    }

    static var requests: [(request: URLRequest, body: Data?)] {
        lock.lock(); defer { lock.unlock() }
        return storedRequests
    }

    static func reset() {
        lock.lock(); defer { lock.unlock() }
        storedHandler = nil
        storedRequests = []
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = Self.readBody(of: request)
        Self.lock.lock()
        Self.storedRequests.append((request, body))
        let handler = Self.storedHandler
        Self.lock.unlock()

        guard let handler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let response = try handler(request, body)
            guard let http = HTTPURLResponse(url: url, statusCode: response.status, httpVersion: "HTTP/1.1", headerFields: response.headers) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: response.body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private static func readBody(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

enum Fixtures {
    static let meJSON = """
    {
      "id": "11111111-1111-4111-8111-111111111111",
      "display_name": "Alice",
      "avatar_url": null,
      "bio": "",
      "email": "a@example.com",
      "phone": null,
      "has_apple": false,
      "role": "user",
      "membership": {"active": true, "expires_at": "2027-01-16T00:00:00Z", "product_id": "member_monthly"},
      "created_at": "2026-12-16T00:00:00Z"
    }
    """

    static func authJSON(access: String, refresh: String = "refresh-2") -> String {
        """
        {"access_token": "\(access)", "refresh_token": "\(refresh)", "expires_in": 3600, "user": \(meJSON)}
        """
    }

    static let wallpaperJSON = """
    {
      "id": "22222222-2222-4222-8222-222222222222",
      "title": "Aurora",
      "description": "",
      "kind": "live",
      "status": "approved",
      "reject_reason": null,
      "access": "paid",
      "price": {"tier": "tier1", "amount_cents": 600, "currency": "CNY",
                "apple_product_id": "com.tempforai.wallpaper.tier1", "google_product_id": "wallpaper_tier1"},
      "width": 3840, "height": 2160, "duration_ms": 5000,
      "thumbnail_url": "https://cdn.example.com/t.jpg",
      "preview_url": "https://cdn.example.com/p.jpg",
      "preview_video_url": "https://cdn.example.com/p.mp4",
      "category": {"id": "33333333-3333-4333-8333-333333333333", "slug": "nature", "name": "自然", "cover_url": null},
      "tags": ["ocean", "4k"],
      "creator": {"id": "11111111-1111-4111-8111-111111111111", "display_name": "Alice", "avatar_url": null},
      "stats": {"likes": 1, "favorites": 2, "comments": 3, "downloads": 4},
      "viewer": {"liked": false, "favorited": true, "owned": false, "entitled": false},
      "created_at": "2026-12-16T08:30:15.123456789Z"
    }
    """

    static func pageJSON(items: [String], next: String?) -> String {
        let cursor = next.map { "\"\($0)\"" } ?? "null"
        return "{\"items\": [\(items.joined(separator: ","))], \"next_cursor\": \(cursor)}"
    }
}
