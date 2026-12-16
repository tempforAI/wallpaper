import Foundation

/// Seed data for demo mode. Everything is deterministic so screenshots and
/// tests are stable.
public enum MockData {
    static func uuid(_ value: Int) -> String {
        String(format: "00000000-0000-4000-8000-%012ld", value)
    }

    public static let meID = uuid(1)

    public static let me = Me(
        id: meID,
        displayName: String(localized: "演示用户"),
        avatarUrl: MockMedia.imageURL(seed: 9001, width: 200, height: 200),
        bio: String(localized: "这是一个离线演示账号"),
        email: "demo@example.com",
        phone: "+8613800000000",
        hasApple: false,
        role: .user,
        membership: Membership(active: false, expiresAt: nil, productId: nil),
        createdAt: referenceDate.addingTimeInterval(-86_400 * 120)
    )

    /// 2026-12-16T00:00:00Z
    static let referenceDate = Date(timeIntervalSince1970: 1_797_379_200)

    public static let creators: [UserProfile] = [
        UserProfile(id: uuid(2), displayName: "山野摄影", avatarUrl: MockMedia.imageURL(seed: 9002, width: 200, height: 200), bio: "用镜头记录山川湖海", stats: UserStats(followers: 1280, following: 32, wallpapers: 9, likesReceived: 5230), createdAt: referenceDate.addingTimeInterval(-86_400 * 400)),
        UserProfile(id: uuid(3), displayName: "像素旅人", avatarUrl: MockMedia.imageURL(seed: 9003, width: 200, height: 200), bio: "城市、动漫与游戏", stats: UserStats(followers: 860, following: 51, wallpapers: 7, likesReceived: 3120), createdAt: referenceDate.addingTimeInterval(-86_400 * 300)),
        UserProfile(id: uuid(4), displayName: "极简研究所", avatarUrl: MockMedia.imageURL(seed: 9004, width: 200, height: 200), bio: "少即是多", stats: UserStats(followers: 2310, following: 12, wallpapers: 5, likesReceived: 8740), createdAt: referenceDate.addingTimeInterval(-86_400 * 500)),
        UserProfile(id: uuid(5), displayName: "星河漫游", avatarUrl: MockMedia.imageURL(seed: 9005, width: 200, height: 200), bio: "仰望星空", stats: UserStats(followers: 3020, following: 8, wallpapers: 5, likesReceived: 10230), createdAt: referenceDate.addingTimeInterval(-86_400 * 600)),
    ]

    public static let categories: [WallpaperCategory] = [
        WallpaperCategory(id: uuid(101), slug: "nature", name: "自然", coverUrl: MockMedia.imageURL(seed: 101, width: 480, height: 320)),
        WallpaperCategory(id: uuid(102), slug: "city", name: "城市", coverUrl: MockMedia.imageURL(seed: 102, width: 480, height: 320)),
        WallpaperCategory(id: uuid(103), slug: "anime", name: "动漫", coverUrl: MockMedia.imageURL(seed: 103, width: 480, height: 320)),
        WallpaperCategory(id: uuid(104), slug: "abstract", name: "抽象", coverUrl: MockMedia.imageURL(seed: 104, width: 480, height: 320)),
        WallpaperCategory(id: uuid(105), slug: "minimal", name: "极简", coverUrl: MockMedia.imageURL(seed: 105, width: 480, height: 320)),
        WallpaperCategory(id: uuid(106), slug: "space", name: "太空", coverUrl: MockMedia.imageURL(seed: 106, width: 480, height: 320)),
        WallpaperCategory(id: uuid(107), slug: "animals", name: "动物", coverUrl: MockMedia.imageURL(seed: 107, width: 480, height: 320)),
        WallpaperCategory(id: uuid(108), slug: "gaming", name: "游戏", coverUrl: MockMedia.imageURL(seed: 108, width: 480, height: 320)),
    ]

    public static let membershipProducts: [MembershipProduct] = [
        MembershipProduct(id: "monthly", period: "P1M", appleProductId: "com.tempforai.wallpaper.member.monthly", googleProductId: "member_monthly", amountCents: 1200),
        MembershipProduct(id: "yearly", period: "P1Y", appleProductId: "com.tempforai.wallpaper.member.yearly", googleProductId: "member_yearly", amountCents: 9800),
    ]

    public static let tierProducts: [TierProduct] = [
        TierProduct(id: "tier1", appleProductId: "com.tempforai.wallpaper.tier1", googleProductId: "wallpaper_tier1", amountCents: 600),
        TierProduct(id: "tier2", appleProductId: "com.tempforai.wallpaper.tier2", googleProductId: "wallpaper_tier2", amountCents: 1200),
        TierProduct(id: "tier3", appleProductId: "com.tempforai.wallpaper.tier3", googleProductId: "wallpaper_tier3", amountCents: 3000),
    ]

    private struct Seed {
        let title: String
        let kind: WallpaperKind
        let access: AccessLevel
        let category: String
        let tags: [String]
        let creator: Int
        let landscape: Bool
        let tier: String?
        let description: String
    }

    private static let seeds: [Seed] = [
        Seed(title: "晨雾森林", kind: .still, access: .free, category: "nature", tags: ["森林", "晨雾", "4K"], creator: 0, landscape: false, tier: nil, description: "清晨薄雾笼罩的松林。"),
        Seed(title: "极光之夜", kind: .live, access: .free, category: "nature", tags: ["极光", "夜空"], creator: 3, landscape: false, tier: nil, description: "北极圈上空舞动的极光。"),
        Seed(title: "海浪拍岸", kind: .live, access: .membership, category: "nature", tags: ["海洋", "慢动作"], creator: 0, landscape: false, tier: nil, description: "慢速拍摄的海浪。"),
        Seed(title: "霓虹街角", kind: .still, access: .free, category: "city", tags: ["霓虹", "夜景", "赛博"], creator: 1, landscape: false, tier: nil, description: "雨后街角的霓虹倒影。"),
        Seed(title: "城市天际线", kind: .dynamicHEIC, access: .membership, category: "city", tags: ["天际线", "昼夜"], creator: 1, landscape: true, tier: nil, description: "随一天时间变化的城市天际线。"),
        Seed(title: "雨夜东京", kind: .live, access: .paid, category: "city", tags: ["雨", "夜景"], creator: 1, landscape: true, tier: "tier2", description: "霓虹与雨丝交织的夜晚。"),
        Seed(title: "樱花少女", kind: .still, access: .free, category: "anime", tags: ["樱花", "二次元"], creator: 1, landscape: false, tier: nil, description: "春日樱花下的少女。"),
        Seed(title: "夏日祭", kind: .still, access: .membership, category: "anime", tags: ["烟花", "夏天"], creator: 1, landscape: false, tier: nil, description: "烟火大会的夜晚。"),
        Seed(title: "流体渐变", kind: .still, access: .free, category: "abstract", tags: ["渐变", "流体"], creator: 2, landscape: false, tier: nil, description: "柔和流动的色彩。"),
        Seed(title: "色彩漩涡", kind: .live, access: .free, category: "abstract", tags: ["漩涡", "渐变"], creator: 2, landscape: true, tier: nil, description: "缓慢旋转的色彩漩涡。"),
        Seed(title: "几何晨光", kind: .still, access: .paid, category: "abstract", tags: ["几何"], creator: 2, landscape: true, tier: "tier1", description: "几何图形与晨光。"),
        Seed(title: "留白", kind: .still, access: .free, category: "minimal", tags: ["极简", "留白"], creator: 2, landscape: false, tier: nil, description: "安静的留白。"),
        Seed(title: "单色山峦", kind: .dynamicHEIC, access: .free, category: "minimal", tags: ["山", "昼夜"], creator: 2, landscape: true, tier: nil, description: "从清晨到深夜的单色山峦。"),
        Seed(title: "柔和日落", kind: .still, access: .free, category: "minimal", tags: ["日落", "柔和"], creator: 0, landscape: true, tier: nil, description: "夕阳下的柔和色彩。"),
        Seed(title: "星云漫游", kind: .live, access: .membership, category: "space", tags: ["星云", "宇宙"], creator: 3, landscape: true, tier: nil, description: "缓缓飘过的星云。"),
        Seed(title: "土星环", kind: .still, access: .free, category: "space", tags: ["行星"], creator: 3, landscape: false, tier: nil, description: "土星与它的光环。"),
        Seed(title: "地球之夜", kind: .dynamicHEIC, access: .paid, category: "space", tags: ["地球", "昼夜"], creator: 3, landscape: true, tier: "tier3", description: "从太空俯瞰昼夜交替。"),
        Seed(title: "银河拱桥", kind: .still, access: .free, category: "space", tags: ["银河", "4K"], creator: 3, landscape: true, tier: nil, description: "横跨夜空的银河。"),
        Seed(title: "慵懒橘猫", kind: .still, access: .free, category: "animals", tags: ["猫", "可爱"], creator: 0, landscape: false, tier: nil, description: "午后晒太阳的橘猫。"),
        Seed(title: "雪原狐狸", kind: .still, access: .membership, category: "animals", tags: ["狐狸", "雪"], creator: 0, landscape: false, tier: nil, description: "雪原上的赤狐。"),
        Seed(title: "深海水母", kind: .live, access: .free, category: "animals", tags: ["水母", "海洋"], creator: 0, landscape: false, tier: nil, description: "幽蓝深海中漂浮的水母。"),
        Seed(title: "像素冒险", kind: .still, access: .free, category: "gaming", tags: ["像素", "复古"], creator: 1, landscape: true, tier: nil, description: "复古像素风冒险。"),
        Seed(title: "赛博都市", kind: .still, access: .paid, category: "gaming", tags: ["赛博", "霓虹"], creator: 1, landscape: true, tier: "tier1", description: "未来感十足的赛博城市。"),
        Seed(title: "沙漠沙丘", kind: .dynamicHEIC, access: .free, category: "nature", tags: ["沙漠", "昼夜"], creator: 0, landscape: true, tier: nil, description: "光影随时间变化的沙丘。"),
    ]

    /// The 24 public demo wallpapers, newest first.
    public static func wallpapers() -> [Wallpaper] {
        seeds.enumerated().map { element -> Wallpaper in
            let index = element.offset
            let seed = element.element
            let number = index + 1
            let seedValue = 1000 + number * 17
            let width = seed.landscape ? 2560 : 1440
            let height = seed.landscape ? 1440 : 2560
            let thumbWidth = seed.landscape ? 960 : 540
            let thumbHeight = seed.landscape ? 540 : 960
            let category = categories.first { $0.slug == seed.category }
            let creator = creators[seed.creator % creators.count].summary
            var price: Price?
            if seed.access == .paid, let tier = tierProducts.first(where: { $0.id == seed.tier }) {
                price = Price(tier: tier.id, amountCents: tier.amountCents, currency: tier.currency, appleProductId: tier.appleProductId, googleProductId: tier.googleProductId)
            }
            return Wallpaper(
                id: uuid(200 + number),
                title: seed.title,
                description: seed.description,
                kind: seed.kind,
                status: .approved,
                access: seed.access,
                price: price,
                width: width,
                height: height,
                durationMs: seed.kind == .live ? 3000 : nil,
                thumbnailUrl: MockMedia.imageURL(seed: seedValue, width: thumbWidth, height: thumbHeight),
                previewUrl: MockMedia.imageURL(seed: seedValue, width: width / 2, height: height / 2),
                previewVideoUrl: seed.kind == .live ? MockMedia.videoURL(seed: seedValue, width: seed.landscape ? 1280 : 720, height: seed.landscape ? 720 : 1280) : nil,
                category: category,
                tags: seed.tags,
                creator: creator,
                stats: WallpaperStats(
                    likes: (number * 137) % 900 + 40,
                    favorites: (number * 71) % 400 + 12,
                    comments: 3 + number % 4,
                    downloads: (number * 211) % 3000 + 100
                ),
                viewer: WallpaperViewer(),
                createdAt: referenceDate.addingTimeInterval(-Double(number) * 3600 * 7)
            )
        }
    }

    /// Uploads that belong to the demo user and are not public yet.
    public static func myUploads() -> [Wallpaper] {
        [
            Wallpaper(
                id: uuid(301),
                title: "我的第一张壁纸",
                description: "等待管理员审核。",
                kind: .still,
                status: .pending,
                access: .free,
                width: 1440,
                height: 2560,
                thumbnailUrl: MockMedia.imageURL(seed: 3010, width: 540, height: 960),
                previewUrl: MockMedia.imageURL(seed: 3010, width: 720, height: 1280),
                category: categories.first,
                tags: ["自拍", "日常"],
                creator: me.summary,
                createdAt: referenceDate.addingTimeInterval(-3600)
            ),
            Wallpaper(
                id: uuid(302),
                title: "测试上传",
                kind: .still,
                status: .rejected,
                rejectReason: "图片分辨率过低",
                access: .free,
                width: 720,
                height: 1280,
                thumbnailUrl: MockMedia.imageURL(seed: 3020, width: 540, height: 960),
                previewUrl: MockMedia.imageURL(seed: 3020, width: 720, height: 1280),
                category: categories.last,
                tags: ["测试"],
                creator: me.summary,
                createdAt: referenceDate.addingTimeInterval(-7200)
            ),
        ]
    }

    static let commentBodies = [
        "好看！已设为壁纸 😍", "配色太舒服了", "求同系列更多作品", "动态效果很流畅",
        "Mac 上用起来特别棒", "已收藏", "这个分辨率太清晰了", "每天看到心情都很好",
    ]

    static func comments(for wallpaper: Wallpaper, count: Int) -> [Comment] {
        let authors = creators.map(\.summary)
        return (0..<count).map { index in
            Comment(
                id: UUID().uuidString.lowercased(),
                wallpaperId: wallpaper.id,
                body: commentBodies[(index + wallpaper.title.count) % commentBodies.count],
                user: authors[(index + 1) % authors.count],
                createdAt: wallpaper.createdAt.addingTimeInterval(Double(index + 1) * 1800),
                canDelete: false
            )
        }
    }
}
