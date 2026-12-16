import Foundation

// All enums decode leniently: an unknown raw value from a newer server
// falls back to a safe case instead of failing the whole response.

public enum WallpaperKind: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    /// A still image (`"static"` on the wire).
    case still = "static"
    /// A looping video: Mac video desktop, iOS Live Photo.
    case live = "live"
    /// A macOS time-of-day HEIC (`"dynamic"` on the wire).
    case dynamicHEIC = "dynamic"

    public var id: String { rawValue }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = WallpaperKind(rawValue: raw) ?? .still
    }

    public var title: String {
        switch self {
        case .still: return String(localized: "静态")
        case .live: return String(localized: "动态视频")
        case .dynamicHEIC: return String(localized: "昼夜动态")
        }
    }

    public var systemImage: String {
        switch self {
        case .still: return "photo"
        case .live: return "play.rectangle"
        case .dynamicHEIC: return "sun.max"
        }
    }
}

public enum WallpaperStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case pending, approved, rejected, removed

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = WallpaperStatus(rawValue: raw) ?? .pending
    }

    public var title: String {
        switch self {
        case .pending: return String(localized: "审核中")
        case .approved: return String(localized: "已上线")
        case .rejected: return String(localized: "未通过")
        case .removed: return String(localized: "已下架")
        }
    }
}

public enum AccessLevel: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case free, membership, paid

    public var id: String { rawValue }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        // Unknown access levels are treated as paid so nothing is assumed free.
        self = AccessLevel(rawValue: raw) ?? .paid
    }

    public var title: String {
        switch self {
        case .free: return String(localized: "免费")
        case .membership: return String(localized: "会员")
        case .paid: return String(localized: "付费")
        }
    }
}

public enum AssetRole: String, Codable, CaseIterable, Hashable, Sendable {
    case original
    case video
    case livePhotoImage = "live_photo_image"
    case livePhotoVideo = "live_photo_video"
    case preview
    case previewVideo = "preview_video"
    case thumbnail
    case avatar
    case other

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AssetRole(rawValue: raw) ?? .other
    }
}

public enum UserRole: String, Codable, Hashable, Sendable {
    case user, admin

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = UserRole(rawValue: raw) ?? .user
    }
}

public enum PurchaseStore: String, Codable, Hashable, Sendable {
    case apple, google, mock, other

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PurchaseStore(rawValue: raw) ?? .other
    }
}

public enum PurchaseKind: String, Codable, Hashable, Sendable {
    case wallpaper, membership

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PurchaseKind(rawValue: raw) ?? .wallpaper
    }
}

public enum PurchaseStatus: String, Codable, Hashable, Sendable {
    case active, expired, refunded, unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PurchaseStatus(rawValue: raw) ?? .unknown
    }

    public var title: String {
        switch self {
        case .active: return String(localized: "有效")
        case .expired: return String(localized: "已过期")
        case .refunded: return String(localized: "已退款")
        case .unknown: return String(localized: "未知")
        }
    }
}

public enum FeedTab: String, CaseIterable, Hashable, Sendable, Identifiable {
    case recommended, latest, popular, following

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .recommended: return String(localized: "推荐")
        case .latest: return String(localized: "最新")
        case .popular: return String(localized: "热门")
        case .following: return String(localized: "关注")
        }
    }

    public var requiresLogin: Bool { self == .following }
}

public enum DownloadPlatform: String, Codable, Hashable, Sendable {
    case macos, ios, android

    public static var current: DownloadPlatform {
        #if os(macOS)
        return .macos
        #else
        return .ios
        #endif
    }
}

/// The signed-in user's wallpaper collections under `/v1/me/...`.
public enum MyCollection: String, CaseIterable, Hashable, Sendable {
    case favorites, likes, downloads

    public var title: String {
        switch self {
        case .favorites: return String(localized: "我的收藏")
        case .likes: return String(localized: "我的喜欢")
        case .downloads: return String(localized: "下载记录")
        }
    }
}

public enum ReportTarget: String, Codable, Hashable, Sendable {
    case wallpaper, comment, user
}

public enum FollowRelation: String, Hashable, Sendable {
    case followers, following
}
