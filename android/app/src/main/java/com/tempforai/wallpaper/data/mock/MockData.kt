package com.tempforai.wallpaper.data.mock

import com.tempforai.wallpaper.data.model.AccessLevel
import com.tempforai.wallpaper.data.model.Category
import com.tempforai.wallpaper.data.model.Comment
import com.tempforai.wallpaper.data.model.MembershipProduct
import com.tempforai.wallpaper.data.model.Price
import com.tempforai.wallpaper.data.model.StoreProducts
import com.tempforai.wallpaper.data.model.TierProduct
import com.tempforai.wallpaper.data.model.UserProfile
import com.tempforai.wallpaper.data.model.UserStats
import com.tempforai.wallpaper.data.model.UserSummary
import com.tempforai.wallpaper.data.model.Wallpaper
import com.tempforai.wallpaper.data.model.WallpaperKind
import com.tempforai.wallpaper.data.model.WallpaperStats
import com.tempforai.wallpaper.data.model.WallpaperStatus
import java.time.Instant
import java.util.Locale

/** URLs understood by [com.tempforai.wallpaper.data.mock.MockGradientFetcher]; rendered offline. */
object MockUrls {
    const val SCHEME = "mock"

    fun gradient(seed: String, width: Int, height: Int): String = "$SCHEME://gradient/$seed?w=$width&h=$height"

    fun avatar(seed: String): String = gradient("avatar-$seed", 256, 256)

    fun isMock(url: String?): Boolean = url != null && url.startsWith("$SCHEME://")

    /**
     * Public sample clip used for demo live wallpapers (needs network). Everything else in demo
     * mode works offline.
     */
    const val SAMPLE_VIDEO = "https://storage.googleapis.com/gtv-videos-bucket/sample/ForBiggerJoyrides.mp4"
}

/** Static demo content used by [MockWallpaperRepository]. */
object MockData {
    const val ME_ID = "00000000-0000-4000-8000-000000000001"

    private val baseTime: Instant = Instant.parse("2026-12-15T12:00:00Z")

    fun timeAgo(hours: Long): String = baseTime.minusSeconds(hours * 3600).toString()

    val categories: List<Category> = listOf(
        Category("c0000000-0000-4000-8000-000000000001", "nature", "自然"),
        Category("c0000000-0000-4000-8000-000000000002", "city", "城市"),
        Category("c0000000-0000-4000-8000-000000000003", "anime", "动漫"),
        Category("c0000000-0000-4000-8000-000000000004", "abstract", "抽象"),
        Category("c0000000-0000-4000-8000-000000000005", "minimal", "极简"),
        Category("c0000000-0000-4000-8000-000000000006", "space", "太空"),
        Category("c0000000-0000-4000-8000-000000000007", "animal", "动物"),
        Category("c0000000-0000-4000-8000-000000000008", "game", "游戏"),
    ).map { it.copy(coverUrl = MockUrls.gradient("cat-${it.slug}", 600, 400)) }

    val creators: List<UserProfile> = listOf(
        creator("u0000000-0000-4000-8000-000000000011", "光影收藏家", "记录每一刻的光。"),
        creator("u0000000-0000-4000-8000-000000000012", "Mio 插画", "二次元 / 插画 / 约稿请私信"),
        creator("u0000000-0000-4000-8000-000000000013", "星河观测站", "太空与天文爱好者"),
        creator("u0000000-0000-4000-8000-000000000014", "极简主义者", "少即是多"),
        creator("u0000000-0000-4000-8000-000000000015", "City Walker", "城市夜景摄影"),
    )

    private fun creator(id: String, name: String, bio: String) = UserProfile(
        id = id,
        displayName = name,
        avatarUrl = MockUrls.avatar(id.takeLast(4)),
        bio = bio,
        stats = UserStats(followers = 120 + id.takeLast(2).toInt() * 37, following = 12, wallpapers = 5, likesReceived = 2300),
        createdAt = timeAgo(24L * 200),
    )

    val meProfile = UserProfile(
        id = ME_ID,
        displayName = "演示用户",
        avatarUrl = MockUrls.avatar("me"),
        bio = "这是演示模式下的账号",
        stats = UserStats(followers = 3, following = 2, wallpapers = 2, likesReceived = 12),
        createdAt = timeAgo(24L * 30),
    )

    val tierPrices: Map<String, Long> = mapOf("tier1" to 600L, "tier2" to 1200L, "tier3" to 3000L)

    fun price(tier: String): Price = Price(
        tier = tier,
        amountCents = tierPrices[tier] ?: 600L,
        currency = "CNY",
        appleProductId = "com.tempforai.wallpaper.$tier",
        googleProductId = "wallpaper_$tier",
    )

    val storeProducts = StoreProducts(
        memberships = listOf(
            MembershipProduct(
                id = "monthly",
                period = "P1M",
                appleProductId = "com.tempforai.wallpaper.member.monthly",
                googleProductId = "member_monthly",
                amountCents = 1200,
                currency = "CNY",
            ),
            MembershipProduct(
                id = "yearly",
                period = "P1Y",
                appleProductId = "com.tempforai.wallpaper.member.yearly",
                googleProductId = "member_yearly",
                amountCents = 9800,
                currency = "CNY",
            ),
        ),
        tiers = tierPrices.map { (tier, cents) ->
            TierProduct(
                id = tier,
                appleProductId = "com.tempforai.wallpaper.$tier",
                googleProductId = "wallpaper_$tier",
                amountCents = cents,
                currency = "CNY",
            )
        },
        mockEnabled = true,
    )

    private data class Seed(
        val title: String,
        val category: String,
        val kind: WallpaperKind,
        val access: AccessLevel,
        val tier: String? = null,
        val tags: List<String>,
        val landscape: Boolean = false,
    )

    private val seeds = listOf(
        Seed("极光之夜", "nature", WallpaperKind.STATIC, AccessLevel.FREE, tags = listOf("极光", "4k", "夜景")),
        Seed("海浪拍岸", "nature", WallpaperKind.LIVE, AccessLevel.MEMBERSHIP, tags = listOf("海洋", "治愈")),
        Seed("霓虹街角", "city", WallpaperKind.STATIC, AccessLevel.FREE, tags = listOf("霓虹", "夜景", "赛博朋克")),
        Seed("东京雨夜", "city", WallpaperKind.LIVE, AccessLevel.PAID, "tier2", listOf("雨", "夜景")),
        Seed("樱花少女", "anime", WallpaperKind.STATIC, AccessLevel.FREE, tags = listOf("樱花", "插画")),
        Seed("夏日祭", "anime", WallpaperKind.STATIC, AccessLevel.MEMBERSHIP, tags = listOf("烟花", "插画")),
        Seed("流体渐变", "abstract", WallpaperKind.STATIC, AccessLevel.FREE, tags = listOf("渐变", "4k")),
        Seed("几何律动", "abstract", WallpaperKind.LIVE, AccessLevel.FREE, tags = listOf("几何", "动态")),
        Seed("留白", "minimal", WallpaperKind.STATIC, AccessLevel.FREE, tags = listOf("极简", "纯色")),
        Seed("日出到日落", "minimal", WallpaperKind.DYNAMIC, AccessLevel.MEMBERSHIP, tags = listOf("昼夜", "极简"), landscape = true),
        Seed("星云", "space", WallpaperKind.STATIC, AccessLevel.FREE, tags = listOf("星空", "4k")),
        Seed("地球轨道", "space", WallpaperKind.LIVE, AccessLevel.PAID, "tier1", listOf("地球", "太空")),
        Seed("猫咪午睡", "animal", WallpaperKind.STATIC, AccessLevel.FREE, tags = listOf("猫", "治愈")),
        Seed("雪地狐狸", "animal", WallpaperKind.STATIC, AccessLevel.PAID, "tier1", listOf("狐狸", "雪")),
        Seed("像素冒险", "game", WallpaperKind.STATIC, AccessLevel.FREE, tags = listOf("像素", "复古")),
        Seed("机甲出击", "game", WallpaperKind.LIVE, AccessLevel.MEMBERSHIP, tags = listOf("机甲", "科幻")),
        Seed("山间晨雾", "nature", WallpaperKind.DYNAMIC, AccessLevel.FREE, tags = listOf("山", "雾", "昼夜"), landscape = true),
        Seed("城市天际线", "city", WallpaperKind.STATIC, AccessLevel.FREE, tags = listOf("天际线", "4k"), landscape = true),
        Seed("银河拱桥", "space", WallpaperKind.STATIC, AccessLevel.MEMBERSHIP, tags = listOf("银河", "星空")),
        Seed("蓝调时刻", "abstract", WallpaperKind.STATIC, AccessLevel.PAID, "tier3", listOf("渐变", "蓝色")),
        Seed("森林小鹿", "animal", WallpaperKind.LIVE, AccessLevel.FREE, tags = listOf("鹿", "森林")),
        Seed("魔法学院", "anime", WallpaperKind.STATIC, AccessLevel.FREE, tags = listOf("魔法", "插画")),
        Seed("一抹橙", "minimal", WallpaperKind.STATIC, AccessLevel.FREE, tags = listOf("极简", "橙色")),
        Seed("赛博赛道", "game", WallpaperKind.DYNAMIC, AccessLevel.PAID, "tier2", listOf("赛车", "霓虹"), landscape = true),
    )

    /** Approved demo wallpapers, index 0 is the newest. */
    fun wallpapers(): List<Wallpaper> = seeds.mapIndexed { index, seed ->
        val id = "w0000000-0000-4000-8000-%012d".format(Locale.ROOT, index + 1)
        val creator = creators[index % creators.size]
        val (w, h) = if (seed.landscape) 3840 to 2160 else 1440 to 3120
        val category = categories.first { it.slug == seed.category }
        Wallpaper(
            id = id,
            title = seed.title,
            description = "「${seed.title}」· 演示数据，可离线浏览。",
            kind = seed.kind,
            status = WallpaperStatus.APPROVED,
            access = seed.access,
            price = seed.tier?.let { price(it) },
            width = w,
            height = h,
            durationMs = if (seed.kind == WallpaperKind.LIVE) 15_000L else null,
            thumbnailUrl = MockUrls.gradient("wp-$index", w / 4, h / 4),
            previewUrl = MockUrls.gradient("wp-$index", w / 2, h / 2),
            previewVideoUrl = if (seed.kind == WallpaperKind.LIVE) MockUrls.SAMPLE_VIDEO else null,
            category = category,
            tags = seed.tags,
            creator = creator.toSummary(),
            stats = WallpaperStats(
                likes = 40 + (index * 53) % 900,
                favorites = 10 + (index * 31) % 300,
                comments = 2,
                downloads = 100 + (index * 97) % 5000,
            ),
            createdAt = timeAgo(index * 7L + 1),
        )
    }

    /** Uploads of the demo user, to show review states in "我的上传". */
    fun myUploads(): List<Wallpaper> {
        val me = meProfile.toSummary()
        return listOf(
            Wallpaper(
                id = "w1000000-0000-4000-8000-000000000001",
                title = "我的第一张壁纸",
                kind = WallpaperKind.STATIC,
                status = WallpaperStatus.PENDING,
                width = 1440, height = 3120,
                thumbnailUrl = MockUrls.gradient("mine-1", 360, 780),
                previewUrl = MockUrls.gradient("mine-1", 720, 1560),
                creator = me,
                tags = listOf("原创"),
                createdAt = timeAgo(2),
            ),
            Wallpaper(
                id = "w1000000-0000-4000-8000-000000000002",
                title = "模糊的夜景",
                kind = WallpaperKind.STATIC,
                status = WallpaperStatus.REJECTED,
                rejectReason = "图片分辨率过低，请上传至少 1080p 的作品。",
                width = 720, height = 1280,
                thumbnailUrl = MockUrls.gradient("mine-2", 360, 640),
                previewUrl = MockUrls.gradient("mine-2", 720, 1280),
                creator = me,
                createdAt = timeAgo(30),
            ),
        )
    }

    fun commentsFor(wallpaperId: String): List<Comment> = listOf(
        Comment(
            id = "cm-$wallpaperId-2",
            wallpaperId = wallpaperId,
            body = "已设为锁屏，太好看了！",
            user = creators[1].toSummary(),
            createdAt = timeAgo(3),
        ),
        Comment(
            id = "cm-$wallpaperId-1",
            wallpaperId = wallpaperId,
            body = "求同系列～",
            user = creators[2].toSummary(),
            createdAt = timeAgo(9),
        ),
    )

    fun summaryOf(id: String): UserSummary? =
        (creators + meProfile).firstOrNull { it.id == id }?.toSummary()
}
