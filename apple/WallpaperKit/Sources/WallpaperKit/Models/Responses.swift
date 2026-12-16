import Foundation

/// Cursor page: `{"items": [...], "next_cursor": "opaque-or-null"}`.
public struct Page<Item: Codable>: Codable {
    public var items: [Item]
    public var nextCursor: String?

    public init(items: [Item], nextCursor: String?) {
        self.items = items
        self.nextCursor = nextCursor
    }

    enum CodingKeys: String, CodingKey {
        case items, nextCursor
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([Item].self, forKey: .items) ?? []
        nextCursor = c.optional(String.self, .nextCursor).flatMap { $0.isEmpty ? nil : $0 }
    }

    public static var empty: Page<Item> { Page(items: [], nextCursor: nil) }
}

extension Page: Sendable where Item: Sendable {}
extension Page: Equatable where Item: Equatable {}

/// Non-paged list: `{"items": [...]}`.
public struct ItemsResponse<Item: Codable>: Codable {
    public var items: [Item]

    public init(items: [Item]) {
        self.items = items
    }
}

extension ItemsResponse: Sendable where Item: Sendable {}

public struct Comment: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public var wallpaperId: String
    public var parentId: String?
    public var body: String
    public var user: UserSummary
    public var createdAt: Date
    public var canDelete: Bool

    public init(id: String, wallpaperId: String, parentId: String? = nil, body: String, user: UserSummary, createdAt: Date = Date(), canDelete: Bool = false) {
        self.id = id
        self.wallpaperId = wallpaperId
        self.parentId = parentId
        self.body = body
        self.user = user
        self.createdAt = createdAt
        self.canDelete = canDelete
    }

    enum CodingKeys: String, CodingKey {
        case id, wallpaperId, parentId, body, user, createdAt, canDelete
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        wallpaperId = c.lenient(String.self, .wallpaperId, default: "")
        parentId = c.optional(String.self, .parentId)
        body = c.lenient(String.self, .body, default: "")
        user = c.lenient(UserSummary.self, .user, default: UserSummary(id: "", displayName: ""))
        createdAt = c.lenient(Date.self, .createdAt, default: Date(timeIntervalSince1970: 0))
        canDelete = c.lenient(Bool.self, .canDelete, default: false)
    }
}

public struct Purchase: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public var store: PurchaseStore
    public var productId: String
    public var wallpaperId: String?
    public var kind: PurchaseKind
    public var amountCents: Int
    public var currency: String
    public var status: PurchaseStatus
    public var purchasedAt: Date
    public var expiresAt: Date?

    public init(id: String, store: PurchaseStore, productId: String, wallpaperId: String?, kind: PurchaseKind, amountCents: Int, currency: String = "CNY", status: PurchaseStatus = .active, purchasedAt: Date = Date(), expiresAt: Date? = nil) {
        self.id = id
        self.store = store
        self.productId = productId
        self.wallpaperId = wallpaperId
        self.kind = kind
        self.amountCents = amountCents
        self.currency = currency
        self.status = status
        self.purchasedAt = purchasedAt
        self.expiresAt = expiresAt
    }

    enum CodingKeys: String, CodingKey {
        case id, store, productId, wallpaperId, kind, amountCents, currency, status, purchasedAt, expiresAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        store = c.lenient(PurchaseStore.self, .store, default: .other)
        productId = c.lenient(String.self, .productId, default: "")
        wallpaperId = c.optional(String.self, .wallpaperId)
        kind = c.lenient(PurchaseKind.self, .kind, default: .wallpaper)
        amountCents = c.lenient(Int.self, .amountCents, default: 0)
        currency = c.lenient(String.self, .currency, default: "CNY")
        status = c.lenient(PurchaseStatus.self, .status, default: .unknown)
        purchasedAt = c.lenient(Date.self, .purchasedAt, default: Date(timeIntervalSince1970: 0))
        expiresAt = c.optional(Date.self, .expiresAt)
    }
}

/// A downloadable file, only returned by `POST /v1/wallpapers/{id}/download`.
public struct Asset: Codable, Hashable, Sendable {
    public var role: AssetRole
    public var url: String
    public var contentType: String
    public var width: Int?
    public var height: Int?
    public var sizeBytes: Int64?
    public var durationMs: Int?

    public init(role: AssetRole, url: String, contentType: String, width: Int? = nil, height: Int? = nil, sizeBytes: Int64? = nil, durationMs: Int? = nil) {
        self.role = role
        self.url = url
        self.contentType = contentType
        self.width = width
        self.height = height
        self.sizeBytes = sizeBytes
        self.durationMs = durationMs
    }

    enum CodingKeys: String, CodingKey {
        case role, url, contentType, width, height, sizeBytes, durationMs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = c.lenient(AssetRole.self, .role, default: .other)
        url = try c.decode(String.self, forKey: .url)
        contentType = c.lenient(String.self, .contentType, default: "application/octet-stream")
        width = c.optional(Int.self, .width)
        height = c.optional(Int.self, .height)
        sizeBytes = c.optional(Int64.self, .sizeBytes)
        durationMs = c.optional(Int.self, .durationMs)
    }
}

public struct DownloadResponse: Codable, Hashable, Sendable {
    public var assets: [Asset]
    public var expiresAt: Date?

    public init(assets: [Asset], expiresAt: Date? = nil) {
        self.assets = assets
        self.expiresAt = expiresAt
    }
}

public struct AuthResponse: Codable, Hashable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresIn: Int
    public var user: Me

    public init(accessToken: String, refreshToken: String, expiresIn: Int, user: Me) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresIn = expiresIn
        self.user = user
    }
}

public struct SendCodeResponse: Codable, Hashable, Sendable {
    public var sent: Bool
    public var retryAfter: Int

    public init(sent: Bool, retryAfter: Int) {
        self.sent = sent
        self.retryAfter = retryAfter
    }

    enum CodingKeys: String, CodingKey {
        case sent, retryAfter
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sent = c.lenient(Bool.self, .sent, default: true)
        retryAfter = c.lenient(Int.self, .retryAfter, default: 60)
    }
}

public struct LikeResponse: Codable, Hashable, Sendable {
    public var liked: Bool
    public var likes: Int

    public init(liked: Bool, likes: Int) {
        self.liked = liked
        self.likes = likes
    }
}

public struct FavoriteResponse: Codable, Hashable, Sendable {
    public var favorited: Bool
    public var favorites: Int

    public init(favorited: Bool, favorites: Int) {
        self.favorited = favorited
        self.favorites = favorites
    }
}

public struct FollowResponse: Codable, Hashable, Sendable {
    public var following: Bool
    public var followers: Int

    public init(following: Bool, followers: Int) {
        self.following = following
        self.followers = followers
    }
}

public struct PopularTag: Codable, Hashable, Identifiable, Sendable {
    public var name: String
    public var count: Int

    public var id: String { name }

    public init(name: String, count: Int) {
        self.name = name
        self.count = count
    }
}

public struct HealthResponse: Codable, Hashable, Sendable {
    public var status: String
}

// MARK: - Store

public struct MembershipProduct: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    /// ISO 8601 duration, e.g. `P1M`, `P1Y`.
    public var period: String
    public var appleProductId: String
    public var googleProductId: String?
    public var amountCents: Int
    public var currency: String

    public init(id: String, period: String, appleProductId: String, googleProductId: String? = nil, amountCents: Int, currency: String = "CNY") {
        self.id = id
        self.period = period
        self.appleProductId = appleProductId
        self.googleProductId = googleProductId
        self.amountCents = amountCents
        self.currency = currency
    }

    public var periodTitle: String {
        switch period.uppercased() {
        case "P1W": return String(localized: "周会员")
        case "P1M": return String(localized: "月度会员")
        case "P3M": return String(localized: "季度会员")
        case "P6M": return String(localized: "半年会员")
        case "P1Y": return String(localized: "年度会员")
        default: return String(localized: "会员")
        }
    }
}

public struct TierProduct: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var appleProductId: String
    public var googleProductId: String?
    public var amountCents: Int
    public var currency: String

    public init(id: String, appleProductId: String, googleProductId: String? = nil, amountCents: Int, currency: String = "CNY") {
        self.id = id
        self.appleProductId = appleProductId
        self.googleProductId = googleProductId
        self.amountCents = amountCents
        self.currency = currency
    }
}

public struct StoreProducts: Codable, Hashable, Sendable {
    public var memberships: [MembershipProduct]
    public var tiers: [TierProduct]
    public var mockEnabled: Bool

    public init(memberships: [MembershipProduct], tiers: [TierProduct], mockEnabled: Bool) {
        self.memberships = memberships
        self.tiers = tiers
        self.mockEnabled = mockEnabled
    }

    enum CodingKeys: String, CodingKey {
        case memberships, tiers, mockEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        memberships = c.lenient([MembershipProduct].self, .memberships, default: [])
        tiers = c.lenient([TierProduct].self, .tiers, default: [])
        mockEnabled = c.lenient(Bool.self, .mockEnabled, default: false)
    }

    public var allAppleProductIds: [String] {
        memberships.map(\.appleProductId) + tiers.map(\.appleProductId)
    }
}

/// `POST /v1/purchases/{apple,google,mock}` result.
public struct PurchaseResult: Codable, Hashable, Sendable {
    public var purchase: Purchase
    public var me: Me

    public init(purchase: Purchase, me: Me) {
        self.purchase = purchase
        self.me = me
    }
}

// MARK: - Creator earnings

public struct LedgerEntry: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    /// `sale` or `membership_pool`.
    public var source: String
    public var wallpaperId: String?
    public var grossCents: Int
    public var storeFeeCents: Int
    public var platformFeeCents: Int
    public var creatorCents: Int
    /// `pending` or `paid`.
    public var status: String
    public var createdAt: Date

    public init(id: String, source: String, wallpaperId: String?, grossCents: Int, storeFeeCents: Int, platformFeeCents: Int, creatorCents: Int, status: String, createdAt: Date) {
        self.id = id
        self.source = source
        self.wallpaperId = wallpaperId
        self.grossCents = grossCents
        self.storeFeeCents = storeFeeCents
        self.platformFeeCents = platformFeeCents
        self.creatorCents = creatorCents
        self.status = status
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, source, wallpaperId, grossCents, storeFeeCents, platformFeeCents, creatorCents, status, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        source = c.lenient(String.self, .source, default: "sale")
        wallpaperId = c.optional(String.self, .wallpaperId)
        grossCents = c.lenient(Int.self, .grossCents, default: 0)
        storeFeeCents = c.lenient(Int.self, .storeFeeCents, default: 0)
        platformFeeCents = c.lenient(Int.self, .platformFeeCents, default: 0)
        creatorCents = c.lenient(Int.self, .creatorCents, default: 0)
        status = c.lenient(String.self, .status, default: "pending")
        createdAt = c.lenient(Date.self, .createdAt, default: Date(timeIntervalSince1970: 0))
    }

    public var sourceTitle: String {
        source == "membership_pool" ? String(localized: "会员分成") : String(localized: "单张售出")
    }

    public var isPaid: Bool { status == "paid" }
}

public struct Earnings: Codable, Sendable {
    public var currency: String
    public var pendingCents: Int
    public var paidCents: Int
    public var entries: Page<LedgerEntry>

    public init(currency: String, pendingCents: Int, paidCents: Int, entries: Page<LedgerEntry>) {
        self.currency = currency
        self.pendingCents = pendingCents
        self.paidCents = paidCents
        self.entries = entries
    }

    enum CodingKeys: String, CodingKey {
        case currency, pendingCents, paidCents, entries
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        currency = c.lenient(String.self, .currency, default: "CNY")
        pendingCents = c.lenient(Int.self, .pendingCents, default: 0)
        paidCents = c.lenient(Int.self, .paidCents, default: 0)
        entries = c.lenient(Page<LedgerEntry>.self, .entries, default: .empty)
    }
}

// MARK: - Publishing

public struct UploadRequest: Codable, Hashable, Sendable {
    public var filename: String
    public var contentType: String
    public var sizeBytes: Int64
    public var role: AssetRole

    public init(filename: String, contentType: String, sizeBytes: Int64, role: AssetRole) {
        self.filename = filename
        self.contentType = contentType
        self.sizeBytes = sizeBytes
        self.role = role
    }
}

public struct UploadTicket: Codable, Hashable, Sendable {
    public var key: String
    public var uploadUrl: String
    public var method: String
    public var headers: [String: String]
    public var expiresAt: Date?

    public init(key: String, uploadUrl: String, method: String = "PUT", headers: [String: String] = [:], expiresAt: Date? = nil) {
        self.key = key
        self.uploadUrl = uploadUrl
        self.method = method
        self.headers = headers
        self.expiresAt = expiresAt
    }

    enum CodingKeys: String, CodingKey {
        case key, uploadUrl, method, headers, expiresAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        uploadUrl = try c.decode(String.self, forKey: .uploadUrl)
        method = c.lenient(String.self, .method, default: "PUT")
        headers = c.lenient([String: String].self, .headers, default: [:])
        expiresAt = c.optional(Date.self, .expiresAt)
    }
}

public struct AssetInput: Codable, Hashable, Sendable {
    public var role: AssetRole
    public var key: String
    public var contentType: String
    public var width: Int?
    public var height: Int?
    public var sizeBytes: Int64
    public var durationMs: Int?

    public init(role: AssetRole, key: String, contentType: String, width: Int?, height: Int?, sizeBytes: Int64, durationMs: Int? = nil) {
        self.role = role
        self.key = key
        self.contentType = contentType
        self.width = width
        self.height = height
        self.sizeBytes = sizeBytes
        self.durationMs = durationMs
    }
}

public struct CreateWallpaperRequest: Codable, Hashable, Sendable {
    public var title: String
    public var description: String
    public var kind: WallpaperKind
    public var categoryId: String?
    public var tags: [String]
    public var access: AccessLevel
    public var priceTier: String?
    public var assets: [AssetInput]

    public init(title: String, description: String, kind: WallpaperKind, categoryId: String?, tags: [String], access: AccessLevel, priceTier: String?, assets: [AssetInput]) {
        self.title = title
        self.description = description
        self.kind = kind
        self.categoryId = categoryId
        self.tags = tags
        self.access = access
        self.priceTier = priceTier
        self.assets = assets
    }
}

// MARK: - Errors

/// `{"error": {"code": "snake_case_code", "message": "human readable"}}`
public struct ErrorEnvelope: Codable, Hashable, Sendable {
    public struct Body: Codable, Hashable, Sendable {
        public var code: String
        public var message: String
    }

    public var error: Body
}

// MARK: - Feed query

public struct FeedQuery: Hashable, Sendable {
    public var tab: FeedTab
    public var category: String?
    public var tag: String?
    public var kind: WallpaperKind?
    public var access: AccessLevel?

    public init(tab: FeedTab = .recommended, category: String? = nil, tag: String? = nil, kind: WallpaperKind? = nil, access: AccessLevel? = nil) {
        self.tab = tab
        self.category = category
        self.tag = tag
        self.kind = kind
        self.access = access
    }
}
