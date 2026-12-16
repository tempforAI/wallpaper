import Foundation

/// `WallpaperService` backed by the HTTP API described in `docs/api.md`.
public final class RemoteWallpaperService: WallpaperService, @unchecked Sendable {
    public let client: APIClient
    public let defaultPageSize = 20

    public init(client: APIClient) {
        self.client = client
    }

    public convenience init(baseURL: URL, tokenStore: TokenStore) {
        self.init(client: APIClient(baseURL: baseURL, tokenStore: tokenStore))
    }

    public var isMock: Bool { false }
    public var isAuthenticated: Bool { client.tokenStore.load() != nil }
    public var authEvents: AuthEvents { client.events }
    public var serverURL: URL? { client.baseURL }

    // MARK: - Request bodies

    private struct EmailRegisterBody: Encodable { var email: String; var password: String; var displayName: String }
    private struct EmailLoginBody: Encodable { var email: String; var password: String }
    private struct PhoneBody: Encodable { var phone: String }
    private struct PhoneVerifyBody: Encodable { var phone: String; var code: String }
    private struct AppleBody: Encodable { var identityToken: String; var displayName: String? }
    private struct DownloadBody: Encodable { var platform: String }
    private struct CommentBody: Encodable { var body: String; var parentId: String? }
    private struct ReportBody: Encodable { var targetType: String; var targetId: String; var reason: String }
    private struct ApplePurchaseBody: Encodable { var signedTransaction: String; var wallpaperId: String? }
    private struct MockPurchaseBody: Encodable { var productId: String; var wallpaperId: String? }

    private func path(_ components: String...) -> String {
        "/v1/" + components.map { component in
            component.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? component
        }.joined(separator: "/")
    }

    // MARK: - Auth

    public func registerEmail(email: String, password: String, displayName: String) async throws -> AuthResponse {
        let response: AuthResponse = try await client.send(Endpoint(.post, "/v1/auth/email/register", body: EmailRegisterBody(email: email, password: password, displayName: displayName), auth: .none))
        client.store(response)
        return response
    }

    public func loginEmail(email: String, password: String) async throws -> AuthResponse {
        let response: AuthResponse = try await client.send(Endpoint(.post, "/v1/auth/email/login", body: EmailLoginBody(email: email, password: password), auth: .none))
        client.store(response)
        return response
    }

    public func sendPhoneCode(phone: String) async throws -> SendCodeResponse {
        try await client.send(Endpoint(.post, "/v1/auth/phone/send-code", body: PhoneBody(phone: phone), auth: .none))
    }

    public func verifyPhone(phone: String, code: String) async throws -> AuthResponse {
        let response: AuthResponse = try await client.send(Endpoint(.post, "/v1/auth/phone/verify", body: PhoneVerifyBody(phone: phone, code: code), auth: .none))
        client.store(response)
        return response
    }

    public func loginApple(identityToken: String, displayName: String?) async throws -> AuthResponse {
        let response: AuthResponse = try await client.send(Endpoint(.post, "/v1/auth/apple", body: AppleBody(identityToken: identityToken, displayName: displayName), auth: .none))
        client.store(response)
        return response
    }

    public func logout() async {
        if let tokens = client.tokenStore.load() {
            try? await client.sendWithoutResponse(Endpoint(.post, "/v1/auth/logout", body: RefreshBody(refreshToken: tokens.refreshToken), auth: .none))
        }
        client.clearTokens()
    }

    // MARK: - Me

    public func me() async throws -> Me {
        try await client.send(Endpoint(.get, "/v1/me", auth: .required))
    }

    public func updateMe(_ patch: MePatch) async throws -> Me {
        try await client.send(Endpoint(.patch, "/v1/me", body: patch, auth: .required))
    }

    public func deleteAccount() async throws {
        try await client.sendWithoutResponse(Endpoint(.delete, "/v1/me", auth: .required))
        client.clearTokens()
    }

    public func myWallpapers(status: WallpaperStatus?, cursor: String?) async throws -> Page<Wallpaper> {
        try await client.send(Endpoint(.get, "/v1/me/wallpapers", query: makeQuery(("status", status?.rawValue), ("cursor", cursor), ("limit", String(defaultPageSize))), auth: .required))
    }

    public func myCollection(_ collection: MyCollection, cursor: String?) async throws -> Page<Wallpaper> {
        try await client.send(Endpoint(.get, "/v1/me/\(collection.rawValue)", query: makeQuery(("cursor", cursor), ("limit", String(defaultPageSize))), auth: .required))
    }

    public func myPurchases(cursor: String?) async throws -> Page<Purchase> {
        try await client.send(Endpoint(.get, "/v1/me/purchases", query: makeQuery(("cursor", cursor), ("limit", String(defaultPageSize))), auth: .required))
    }

    // MARK: - Discovery

    public func feed(_ query: FeedQuery, cursor: String?, limit: Int) async throws -> Page<Wallpaper> {
        let items = makeQuery(
            ("tab", query.tab.rawValue),
            ("category", query.category),
            ("tag", query.tag),
            ("kind", query.kind?.rawValue),
            ("access", query.access?.rawValue),
            ("cursor", cursor),
            ("limit", String(min(max(limit, 1), 50)))
        )
        return try await client.send(Endpoint(.get, "/v1/feed", query: items, auth: query.tab.requiresLogin ? .required : .optional))
    }

    public func search(text: String, kind: WallpaperKind?, cursor: String?, limit: Int) async throws -> Page<Wallpaper> {
        let items = makeQuery(("q", text), ("kind", kind?.rawValue), ("cursor", cursor), ("limit", String(min(max(limit, 1), 50))))
        return try await client.send(Endpoint(.get, "/v1/search", query: items))
    }

    public func searchUsers(text: String, cursor: String?) async throws -> Page<UserProfile> {
        try await client.send(Endpoint(.get, "/v1/search/users", query: makeQuery(("q", text), ("cursor", cursor))))
    }

    public func categories() async throws -> [WallpaperCategory] {
        let response: ItemsResponse<WallpaperCategory> = try await client.send(Endpoint(.get, "/v1/categories"))
        return response.items
    }

    public func popularTags(limit: Int) async throws -> [PopularTag] {
        let response: ItemsResponse<PopularTag> = try await client.send(Endpoint(.get, "/v1/tags/popular", query: makeQuery(("limit", String(limit)))))
        return response.items
    }

    // MARK: - Wallpapers

    public func wallpaper(id: String) async throws -> Wallpaper {
        try await client.send(Endpoint(.get, path("wallpapers", id)))
    }

    public func related(id: String, cursor: String?) async throws -> Page<Wallpaper> {
        try await client.send(Endpoint(.get, path("wallpapers", id, "related"), query: makeQuery(("cursor", cursor))))
    }

    public func download(id: String, platform: DownloadPlatform) async throws -> DownloadResponse {
        try await client.send(Endpoint(.post, path("wallpapers", id, "download"), body: DownloadBody(platform: platform.rawValue)))
    }

    public func setLiked(_ liked: Bool, wallpaperId: String) async throws -> LikeResponse {
        try await client.send(Endpoint(liked ? .post : .delete, path("wallpapers", wallpaperId, "like"), auth: .required))
    }

    public func setFavorited(_ favorited: Bool, wallpaperId: String) async throws -> FavoriteResponse {
        try await client.send(Endpoint(favorited ? .post : .delete, path("wallpapers", wallpaperId, "favorite"), auth: .required))
    }

    public func comments(wallpaperId: String, cursor: String?) async throws -> Page<Comment> {
        try await client.send(Endpoint(.get, path("wallpapers", wallpaperId, "comments"), query: makeQuery(("cursor", cursor))))
    }

    public func postComment(wallpaperId: String, body: String, parentId: String?) async throws -> Comment {
        try await client.send(Endpoint(.post, path("wallpapers", wallpaperId, "comments"), body: CommentBody(body: body, parentId: parentId), auth: .required))
    }

    public func deleteComment(id: String) async throws {
        try await client.sendWithoutResponse(Endpoint(.delete, path("comments", id), auth: .required))
    }

    public func report(_ target: ReportTarget, id: String, reason: String) async throws {
        try await client.sendWithoutResponse(Endpoint(.post, "/v1/reports", body: ReportBody(targetType: target.rawValue, targetId: id, reason: reason), auth: .required))
    }

    // MARK: - Publishing

    public func createUpload(_ request: UploadRequest) async throws -> UploadTicket {
        try await client.send(Endpoint(.post, "/v1/uploads", body: request, auth: .required))
    }

    public func upload(fileAt fileURL: URL, using ticket: UploadTicket, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let target = URL(string: ticket.uploadUrl) else { throw APIError.invalidURL }
        var request = URLRequest(url: target)
        request.httpMethod = ticket.method.isEmpty ? "PUT" : ticket.method.uppercased()
        for (name, value) in ticket.headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        try await FileTransfer.upload(request: request, fileURL: fileURL, progress: progress)
    }

    public func createWallpaper(_ request: CreateWallpaperRequest) async throws -> Wallpaper {
        try await client.send(Endpoint(.post, "/v1/wallpapers", body: request, auth: .required))
    }

    public func deleteWallpaper(id: String) async throws {
        try await client.sendWithoutResponse(Endpoint(.delete, path("wallpapers", id), auth: .required))
    }

    // MARK: - Social

    public func user(id: String) async throws -> UserProfile {
        try await client.send(Endpoint(.get, path("users", id)))
    }

    public func userWallpapers(id: String, cursor: String?) async throws -> Page<Wallpaper> {
        try await client.send(Endpoint(.get, path("users", id, "wallpapers"), query: makeQuery(("cursor", cursor))))
    }

    public func follows(_ relation: FollowRelation, userId: String, cursor: String?) async throws -> Page<UserProfile> {
        try await client.send(Endpoint(.get, path("users", userId, relation.rawValue), query: makeQuery(("cursor", cursor))))
    }

    public func setFollowing(_ following: Bool, userId: String) async throws -> FollowResponse {
        try await client.send(Endpoint(following ? .post : .delete, path("users", userId, "follow"), auth: .required))
    }

    // MARK: - Store

    public func storeProducts() async throws -> StoreProducts {
        try await client.send(Endpoint(.get, "/v1/store/products", auth: .none))
    }

    public func submitApplePurchase(signedTransaction: String, wallpaperId: String?) async throws -> PurchaseResult {
        try await client.send(Endpoint(.post, "/v1/purchases/apple", body: ApplePurchaseBody(signedTransaction: signedTransaction, wallpaperId: wallpaperId), auth: .required))
    }

    public func submitMockPurchase(productId: String, wallpaperId: String?) async throws -> PurchaseResult {
        try await client.send(Endpoint(.post, "/v1/purchases/mock", body: MockPurchaseBody(productId: productId, wallpaperId: wallpaperId), auth: .required))
    }

    // MARK: - Creator

    public func earnings(cursor: String?) async throws -> Earnings {
        try await client.send(Endpoint(.get, "/v1/creator/earnings", query: makeQuery(("cursor", cursor)), auth: .required))
    }

    // MARK: - Health

    public func healthCheck() async throws {
        let response: HealthResponse = try await client.send(Endpoint(.get, "/healthz", auth: .none))
        guard response.status == "ok" else { throw APIError.invalidResponse }
    }
}
