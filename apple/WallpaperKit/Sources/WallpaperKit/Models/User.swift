import Foundation

public struct UserSummary: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public var displayName: String
    public var avatarUrl: String?

    public init(id: String, displayName: String, avatarUrl: String? = nil) {
        self.id = id
        self.displayName = displayName
        self.avatarUrl = avatarUrl
    }

    enum CodingKeys: String, CodingKey {
        case id, displayName, avatarUrl
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        displayName = c.lenient(String.self, .displayName, default: "")
        avatarUrl = c.optional(String.self, .avatarUrl)
    }
}

public struct UserStats: Codable, Hashable, Sendable {
    public var followers: Int
    public var following: Int
    public var wallpapers: Int
    public var likesReceived: Int

    public init(followers: Int = 0, following: Int = 0, wallpapers: Int = 0, likesReceived: Int = 0) {
        self.followers = followers
        self.following = following
        self.wallpapers = wallpapers
        self.likesReceived = likesReceived
    }

    enum CodingKeys: String, CodingKey {
        case followers, following, wallpapers, likesReceived
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        followers = c.lenient(Int.self, .followers, default: 0)
        following = c.lenient(Int.self, .following, default: 0)
        wallpapers = c.lenient(Int.self, .wallpapers, default: 0)
        likesReceived = c.lenient(Int.self, .likesReceived, default: 0)
    }
}

public struct ProfileViewer: Codable, Hashable, Sendable {
    public var following: Bool
    public var isSelf: Bool

    public init(following: Bool = false, isSelf: Bool = false) {
        self.following = following
        self.isSelf = isSelf
    }

    enum CodingKeys: String, CodingKey {
        case following, isSelf
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        following = c.lenient(Bool.self, .following, default: false)
        isSelf = c.lenient(Bool.self, .isSelf, default: false)
    }
}

public struct UserProfile: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public var displayName: String
    public var avatarUrl: String?
    public var bio: String
    public var stats: UserStats
    public var viewer: ProfileViewer
    public var createdAt: Date

    public init(
        id: String,
        displayName: String,
        avatarUrl: String? = nil,
        bio: String = "",
        stats: UserStats = UserStats(),
        viewer: ProfileViewer = ProfileViewer(),
        createdAt: Date = Date()
    ) {
        self.id = id
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.bio = bio
        self.stats = stats
        self.viewer = viewer
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, displayName, avatarUrl, bio, stats, viewer, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        displayName = c.lenient(String.self, .displayName, default: "")
        avatarUrl = c.optional(String.self, .avatarUrl)
        bio = c.lenient(String.self, .bio, default: "")
        stats = c.lenient(UserStats.self, .stats, default: UserStats())
        viewer = c.lenient(ProfileViewer.self, .viewer, default: ProfileViewer())
        createdAt = c.lenient(Date.self, .createdAt, default: Date(timeIntervalSince1970: 0))
    }

    public var summary: UserSummary {
        UserSummary(id: id, displayName: displayName, avatarUrl: avatarUrl)
    }
}

public struct Membership: Codable, Hashable, Sendable {
    public var active: Bool
    public var expiresAt: Date?
    public var productId: String?

    public init(active: Bool = false, expiresAt: Date? = nil, productId: String? = nil) {
        self.active = active
        self.expiresAt = expiresAt
        self.productId = productId
    }

    enum CodingKeys: String, CodingKey {
        case active, expiresAt, productId
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        active = c.lenient(Bool.self, .active, default: false)
        expiresAt = c.optional(Date.self, .expiresAt)
        productId = c.optional(String.self, .productId)
    }
}

/// The signed-in user (`GET /v1/me`).
public struct Me: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public var displayName: String
    public var avatarUrl: String?
    public var bio: String
    public var email: String?
    public var phone: String?
    public var hasApple: Bool
    public var role: UserRole
    public var membership: Membership
    public var createdAt: Date

    public init(
        id: String,
        displayName: String,
        avatarUrl: String? = nil,
        bio: String = "",
        email: String? = nil,
        phone: String? = nil,
        hasApple: Bool = false,
        role: UserRole = .user,
        membership: Membership = Membership(),
        createdAt: Date = Date()
    ) {
        self.id = id
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.bio = bio
        self.email = email
        self.phone = phone
        self.hasApple = hasApple
        self.role = role
        self.membership = membership
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, displayName, avatarUrl, bio, email, phone, hasApple, role, membership, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        displayName = c.lenient(String.self, .displayName, default: "")
        avatarUrl = c.optional(String.self, .avatarUrl)
        bio = c.lenient(String.self, .bio, default: "")
        email = c.optional(String.self, .email)
        phone = c.optional(String.self, .phone)
        hasApple = c.lenient(Bool.self, .hasApple, default: false)
        role = c.lenient(UserRole.self, .role, default: .user)
        membership = c.lenient(Membership.self, .membership, default: Membership())
        createdAt = c.lenient(Date.self, .createdAt, default: Date(timeIntervalSince1970: 0))
    }

    public var isAdmin: Bool { role == .admin }

    /// Membership is active and, if an expiry is known, not yet expired.
    public var isMember: Bool {
        guard membership.active else { return false }
        if let expiresAt = membership.expiresAt { return expiresAt > Date() }
        return true
    }

    public var summary: UserSummary {
        UserSummary(id: id, displayName: displayName, avatarUrl: avatarUrl)
    }
}

/// `PATCH /v1/me` body. `nil` fields are omitted.
public struct MePatch: Encodable, Sendable {
    public var displayName: String?
    public var bio: String?
    public var avatarKey: String?

    public init(displayName: String? = nil, bio: String? = nil, avatarKey: String? = nil) {
        self.displayName = displayName
        self.bio = bio
        self.avatarKey = avatarKey
    }
}
