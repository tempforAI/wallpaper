import Foundation

/// In-memory implementation of `WallpaperService` used when no server URL is
/// configured ("演示数据" mode) and by tests. It mirrors the server's rules:
/// login-only endpoints throw `unauthorized`, locked downloads throw
/// `payment_required`, cursors are opaque offsets.
public final class MockWallpaperService: WallpaperService, @unchecked Sendable {
    public static let phoneCode = "123456"
    public static let mockAccessToken = "mock-access-token"

    private struct State {
        var me: Me
        var wallpapers: [Wallpaper]
        var uploads: [Wallpaper]
        var liked: Set<String> = []
        var favorited: Set<String> = []
        var downloaded: [String] = []
        var owned: Set<String> = []
        var following: Set<String> = []
        var comments: [String: [Comment]] = [:]
        var purchases: [Purchase] = []
        var creators: [UserProfile]
        var uploadedFiles: [String: URL] = [:]
    }

    private let lock = NSLock()
    private var state: State
    private let tokenStore: TokenStore
    private let latencyNanoseconds: UInt64
    private let uploadDirectory: URL
    public let authEvents = AuthEvents()

    /// - Parameter latency: simulated network latency in seconds (0 in tests).
    public init(tokenStore: TokenStore = InMemoryTokenStore(), latency: TimeInterval = 0.25) {
        self.tokenStore = tokenStore
        self.latencyNanoseconds = UInt64(max(0, latency) * 1_000_000_000)
        self.uploadDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("MockUploads", isDirectory: true)
        self.state = MockWallpaperService.initialState()
    }

    private static func initialState() -> State {
        let wallpapers = MockData.wallpapers()
        var state = State(me: MockData.me, wallpapers: wallpapers, uploads: MockData.myUploads(), creators: MockData.creators)
        for wallpaper in wallpapers {
            state.comments[wallpaper.id] = MockData.comments(for: wallpaper, count: wallpaper.stats.comments)
        }
        // The demo user already owns one paid wallpaper and has a purchase record for it.
        if let paid = wallpapers.first(where: { $0.access == .paid }), let price = paid.price {
            state.owned.insert(paid.id)
            state.purchases.append(Purchase(
                id: MockData.uuid(401),
                store: .mock,
                productId: price.appleProductId ?? price.tier,
                wallpaperId: paid.id,
                kind: .wallpaper,
                amountCents: price.amountCents,
                currency: price.currency,
                status: .active,
                purchasedAt: MockData.referenceDate.addingTimeInterval(-86_400 * 3)
            ))
        }
        state.favorited = Set(wallpapers.filter { $0.access == .free }.prefix(4).map(\.id))
        state.following = [MockData.creators[2].id]
        return state
    }

    public var isMock: Bool { true }
    public var serverURL: URL? { nil }
    public var isAuthenticated: Bool { tokenStore.load() != nil }

    // MARK: - Helpers

    private func simulateLatency() async throws {
        if latencyNanoseconds > 0 {
            try await Task.sleep(nanoseconds: latencyNanoseconds)
        }
    }

    private func requireAuth() throws {
        guard isAuthenticated else { throw APIError.unauthorized() }
    }

    private func withState<T>(_ body: (inout State) throws -> T) rethrows -> T {
        try lock.sync { try body(&state) }
    }

    private func signIn() -> AuthResponse {
        let tokens = AuthTokens(accessToken: Self.mockAccessToken, refreshToken: "mock-refresh-token", expiresAt: Date().addingTimeInterval(3600 * 24 * 30))
        tokenStore.save(tokens)
        let me = withState { $0.me }
        return AuthResponse(accessToken: tokens.accessToken, refreshToken: tokens.refreshToken, expiresIn: 3600 * 24 * 30, user: me)
    }

    static func paginate<T: Codable>(_ items: [T], cursor: String?, limit: Int) -> Page<T> {
        let start = cursor.flatMap { Int($0) } ?? 0
        let safeStart = min(max(start, 0), items.count)
        let end = min(safeStart + max(limit, 1), items.count)
        let next = end < items.count ? String(end) : nil
        return Page(items: Array(items[safeStart..<end]), nextCursor: next)
    }

    /// Adds viewer-specific fields like the real server does.
    private func decorate(_ wallpaper: Wallpaper, state: State, signedIn: Bool) -> Wallpaper {
        var copy = wallpaper
        let liked = signedIn && state.liked.contains(wallpaper.id)
        let favorited = signedIn && state.favorited.contains(wallpaper.id)
        let owned = signedIn && state.owned.contains(wallpaper.id)
        let isCreator = signedIn && wallpaper.creator.id == state.me.id
        let entitled: Bool
        switch wallpaper.access {
        case .free: entitled = true
        case .membership: entitled = signedIn && (state.me.isMember || isCreator)
        case .paid: entitled = owned || isCreator
        }
        copy.viewer = WallpaperViewer(liked: liked, favorited: favorited, owned: owned, entitled: entitled)
        copy.stats.likes = wallpaper.stats.likes + (liked ? 1 : 0)
        copy.stats.favorites = wallpaper.stats.favorites + (favorited ? 1 : 0)
        copy.stats.comments = state.comments[wallpaper.id]?.count ?? wallpaper.stats.comments
        return copy
    }

    private func decorated(_ wallpapers: [Wallpaper]) -> [Wallpaper] {
        let signedIn = isAuthenticated
        return withState { state in wallpapers.map { decorate($0, state: state, signedIn: signedIn) } }
    }

    private func findWallpaper(_ id: String) throws -> Wallpaper {
        let match: Wallpaper? = withState { state in
            if let item = state.wallpapers.first(where: { $0.id == id }) { return item }
            return state.uploads.first(where: { $0.id == id })
        }
        guard let wallpaper = match else {
            throw APIError.http(status: 404, code: APIErrorCode.notFound, message: "wallpaper not found")
        }
        return decorated([wallpaper])[0]
    }

    private func profile(for id: String) -> UserProfile? {
        let signedIn = isAuthenticated
        return withState { state -> UserProfile? in
            if id == state.me.id {
                let count = state.uploads.count
                return UserProfile(id: state.me.id, displayName: state.me.displayName, avatarUrl: state.me.avatarUrl, bio: state.me.bio, stats: UserStats(followers: 3, following: state.following.count, wallpapers: count, likesReceived: 0), viewer: ProfileViewer(following: false, isSelf: signedIn), createdAt: state.me.createdAt)
            }
            guard var creator = state.creators.first(where: { $0.id == id }) else { return nil }
            let following = signedIn && state.following.contains(id)
            creator.viewer = ProfileViewer(following: following, isSelf: false)
            creator.stats.followers += following ? 1 : 0
            creator.stats.wallpapers = state.wallpapers.filter { $0.creator.id == id }.count
            return creator
        }
    }

    // MARK: - Auth

    public func registerEmail(email: String, password: String, displayName: String) async throws -> AuthResponse {
        try await simulateLatency()
        guard email.contains("@") else {
            throw APIError.http(status: 400, code: APIErrorCode.badRequest, message: "请输入有效的邮箱地址")
        }
        guard password.count >= 8 else {
            throw APIError.http(status: 400, code: APIErrorCode.badRequest, message: "密码至少 8 位")
        }
        withState { state in
            state.me.email = email
            if !displayName.isEmpty { state.me.displayName = displayName }
        }
        return signIn()
    }

    public func loginEmail(email: String, password: String) async throws -> AuthResponse {
        try await simulateLatency()
        guard email.contains("@"), password.count >= 8 else {
            throw APIError.http(status: 401, code: APIErrorCode.unauthorized, message: "邮箱或密码错误")
        }
        withState { $0.me.email = email }
        return signIn()
    }

    public func sendPhoneCode(phone: String) async throws -> SendCodeResponse {
        try await simulateLatency()
        guard phone.hasPrefix("+"), phone.count >= 8 else {
            throw APIError.http(status: 400, code: APIErrorCode.badRequest, message: "手机号格式不正确")
        }
        return SendCodeResponse(sent: true, retryAfter: 60)
    }

    public func verifyPhone(phone: String, code: String) async throws -> AuthResponse {
        try await simulateLatency()
        guard code == Self.phoneCode else {
            throw APIError.http(status: 400, code: APIErrorCode.invalidCode, message: "invalid code")
        }
        withState { $0.me.phone = phone }
        return signIn()
    }

    public func loginApple(identityToken: String, displayName: String?) async throws -> AuthResponse {
        try await simulateLatency()
        guard !identityToken.isEmpty else { throw APIError.unauthorized() }
        withState { state in
            state.me.hasApple = true
            if let displayName, !displayName.isEmpty { state.me.displayName = displayName }
        }
        return signIn()
    }

    public func logout() async {
        tokenStore.save(nil)
    }

    // MARK: - Me

    public func me() async throws -> Me {
        try await simulateLatency()
        try requireAuth()
        return withState { $0.me }
    }

    public func updateMe(_ patch: MePatch) async throws -> Me {
        try await simulateLatency()
        try requireAuth()
        return withState { state in
            if let name = patch.displayName { state.me.displayName = name }
            if let bio = patch.bio { state.me.bio = bio }
            return state.me
        }
    }

    public func deleteAccount() async throws {
        try await simulateLatency()
        try requireAuth()
        tokenStore.save(nil)
        withState { $0 = MockWallpaperService.initialState() }
    }

    public func myWallpapers(status: WallpaperStatus?, cursor: String?) async throws -> Page<Wallpaper> {
        try await simulateLatency()
        try requireAuth()
        let uploads = withState { $0.uploads }.filter { status == nil || $0.status == status }
        return Self.paginate(decorated(uploads), cursor: cursor, limit: 20)
    }

    public func myCollection(_ collection: MyCollection, cursor: String?) async throws -> Page<Wallpaper> {
        try await simulateLatency()
        try requireAuth()
        let items: [Wallpaper] = withState { state in
            switch collection {
            case .favorites: return state.wallpapers.filter { state.favorited.contains($0.id) }
            case .likes: return state.wallpapers.filter { state.liked.contains($0.id) }
            case .downloads:
                return state.downloaded.compactMap { id in state.wallpapers.first { $0.id == id } }
            }
        }
        return Self.paginate(decorated(items), cursor: cursor, limit: 20)
    }

    public func myPurchases(cursor: String?) async throws -> Page<Purchase> {
        try await simulateLatency()
        try requireAuth()
        let purchases = withState { $0.purchases }.sorted { $0.purchasedAt > $1.purchasedAt }
        return Self.paginate(purchases, cursor: cursor, limit: 20)
    }

    // MARK: - Discovery

    public func feed(_ query: FeedQuery, cursor: String?, limit: Int) async throws -> Page<Wallpaper> {
        try await simulateLatency()
        if query.tab.requiresLogin { try requireAuth() }
        let following = withState { $0.following }
        var items = withState { $0.wallpapers }.filter { $0.status == .approved }
        if let category = query.category { items = items.filter { $0.category?.slug == category } }
        if let tag = query.tag { items = items.filter { $0.tags.contains(tag) } }
        if let kind = query.kind { items = items.filter { $0.kind == kind } }
        if let access = query.access { items = items.filter { $0.access == access } }
        switch query.tab {
        case .recommended:
            items.sort { score($0) > score($1) }
        case .latest:
            items.sort { $0.createdAt > $1.createdAt }
        case .popular:
            items.sort { $0.stats.likes > $1.stats.likes }
        case .following:
            items = items.filter { following.contains($0.creator.id) }.sorted { $0.createdAt > $1.createdAt }
        }
        return Self.paginate(decorated(items), cursor: cursor, limit: min(max(limit, 1), 50))
    }

    private func score(_ wallpaper: Wallpaper) -> Int {
        // Stable pseudo-random mix of popularity and freshness.
        let hash = wallpaper.id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return wallpaper.stats.likes * 2 + wallpaper.stats.downloads / 10 + hash % 300
    }

    public func search(text: String, kind: WallpaperKind?, cursor: String?, limit: Int) async throws -> Page<Wallpaper> {
        try await simulateLatency()
        let needle = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var items = withState { $0.wallpapers }.filter { $0.status == .approved }
        if !needle.isEmpty {
            items = items.filter { wallpaper in
                wallpaper.title.lowercased().contains(needle)
                    || wallpaper.description.lowercased().contains(needle)
                    || wallpaper.tags.contains { $0.lowercased().contains(needle) }
                    || wallpaper.creator.displayName.lowercased().contains(needle)
            }
        }
        if let kind { items = items.filter { $0.kind == kind } }
        return Self.paginate(decorated(items), cursor: cursor, limit: limit)
    }

    public func searchUsers(text: String, cursor: String?) async throws -> Page<UserProfile> {
        try await simulateLatency()
        let needle = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let ids = withState { $0.creators.map(\.id) }
        let profiles = ids.compactMap { profile(for: $0) }.filter {
            needle.isEmpty || $0.displayName.lowercased().contains(needle)
        }
        return Self.paginate(profiles, cursor: cursor, limit: 20)
    }

    public func categories() async throws -> [WallpaperCategory] {
        try await simulateLatency()
        return MockData.categories
    }

    public func popularTags(limit: Int) async throws -> [PopularTag] {
        try await simulateLatency()
        var counts: [String: Int] = [:]
        for wallpaper in withState({ $0.wallpapers }) {
            for tag in wallpaper.tags { counts[tag, default: 0] += 1 }
        }
        let sorted = counts.map { PopularTag(name: $0.key, count: $0.value) }
            .sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }
        return Array(sorted.prefix(max(limit, 0)))
    }

    // MARK: - Wallpapers

    public func wallpaper(id: String) async throws -> Wallpaper {
        try await simulateLatency()
        return try findWallpaper(id)
    }

    public func related(id: String, cursor: String?) async throws -> Page<Wallpaper> {
        try await simulateLatency()
        let base = try findWallpaper(id)
        let items = withState { $0.wallpapers }.filter {
            $0.id != id && ($0.category?.id == base.category?.id || !Set($0.tags).isDisjoint(with: base.tags))
        }
        return Self.paginate(decorated(items), cursor: cursor, limit: 12)
    }

    public func download(id: String, platform: DownloadPlatform) async throws -> DownloadResponse {
        try await simulateLatency()
        let wallpaper = try findWallpaper(id)
        if wallpaper.access != .free && !isAuthenticated {
            throw APIError.unauthorized()
        }
        guard wallpaper.viewer.entitled else {
            throw APIError.http(status: 402, code: APIErrorCode.paymentRequired, message: "payment required")
        }
        withState { state in
            state.downloaded.removeAll { $0 == id }
            state.downloaded.insert(id, at: 0)
        }
        let seed = Self.seed(from: wallpaper.thumbnailUrl) ?? 1
        var assets: [Asset] = []
        if wallpaper.thumbnailUrl.hasPrefix("file:") {
            // Something the demo user uploaded in this session.
            let original = withState { $0.uploadedFiles["\(id)/original"] ?? $0.uploadedFiles["\(id)/video"] }
            if let original {
                let role: AssetRole = wallpaper.kind == .live ? .video : .original
                assets.append(Asset(role: role, url: original.absoluteString, contentType: wallpaper.kind == .live ? "video/mp4" : "image/jpeg", width: wallpaper.width, height: wallpaper.height))
            }
        } else if wallpaper.kind == .live {
            let videoWidth = wallpaper.isLandscape ? 1280 : 720
            let videoHeight = wallpaper.isLandscape ? 720 : 1280
            assets.append(Asset(role: .video, url: MockMedia.videoURL(seed: seed, width: videoWidth, height: videoHeight), contentType: "video/mp4", width: videoWidth, height: videoHeight, durationMs: 3000))
            assets.append(Asset(role: .preview, url: MockMedia.imageURL(seed: seed, width: videoWidth, height: videoHeight), contentType: "image/jpeg", width: videoWidth, height: videoHeight))
        } else {
            assets.append(Asset(role: .original, url: MockMedia.imageURL(seed: seed, width: wallpaper.width, height: wallpaper.height), contentType: "image/jpeg", width: wallpaper.width, height: wallpaper.height))
        }
        return DownloadResponse(assets: assets, expiresAt: Date().addingTimeInterval(600))
    }

    static func seed(from mockURL: String) -> Int? {
        guard let url = URL(string: mockURL) else { return nil }
        return MockMedia.parse(url)?.seed
    }

    public func setLiked(_ liked: Bool, wallpaperId: String) async throws -> LikeResponse {
        try await simulateLatency()
        try requireAuth()
        _ = try findWallpaper(wallpaperId)
        withState { state in
            if liked { state.liked.insert(wallpaperId) } else { state.liked.remove(wallpaperId) }
        }
        let updated = try findWallpaper(wallpaperId)
        return LikeResponse(liked: updated.viewer.liked, likes: updated.stats.likes)
    }

    public func setFavorited(_ favorited: Bool, wallpaperId: String) async throws -> FavoriteResponse {
        try await simulateLatency()
        try requireAuth()
        _ = try findWallpaper(wallpaperId)
        withState { state in
            if favorited { state.favorited.insert(wallpaperId) } else { state.favorited.remove(wallpaperId) }
        }
        let updated = try findWallpaper(wallpaperId)
        return FavoriteResponse(favorited: updated.viewer.favorited, favorites: updated.stats.favorites)
    }

    public func comments(wallpaperId: String, cursor: String?) async throws -> Page<Comment> {
        try await simulateLatency()
        let signedIn = isAuthenticated
        let comments = withState { state -> [Comment] in
            let meID = state.me.id
            return (state.comments[wallpaperId] ?? [])
                .sorted { $0.createdAt > $1.createdAt }
                .map { comment in
                    var copy = comment
                    copy.canDelete = signedIn && comment.user.id == meID
                    return copy
                }
        }
        return Self.paginate(comments, cursor: cursor, limit: 20)
    }

    public func postComment(wallpaperId: String, body: String, parentId: String?) async throws -> Comment {
        try await simulateLatency()
        try requireAuth()
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...500).contains(trimmed.count) else {
            throw APIError.http(status: 400, code: APIErrorCode.badRequest, message: "评论需为 1–500 个字符")
        }
        _ = try findWallpaper(wallpaperId)
        return withState { state in
            let comment = Comment(id: UUID().uuidString.lowercased(), wallpaperId: wallpaperId, parentId: parentId, body: trimmed, user: state.me.summary, createdAt: Date(), canDelete: true)
            state.comments[wallpaperId, default: []].append(comment)
            return comment
        }
    }

    public func deleteComment(id: String) async throws {
        try await simulateLatency()
        try requireAuth()
        withState { state in
            let meID = state.me.id
            let keys = Array(state.comments.keys)
            for key in keys {
                state.comments[key]?.removeAll { $0.id == id && $0.user.id == meID }
            }
        }
    }

    public func report(_ target: ReportTarget, id: String, reason: String) async throws {
        try await simulateLatency()
        try requireAuth()
    }

    // MARK: - Publishing

    public func createUpload(_ request: UploadRequest) async throws -> UploadTicket {
        try await simulateLatency()
        try requireAuth()
        let isVideo = request.contentType.hasPrefix("video/")
        let limit: Int64 = isVideo ? 300 * 1024 * 1024 : 50 * 1024 * 1024
        guard request.sizeBytes <= limit else {
            throw APIError.http(status: 400, code: APIErrorCode.badRequest, message: isVideo ? "视频不能超过 300 MB" : "图片不能超过 50 MB")
        }
        let key = "uploads/\(UUID().uuidString.lowercased())/\(request.filename)"
        return UploadTicket(key: key, uploadUrl: "mock://upload/\(key)", method: "PUT", headers: ["Content-Type": request.contentType], expiresAt: Date().addingTimeInterval(900))
    }

    public func upload(fileAt fileURL: URL, using ticket: UploadTicket, progress: @escaping @Sendable (Double) -> Void) async throws {
        try requireAuth()
        for step in 1...10 {
            if latencyNanoseconds > 0 {
                try await Task.sleep(nanoseconds: latencyNanoseconds / 5)
            }
            progress(Double(step) / 10)
        }
        try FileManager.default.createDirectory(at: uploadDirectory, withIntermediateDirectories: true)
        let ext = fileURL.pathExtension.isEmpty ? "bin" : fileURL.pathExtension
        let stored = uploadDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
        try FileManager.default.copyItem(at: fileURL, to: stored)
        withState { $0.uploadedFiles[ticket.key] = stored }
    }

    public func createWallpaper(_ request: CreateWallpaperRequest) async throws -> Wallpaper {
        try await simulateLatency()
        try requireAuth()
        let title = request.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            throw APIError.http(status: 400, code: APIErrorCode.badRequest, message: "请填写标题")
        }
        guard let thumbnail = request.assets.first(where: { $0.role == .thumbnail }) else {
            throw APIError.http(status: 400, code: APIErrorCode.badRequest, message: "缺少缩略图")
        }
        let mainRole: AssetRole = request.kind == .live ? .video : .original
        guard let main = request.assets.first(where: { $0.role == mainRole }) else {
            throw APIError.http(status: 400, code: APIErrorCode.badRequest, message: "缺少原始文件")
        }
        let id = UUID().uuidString.lowercased()
        return withState { state in
            let thumbnailURL = state.uploadedFiles[thumbnail.key]?.absoluteString ?? ""
            if let mainFile = state.uploadedFiles[main.key] {
                state.uploadedFiles["\(id)/\(mainRole.rawValue)"] = mainFile
            }
            var price: Price?
            if request.access == .paid, let tier = MockData.tierProducts.first(where: { $0.id == request.priceTier }) {
                price = Price(tier: tier.id, amountCents: tier.amountCents, currency: tier.currency, appleProductId: tier.appleProductId, googleProductId: tier.googleProductId)
            }
            let wallpaper = Wallpaper(
                id: id,
                title: title,
                description: request.description,
                kind: request.kind,
                status: .pending,
                access: request.access,
                price: price,
                width: main.width ?? 0,
                height: main.height ?? 0,
                durationMs: main.durationMs,
                thumbnailUrl: thumbnailURL,
                previewUrl: thumbnailURL,
                previewVideoUrl: request.kind == .live ? state.uploadedFiles[main.key]?.absoluteString : nil,
                category: MockData.categories.first { $0.id == request.categoryId },
                tags: request.tags,
                creator: state.me.summary,
                createdAt: Date()
            )
            state.uploads.insert(wallpaper, at: 0)
            return wallpaper
        }
    }

    public func deleteWallpaper(id: String) async throws {
        try await simulateLatency()
        try requireAuth()
        withState { $0.uploads.removeAll { $0.id == id } }
    }

    // MARK: - Social

    public func user(id: String) async throws -> UserProfile {
        try await simulateLatency()
        guard let found = profile(for: id) else {
            throw APIError.http(status: 404, code: APIErrorCode.notFound, message: "user not found")
        }
        return found
    }

    public func userWallpapers(id: String, cursor: String?) async throws -> Page<Wallpaper> {
        try await simulateLatency()
        let items = withState { $0.wallpapers }.filter { $0.creator.id == id && $0.status == .approved }
        return Self.paginate(decorated(items), cursor: cursor, limit: 20)
    }

    public func follows(_ relation: FollowRelation, userId: String, cursor: String?) async throws -> Page<UserProfile> {
        try await simulateLatency()
        let ids: [String] = withState { state in
            switch relation {
            case .following: return userId == state.me.id ? Array(state.following).sorted() : []
            case .followers: return state.following.contains(userId) ? [state.me.id] : []
            }
        }
        return Self.paginate(ids.compactMap { profile(for: $0) }, cursor: cursor, limit: 20)
    }

    public func setFollowing(_ following: Bool, userId: String) async throws -> FollowResponse {
        try await simulateLatency()
        try requireAuth()
        guard profile(for: userId) != nil else {
            throw APIError.http(status: 404, code: APIErrorCode.notFound, message: "user not found")
        }
        withState { state in
            if following { state.following.insert(userId) } else { state.following.remove(userId) }
        }
        let updated = profile(for: userId)
        return FollowResponse(following: updated?.viewer.following ?? following, followers: updated?.stats.followers ?? 0)
    }

    // MARK: - Store

    public func storeProducts() async throws -> StoreProducts {
        try await simulateLatency()
        return StoreProducts(memberships: MockData.membershipProducts, tiers: MockData.tierProducts, mockEnabled: true)
    }

    public func submitApplePurchase(signedTransaction: String, wallpaperId: String?) async throws -> PurchaseResult {
        throw APIError.http(status: 400, code: APIErrorCode.badRequest, message: "演示模式不支持 App Store 购买")
    }

    public func submitMockPurchase(productId: String, wallpaperId: String?) async throws -> PurchaseResult {
        try await simulateLatency()
        try requireAuth()
        if let membership = MockData.membershipProducts.first(where: { $0.appleProductId == productId || $0.id == productId }) {
            return withState { state in
                let days: Double = membership.period.uppercased() == "P1Y" ? 365 : 30
                let base = max(state.me.membership.expiresAt ?? Date(), Date())
                let expires = base.addingTimeInterval(86_400 * days)
                state.me.membership = Membership(active: true, expiresAt: expires, productId: membership.id)
                let purchase = Purchase(id: UUID().uuidString.lowercased(), store: .mock, productId: membership.appleProductId, wallpaperId: nil, kind: .membership, amountCents: membership.amountCents, currency: membership.currency, status: .active, purchasedAt: Date(), expiresAt: expires)
                state.purchases.append(purchase)
                return PurchaseResult(purchase: purchase, me: state.me)
            }
        }
        guard let tier = MockData.tierProducts.first(where: { $0.appleProductId == productId || $0.id == productId }) else {
            throw APIError.http(status: 400, code: APIErrorCode.badRequest, message: "unknown product")
        }
        guard let wallpaperId else {
            throw APIError.http(status: 400, code: APIErrorCode.badRequest, message: "wallpaper_id is required for tier purchases")
        }
        _ = try findWallpaper(wallpaperId)
        return withState { state in
            state.owned.insert(wallpaperId)
            let purchase = Purchase(id: UUID().uuidString.lowercased(), store: .mock, productId: tier.appleProductId, wallpaperId: wallpaperId, kind: .wallpaper, amountCents: tier.amountCents, currency: tier.currency, status: .active, purchasedAt: Date())
            state.purchases.append(purchase)
            return PurchaseResult(purchase: purchase, me: state.me)
        }
    }

    // MARK: - Creator

    public func earnings(cursor: String?) async throws -> Earnings {
        try await simulateLatency()
        try requireAuth()
        let wallpapers = withState { $0.wallpapers }
        let entries: [LedgerEntry] = (0..<8).map { index in
            let isSale = index % 3 != 2
            let gross = isSale ? 600 : 2400
            let storeFee = gross * 15 / 100
            let platformFee = (gross - storeFee) * 30 / 100
            return LedgerEntry(
                id: MockData.uuid(500 + index),
                source: isSale ? "sale" : "membership_pool",
                wallpaperId: isSale ? wallpapers[index % wallpapers.count].id : nil,
                grossCents: gross,
                storeFeeCents: storeFee,
                platformFeeCents: platformFee,
                creatorCents: gross - storeFee - platformFee,
                status: index < 3 ? "pending" : "paid",
                createdAt: MockData.referenceDate.addingTimeInterval(-Double(index) * 86_400 * 4)
            )
        }
        let pending = entries.filter { !$0.isPaid }.reduce(0) { $0 + $1.creatorCents }
        let paid = entries.filter(\.isPaid).reduce(0) { $0 + $1.creatorCents }
        return Earnings(currency: "CNY", pendingCents: pending, paidCents: paid, entries: Self.paginate(entries, cursor: cursor, limit: 20))
    }

    // MARK: - Health

    public func healthCheck() async throws {}
}
