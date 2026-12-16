package com.tempforai.wallpaper.data.model

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

// Models mirror docs/api.md exactly. Every optional or server-defaulted field has a Kotlin
// default so older/newer servers never break decoding (Json is configured with
// ignoreUnknownKeys and coerceInputValues, see ApiJson).

@Serializable
data class UserSummary(
    val id: String,
    @SerialName("display_name") val displayName: String = "",
    @SerialName("avatar_url") val avatarUrl: String? = null,
)

@Serializable
data class UserStats(
    val followers: Int = 0,
    val following: Int = 0,
    val wallpapers: Int = 0,
    @SerialName("likes_received") val likesReceived: Int = 0,
)

@Serializable
data class UserViewer(
    val following: Boolean = false,
    @SerialName("is_self") val isSelf: Boolean = false,
)

@Serializable
data class UserProfile(
    val id: String,
    @SerialName("display_name") val displayName: String = "",
    @SerialName("avatar_url") val avatarUrl: String? = null,
    val bio: String = "",
    val stats: UserStats = UserStats(),
    val viewer: UserViewer = UserViewer(),
    @SerialName("created_at") val createdAt: String? = null,
) {
    fun toSummary() = UserSummary(id = id, displayName = displayName, avatarUrl = avatarUrl)
}

@Serializable
data class Membership(
    val active: Boolean = false,
    @SerialName("expires_at") val expiresAt: String? = null,
    @SerialName("product_id") val productId: String? = null,
)

@Serializable
data class Me(
    val id: String,
    @SerialName("display_name") val displayName: String = "",
    @SerialName("avatar_url") val avatarUrl: String? = null,
    val bio: String = "",
    val email: String? = null,
    val phone: String? = null,
    @SerialName("has_apple") val hasApple: Boolean = false,
    val role: String = "user",
    val membership: Membership = Membership(),
    @SerialName("created_at") val createdAt: String? = null,
) {
    val isAdmin: Boolean get() = role == "admin"
}

@Serializable
enum class WallpaperKind(val wire: String) {
    @SerialName("static") STATIC("static"),
    @SerialName("live") LIVE("live"),
    @SerialName("dynamic") DYNAMIC("dynamic"),
}

@Serializable
enum class WallpaperStatus(val wire: String) {
    @SerialName("pending") PENDING("pending"),
    @SerialName("approved") APPROVED("approved"),
    @SerialName("rejected") REJECTED("rejected"),
    @SerialName("removed") REMOVED("removed"),
}

@Serializable
enum class AccessLevel(val wire: String) {
    @SerialName("free") FREE("free"),
    @SerialName("membership") MEMBERSHIP("membership"),
    @SerialName("paid") PAID("paid"),
}

@Serializable
data class Price(
    val tier: String,
    @SerialName("amount_cents") val amountCents: Long = 0,
    val currency: String = "CNY",
    @SerialName("apple_product_id") val appleProductId: String? = null,
    @SerialName("google_product_id") val googleProductId: String? = null,
)

@Serializable
data class Category(
    val id: String,
    val slug: String,
    val name: String,
    @SerialName("cover_url") val coverUrl: String? = null,
)

@Serializable
data class WallpaperStats(
    val likes: Int = 0,
    val favorites: Int = 0,
    val comments: Int = 0,
    val downloads: Int = 0,
)

@Serializable
data class WallpaperViewer(
    val liked: Boolean = false,
    val favorited: Boolean = false,
    val owned: Boolean = false,
    val entitled: Boolean = false,
)

@Serializable
data class Wallpaper(
    val id: String,
    val title: String = "",
    val description: String = "",
    val kind: WallpaperKind = WallpaperKind.STATIC,
    val status: WallpaperStatus = WallpaperStatus.APPROVED,
    @SerialName("reject_reason") val rejectReason: String? = null,
    val access: AccessLevel = AccessLevel.FREE,
    val price: Price? = null,
    val width: Int = 0,
    val height: Int = 0,
    @SerialName("duration_ms") val durationMs: Long? = null,
    @SerialName("thumbnail_url") val thumbnailUrl: String? = null,
    @SerialName("preview_url") val previewUrl: String? = null,
    @SerialName("preview_video_url") val previewVideoUrl: String? = null,
    val category: Category? = null,
    val tags: List<String> = emptyList(),
    val creator: UserSummary? = null,
    val stats: WallpaperStats = WallpaperStats(),
    val viewer: WallpaperViewer = WallpaperViewer(),
    @SerialName("created_at") val createdAt: String? = null,
) {
    /** Width / height, clamped so extreme panoramas still render sensibly in a grid. */
    val aspectRatio: Float
        get() = if (width > 0 && height > 0) {
            (width.toFloat() / height.toFloat()).coerceIn(0.45f, 1.8f)
        } else {
            9f / 16f
        }
}

@Serializable
data class Page<T>(
    val items: List<T> = emptyList(),
    @SerialName("next_cursor") val nextCursor: String? = null,
)

@Serializable
data class ItemsResponse<T>(
    val items: List<T> = emptyList(),
)

@Serializable
data class TagCount(
    val name: String,
    val count: Int = 0,
)

@Serializable
data class Asset(
    val role: String,
    val url: String,
    @SerialName("content_type") val contentType: String = "",
    val width: Int? = null,
    val height: Int? = null,
    @SerialName("size_bytes") val sizeBytes: Long? = null,
    @SerialName("duration_ms") val durationMs: Long? = null,
)

object AssetRole {
    const val ORIGINAL = "original"
    const val VIDEO = "video"
    const val LIVE_PHOTO_IMAGE = "live_photo_image"
    const val LIVE_PHOTO_VIDEO = "live_photo_video"
    const val PREVIEW = "preview"
    const val PREVIEW_VIDEO = "preview_video"
    const val THUMBNAIL = "thumbnail"
    const val AVATAR = "avatar"
}

@Serializable
data class DownloadRequest(val platform: String = "android")

@Serializable
data class DownloadResponse(
    val assets: List<Asset> = emptyList(),
    @SerialName("expires_at") val expiresAt: String? = null,
)

@Serializable
data class LikeResponse(val liked: Boolean, val likes: Int = 0)

@Serializable
data class FavoriteResponse(val favorited: Boolean, val favorites: Int = 0)

@Serializable
data class FollowResponse(val following: Boolean, val followers: Int = 0)

@Serializable
data class Comment(
    val id: String,
    @SerialName("wallpaper_id") val wallpaperId: String = "",
    @SerialName("parent_id") val parentId: String? = null,
    val body: String = "",
    val user: UserSummary? = null,
    @SerialName("created_at") val createdAt: String? = null,
    @SerialName("can_delete") val canDelete: Boolean = false,
)

@Serializable
data class CreateCommentRequest(
    val body: String,
    @SerialName("parent_id") val parentId: String? = null,
)

@Serializable
data class ReportRequest(
    @SerialName("target_type") val targetType: String,
    @SerialName("target_id") val targetId: String,
    val reason: String,
)

object ReportTarget {
    const val WALLPAPER = "wallpaper"
    const val COMMENT = "comment"
    const val USER = "user"
}

@Serializable
data class Purchase(
    val id: String,
    val store: String = "",
    @SerialName("product_id") val productId: String = "",
    @SerialName("wallpaper_id") val wallpaperId: String? = null,
    val kind: String = "wallpaper",
    @SerialName("amount_cents") val amountCents: Long = 0,
    val currency: String = "CNY",
    val status: String = "active",
    @SerialName("purchased_at") val purchasedAt: String? = null,
    @SerialName("expires_at") val expiresAt: String? = null,
)

// ---- Auth ----

@Serializable
data class AuthResponse(
    @SerialName("access_token") val accessToken: String,
    @SerialName("refresh_token") val refreshToken: String,
    @SerialName("expires_in") val expiresIn: Long = 0,
    val user: Me,
)

@Serializable
data class EmailRegisterRequest(
    val email: String,
    val password: String,
    @SerialName("display_name") val displayName: String,
)

@Serializable
data class EmailLoginRequest(val email: String, val password: String)

@Serializable
data class PhoneSendCodeRequest(val phone: String)

@Serializable
data class SendCodeResponse(
    val sent: Boolean = true,
    @SerialName("retry_after") val retryAfter: Int = 60,
)

@Serializable
data class PhoneVerifyRequest(val phone: String, val code: String)

@Serializable
data class RefreshRequest(@SerialName("refresh_token") val refreshToken: String)

@Serializable
data class UpdateMeRequest(
    @SerialName("display_name") val displayName: String? = null,
    val bio: String? = null,
    @SerialName("avatar_key") val avatarKey: String? = null,
)

// ---- Publishing ----

@Serializable
data class UploadRequest(
    val filename: String,
    @SerialName("content_type") val contentType: String,
    @SerialName("size_bytes") val sizeBytes: Long,
    val role: String,
)

@Serializable
data class UploadTicket(
    val key: String,
    @SerialName("upload_url") val uploadUrl: String,
    val method: String = "PUT",
    val headers: Map<String, String> = emptyMap(),
    @SerialName("expires_at") val expiresAt: String? = null,
)

@Serializable
data class AssetInput(
    val role: String,
    val key: String,
    @SerialName("content_type") val contentType: String,
    val width: Int? = null,
    val height: Int? = null,
    @SerialName("size_bytes") val sizeBytes: Long,
    @SerialName("duration_ms") val durationMs: Long? = null,
)

@Serializable
data class CreateWallpaperRequest(
    val title: String,
    val description: String = "",
    val kind: WallpaperKind,
    @SerialName("category_id") val categoryId: String? = null,
    val tags: List<String> = emptyList(),
    val access: AccessLevel = AccessLevel.FREE,
    @SerialName("price_tier") val priceTier: String? = null,
    val assets: List<AssetInput>,
)

@Serializable
data class UpdateWallpaperRequest(
    val title: String? = null,
    val description: String? = null,
    val tags: List<String>? = null,
    @SerialName("category_id") val categoryId: String? = null,
)

// ---- Store ----

@Serializable
data class MembershipProduct(
    val id: String,
    val period: String = "P1M",
    @SerialName("apple_product_id") val appleProductId: String? = null,
    @SerialName("google_product_id") val googleProductId: String? = null,
    @SerialName("amount_cents") val amountCents: Long = 0,
    val currency: String = "CNY",
)

@Serializable
data class TierProduct(
    val id: String,
    @SerialName("apple_product_id") val appleProductId: String? = null,
    @SerialName("google_product_id") val googleProductId: String? = null,
    @SerialName("amount_cents") val amountCents: Long = 0,
    val currency: String = "CNY",
)

@Serializable
data class StoreProducts(
    val memberships: List<MembershipProduct> = emptyList(),
    val tiers: List<TierProduct> = emptyList(),
    @SerialName("mock_enabled") val mockEnabled: Boolean = false,
)

@Serializable
data class GooglePurchaseRequest(
    @SerialName("product_id") val productId: String,
    @SerialName("purchase_token") val purchaseToken: String,
    @SerialName("wallpaper_id") val wallpaperId: String? = null,
    val subscription: Boolean = false,
)

@Serializable
data class MockPurchaseRequest(
    @SerialName("product_id") val productId: String,
    @SerialName("wallpaper_id") val wallpaperId: String? = null,
)

@Serializable
data class PurchaseResult(
    val purchase: Purchase,
    val me: Me,
)

// ---- Creator earnings ----

@Serializable
data class LedgerEntry(
    val id: String,
    val source: String = "sale",
    @SerialName("wallpaper_id") val wallpaperId: String? = null,
    @SerialName("gross_cents") val grossCents: Long = 0,
    @SerialName("store_fee_cents") val storeFeeCents: Long = 0,
    @SerialName("platform_fee_cents") val platformFeeCents: Long = 0,
    @SerialName("creator_cents") val creatorCents: Long = 0,
    val status: String = "pending",
    @SerialName("created_at") val createdAt: String? = null,
)

@Serializable
data class Earnings(
    val currency: String = "CNY",
    @SerialName("pending_cents") val pendingCents: Long = 0,
    @SerialName("paid_cents") val paidCents: Long = 0,
    val entries: Page<LedgerEntry> = Page(),
)

// ---- Misc ----

@Serializable
data class HealthResponse(val status: String = "")

@Serializable
data class ApiErrorBody(val code: String = "internal", val message: String = "")

@Serializable
data class ApiErrorEnvelope(val error: ApiErrorBody = ApiErrorBody())
