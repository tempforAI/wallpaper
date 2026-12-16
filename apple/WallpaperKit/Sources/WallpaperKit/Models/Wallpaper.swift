import Foundation

public struct WallpaperCategory: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public var slug: String
    public var name: String
    public var coverUrl: String?

    public init(id: String, slug: String, name: String, coverUrl: String? = nil) {
        self.id = id
        self.slug = slug
        self.name = name
        self.coverUrl = coverUrl
    }

    enum CodingKeys: String, CodingKey {
        case id, slug, name, coverUrl
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        slug = c.lenient(String.self, .slug, default: "")
        name = c.lenient(String.self, .name, default: "")
        coverUrl = c.optional(String.self, .coverUrl)
    }
}

public struct Price: Codable, Hashable, Sendable {
    public var tier: String
    public var amountCents: Int
    public var currency: String
    public var appleProductId: String?
    public var googleProductId: String?

    public init(tier: String, amountCents: Int, currency: String = "CNY", appleProductId: String? = nil, googleProductId: String? = nil) {
        self.tier = tier
        self.amountCents = amountCents
        self.currency = currency
        self.appleProductId = appleProductId
        self.googleProductId = googleProductId
    }

    enum CodingKeys: String, CodingKey {
        case tier, amountCents, currency, appleProductId, googleProductId
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tier = c.lenient(String.self, .tier, default: "")
        amountCents = c.lenient(Int.self, .amountCents, default: 0)
        currency = c.lenient(String.self, .currency, default: "CNY")
        appleProductId = c.optional(String.self, .appleProductId)
        googleProductId = c.optional(String.self, .googleProductId)
    }
}

public struct WallpaperStats: Codable, Hashable, Sendable {
    public var likes: Int
    public var favorites: Int
    public var comments: Int
    public var downloads: Int

    public init(likes: Int = 0, favorites: Int = 0, comments: Int = 0, downloads: Int = 0) {
        self.likes = likes
        self.favorites = favorites
        self.comments = comments
        self.downloads = downloads
    }

    enum CodingKeys: String, CodingKey {
        case likes, favorites, comments, downloads
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        likes = c.lenient(Int.self, .likes, default: 0)
        favorites = c.lenient(Int.self, .favorites, default: 0)
        comments = c.lenient(Int.self, .comments, default: 0)
        downloads = c.lenient(Int.self, .downloads, default: 0)
    }
}

public struct WallpaperViewer: Codable, Hashable, Sendable {
    public var liked: Bool
    public var favorited: Bool
    public var owned: Bool
    public var entitled: Bool

    public init(liked: Bool = false, favorited: Bool = false, owned: Bool = false, entitled: Bool = false) {
        self.liked = liked
        self.favorited = favorited
        self.owned = owned
        self.entitled = entitled
    }

    enum CodingKeys: String, CodingKey {
        case liked, favorited, owned, entitled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        liked = c.lenient(Bool.self, .liked, default: false)
        favorited = c.lenient(Bool.self, .favorited, default: false)
        owned = c.lenient(Bool.self, .owned, default: false)
        entitled = c.lenient(Bool.self, .entitled, default: false)
    }
}

public struct Wallpaper: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public var title: String
    public var description: String
    public var kind: WallpaperKind
    public var status: WallpaperStatus
    public var rejectReason: String?
    public var access: AccessLevel
    public var price: Price?
    public var width: Int
    public var height: Int
    public var durationMs: Int?
    public var thumbnailUrl: String
    public var previewUrl: String
    public var previewVideoUrl: String?
    public var category: WallpaperCategory?
    public var tags: [String]
    public var creator: UserSummary
    public var stats: WallpaperStats
    public var viewer: WallpaperViewer
    public var createdAt: Date

    public init(
        id: String,
        title: String,
        description: String = "",
        kind: WallpaperKind = .still,
        status: WallpaperStatus = .approved,
        rejectReason: String? = nil,
        access: AccessLevel = .free,
        price: Price? = nil,
        width: Int,
        height: Int,
        durationMs: Int? = nil,
        thumbnailUrl: String,
        previewUrl: String,
        previewVideoUrl: String? = nil,
        category: WallpaperCategory? = nil,
        tags: [String] = [],
        creator: UserSummary,
        stats: WallpaperStats = WallpaperStats(),
        viewer: WallpaperViewer = WallpaperViewer(),
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.kind = kind
        self.status = status
        self.rejectReason = rejectReason
        self.access = access
        self.price = price
        self.width = width
        self.height = height
        self.durationMs = durationMs
        self.thumbnailUrl = thumbnailUrl
        self.previewUrl = previewUrl
        self.previewVideoUrl = previewVideoUrl
        self.category = category
        self.tags = tags
        self.creator = creator
        self.stats = stats
        self.viewer = viewer
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, title, description, kind, status, rejectReason, access, price, width, height, durationMs
        case thumbnailUrl, previewUrl, previewVideoUrl, category, tags, creator, stats, viewer, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = c.lenient(String.self, .title, default: "")
        description = c.lenient(String.self, .description, default: "")
        kind = c.lenient(WallpaperKind.self, .kind, default: .still)
        status = c.lenient(WallpaperStatus.self, .status, default: .approved)
        rejectReason = c.optional(String.self, .rejectReason)
        access = c.lenient(AccessLevel.self, .access, default: .paid)
        price = c.optional(Price.self, .price)
        width = c.lenient(Int.self, .width, default: 0)
        height = c.lenient(Int.self, .height, default: 0)
        durationMs = c.optional(Int.self, .durationMs)
        thumbnailUrl = c.lenient(String.self, .thumbnailUrl, default: "")
        previewUrl = c.lenient(String.self, .previewUrl, default: "")
        previewVideoUrl = c.optional(String.self, .previewVideoUrl)
        category = c.optional(WallpaperCategory.self, .category)
        tags = c.lenient([String].self, .tags, default: [])
        creator = c.lenient(UserSummary.self, .creator, default: UserSummary(id: "", displayName: ""))
        stats = c.lenient(WallpaperStats.self, .stats, default: WallpaperStats())
        viewer = c.lenient(WallpaperViewer.self, .viewer, default: WallpaperViewer())
        createdAt = c.lenient(Date.self, .createdAt, default: Date(timeIntervalSince1970: 0))
    }

    /// Width / height, clamped so extreme panoramas still lay out sensibly in grids.
    public var displayAspectRatio: Double {
        guard width > 0, height > 0 else { return 9.0 / 16.0 }
        return min(max(Double(width) / Double(height), 0.45), 2.0)
    }

    public var isLandscape: Bool { width > height }

    /// The best image to show for a large preview.
    public var previewImageUrl: String {
        previewUrl.isEmpty ? thumbnailUrl : previewUrl
    }

    public var resolutionText: String {
        guard width > 0, height > 0 else { return "" }
        return "\(width) × \(height)"
    }

    /// Whether the viewer needs to buy or subscribe before downloading.
    public var requiresPurchase: Bool { !viewer.entitled }
}
