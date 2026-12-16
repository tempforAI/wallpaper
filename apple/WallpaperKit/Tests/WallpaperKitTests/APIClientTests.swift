import XCTest
@testable import WallpaperKit

final class APIClientTests: XCTestCase {
    private var tokenStore: InMemoryTokenStore!
    private var client: APIClient!

    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        tokenStore = InMemoryTokenStore()
        client = APIClient(
            baseURL: URL(string: "https://api.example.com")!,
            tokenStore: tokenStore,
            session: StubURLProtocol.makeSession()
        )
    }

    override func tearDown() {
        StubURLProtocol.reset()
        super.tearDown()
    }

    func testNormalizesBaseURL() {
        XCTAssertEqual(APIClient.normalizedBaseURL(from: "https://api.example.com/v1/")?.absoluteString, "https://api.example.com")
        XCTAssertEqual(APIClient.normalizedBaseURL(from: " http://192.168.1.10:8080 ")?.absoluteString, "http://192.168.1.10:8080")
        XCTAssertEqual(APIClient.normalizedBaseURL(from: "wall.example.com")?.absoluteString, "https://wall.example.com")
        XCTAssertNil(APIClient.normalizedBaseURL(from: ""))
        XCTAssertNil(APIClient.normalizedBaseURL(from: "ftp://example.com"))
    }

    func testBuildsFeedRequestWithQueryAndOptionalAuth() async throws {
        tokenStore.save(AuthTokens(accessToken: "token-1", refreshToken: "r", expiresAt: Date().addingTimeInterval(3600)))
        StubURLProtocol.handler = { _, _ in .json(200, Fixtures.pageJSON(items: [Fixtures.wallpaperJSON], next: "c2")) }
        let service = RemoteWallpaperService(client: client)

        let page = try await service.feed(FeedQuery(tab: .popular, category: "nature", tag: "c++", kind: .still), cursor: "c1", limit: 20)

        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(page.nextCursor, "c2")
        let request = try XCTUnwrap(StubURLProtocol.requests.first?.request)
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(url.path, "/v1/feed")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(query["tab"], "popular")
        XCTAssertEqual(query["category"], "nature")
        XCTAssertEqual(query["kind"], "static")
        XCTAssertEqual(query["cursor"], "c1")
        XCTAssertEqual(query["limit"], "20")
        XCTAssertEqual(query["tag"], "c++")
        XCTAssertTrue(url.absoluteString.contains("tag=c%2B%2B"), "plus signs must be percent-encoded")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token-1")
    }

    func testPostsSnakeCaseJSONBody() async throws {
        StubURLProtocol.handler = { _, _ in .json(200, Fixtures.authJSON(access: "fresh")) }
        let service = RemoteWallpaperService(client: client)

        let auth = try await service.loginApple(identityToken: "apple-jwt", displayName: "小明")

        XCTAssertEqual(auth.accessToken, "fresh")
        XCTAssertEqual(tokenStore.load()?.accessToken, "fresh", "login stores tokens")
        let recorded = try XCTUnwrap(StubURLProtocol.requests.first)
        XCTAssertEqual(recorded.request.url?.path, "/v1/auth/apple")
        XCTAssertEqual(recorded.request.httpMethod, "POST")
        XCTAssertEqual(recorded.request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertNil(recorded.request.value(forHTTPHeaderField: "Authorization"))
        let body = try XCTUnwrap(recorded.body)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["identity_token"] as? String, "apple-jwt")
        XCTAssertEqual(json["display_name"] as? String, "小明")
    }

    func testDecodesErrorEnvelope() async throws {
        StubURLProtocol.handler = { _, _ in
            .json(402, #"{"error": {"code": "payment_required", "message": "buy it first"}}"#)
        }
        let service = RemoteWallpaperService(client: client)
        do {
            _ = try await service.download(id: "w1", platform: .macos)
            XCTFail("expected an error")
        } catch let error as APIError {
            XCTAssertEqual(error, .http(status: 402, code: "payment_required", message: "buy it first"))
            XCTAssertTrue(error.isPaymentRequired)
            XCTAssertEqual(error.errorDescription, "需要购买或开通会员后才能下载")
        }
        let recorded = try XCTUnwrap(StubURLProtocol.requests.first)
        XCTAssertEqual(recorded.request.url?.path, "/v1/wallpapers/w1/download")
        let body = try XCTUnwrap(recorded.body)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["platform"] as? String, "macos")
    }

    func testFallsBackToStatusCodeWhenBodyIsNotJSON() async throws {
        StubURLProtocol.handler = { _, _ in
            StubURLProtocol.Response(status: 503, body: Data("<html>bad gateway</html>".utf8), headers: ["Content-Type": "text/html"])
        }
        do {
            let _: Me = try await client.send(Endpoint(.get, "/v1/me", auth: .optional))
            XCTFail("expected an error")
        } catch let error as APIError {
            XCTAssertEqual(error.status, 503)
            XCTAssertEqual(error.code, APIErrorCode.internalError)
        }
    }

    func testRequiredAuthFailsFastWithoutToken() async throws {
        StubURLProtocol.handler = { _, _ in .json(200, Fixtures.meJSON) }
        let service = RemoteWallpaperService(client: client)
        do {
            _ = try await service.me()
            XCTFail("expected unauthorized")
        } catch let error as APIError {
            XCTAssertTrue(error.isUnauthorized)
        }
        XCTAssertTrue(StubURLProtocol.requests.isEmpty, "no request without a token")
    }

    func testDecodingErrorIsReported() async throws {
        StubURLProtocol.handler = { _, _ in .json(200, #"{"unexpected": true}"#) }
        do {
            let _: Me = try await client.send(Endpoint(.get, "/v1/me", auth: .none))
            XCTFail("expected a decoding error")
        } catch let error as APIError {
            if case .decoding = error {} else { XCTFail("unexpected \(error)") }
        }
    }

    func testPathEscapingAndDeleteMethod() async throws {
        tokenStore.save(AuthTokens(accessToken: "t", refreshToken: "r", expiresAt: Date().addingTimeInterval(60)))
        StubURLProtocol.handler = { _, _ in .json(200, #"{"liked": false, "likes": 11}"#) }
        let service = RemoteWallpaperService(client: client)

        let response = try await service.setLiked(false, wallpaperId: "abc")

        XCTAssertEqual(response, LikeResponse(liked: false, likes: 11))
        let request = try XCTUnwrap(StubURLProtocol.requests.first?.request)
        XCTAssertEqual(request.httpMethod, "DELETE")
        XCTAssertEqual(request.url?.path, "/v1/wallpapers/abc/like")
    }
}
