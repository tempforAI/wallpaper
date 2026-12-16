import XCTest
@testable import WallpaperKit

final class TokenRefreshTests: XCTestCase {
    private var tokenStore: InMemoryTokenStore!
    private var events: AuthEvents!
    private var client: APIClient!

    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        tokenStore = InMemoryTokenStore(tokens: AuthTokens(accessToken: "old", refreshToken: "refresh-1", expiresAt: Date()))
        events = AuthEvents()
        client = APIClient(
            baseURL: URL(string: "https://api.example.com")!,
            tokenStore: tokenStore,
            events: events,
            session: StubURLProtocol.makeSession()
        )
    }

    override func tearDown() {
        StubURLProtocol.reset()
        super.tearDown()
    }

    func testRefreshesOnceAndRetriesWithNewToken() async throws {
        StubURLProtocol.handler = { request, body in
            switch request.url?.path {
            case "/v1/auth/refresh":
                let json = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any]
                XCTAssertEqual(json?["refresh_token"] as? String, "refresh-1")
                return .json(200, Fixtures.authJSON(access: "new", refresh: "refresh-2"))
            case "/v1/me":
                if request.value(forHTTPHeaderField: "Authorization") == "Bearer new" {
                    return .json(200, Fixtures.meJSON)
                }
                return .json(401, #"{"error": {"code": "unauthorized", "message": "token expired"}}"#)
            default:
                return .json(404, "{}")
            }
        }
        let updated = expectation(description: "user updated from refresh")
        events.onUserUpdated = { me in
            XCTAssertEqual(me.displayName, "Alice")
            updated.fulfill()
        }

        let service = RemoteWallpaperService(client: client)
        let me = try await service.me()

        XCTAssertEqual(me.displayName, "Alice")
        XCTAssertEqual(tokenStore.load()?.accessToken, "new")
        XCTAssertEqual(tokenStore.load()?.refreshToken, "refresh-2")
        let paths = StubURLProtocol.requests.compactMap { $0.request.url?.path }
        XCTAssertEqual(paths, ["/v1/me", "/v1/auth/refresh", "/v1/me"])
        let refresh = StubURLProtocol.requests[1].request
        XCTAssertNil(refresh.value(forHTTPHeaderField: "Authorization"), "refresh is sent without the expired token")
        await fulfillment(of: [updated], timeout: 2)
    }

    func testConcurrentUnauthorizedRequestsShareOneRefresh() async throws {
        StubURLProtocol.handler = { request, _ in
            if request.url?.path == "/v1/auth/refresh" {
                Thread.sleep(forTimeInterval: 0.05)
                return .json(200, Fixtures.authJSON(access: "new"))
            }
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer new" {
                return .json(200, Fixtures.meJSON)
            }
            return .json(401, #"{"error": {"code": "unauthorized", "message": "expired"}}"#)
        }
        let service = RemoteWallpaperService(client: client)

        async let first = service.me()
        async let second = service.me()
        async let third = service.me()
        let results = try await [first, second, third]

        XCTAssertEqual(results.map(\.displayName), ["Alice", "Alice", "Alice"])
        let refreshCount = StubURLProtocol.requests.filter { $0.request.url?.path == "/v1/auth/refresh" }.count
        XCTAssertEqual(refreshCount, 1)
    }

    func testRejectedRefreshSignsOut() async throws {
        StubURLProtocol.handler = { request, _ in
            if request.url?.path == "/v1/auth/refresh" {
                return .json(401, #"{"error": {"code": "unauthorized", "message": "refresh token revoked"}}"#)
            }
            return .json(401, #"{"error": {"code": "unauthorized", "message": "expired"}}"#)
        }
        let expired = expectation(description: "session expired")
        events.onSessionExpired = { expired.fulfill() }
        let service = RemoteWallpaperService(client: client)

        do {
            _ = try await service.me()
            XCTFail("expected unauthorized")
        } catch let error as APIError {
            XCTAssertTrue(error.isUnauthorized)
        }

        XCTAssertNil(tokenStore.load(), "tokens are cleared")
        await fulfillment(of: [expired], timeout: 2)
        let refreshCount = StubURLProtocol.requests.filter { $0.request.url?.path == "/v1/auth/refresh" }.count
        XCTAssertEqual(refreshCount, 1, "no refresh loop")
    }

    func testOptionalAuthEndpointFallsBackToAnonymousAfterRejectedRefresh() async throws {
        StubURLProtocol.handler = { request, _ in
            if request.url?.path == "/v1/auth/refresh" {
                return .json(401, #"{"error": {"code": "unauthorized", "message": "revoked"}}"#)
            }
            if request.value(forHTTPHeaderField: "Authorization") == nil {
                return .json(200, Fixtures.wallpaperJSON)
            }
            return .json(401, #"{"error": {"code": "unauthorized", "message": "expired"}}"#)
        }
        let service = RemoteWallpaperService(client: client)

        let wallpaper = try await service.wallpaper(id: "22222222-2222-4222-8222-222222222222")

        XCTAssertEqual(wallpaper.title, "Aurora")
        XCTAssertNil(tokenStore.load())
    }

    func testNetworkFailureDuringRefreshKeepsTokens() async throws {
        StubURLProtocol.handler = { request, _ in
            if request.url?.path == "/v1/auth/refresh" {
                throw URLError(.notConnectedToInternet)
            }
            return .json(401, #"{"error": {"code": "unauthorized", "message": "expired"}}"#)
        }
        let service = RemoteWallpaperService(client: client)
        do {
            _ = try await service.me()
            XCTFail("expected a network error")
        } catch let error as APIError {
            if case .network = error {} else { XCTFail("unexpected \(error)") }
        }
        XCTAssertEqual(tokenStore.load()?.refreshToken, "refresh-1", "a flaky network must not sign the user out")
    }
}
