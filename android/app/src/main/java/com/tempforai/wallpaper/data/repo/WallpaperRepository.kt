package com.tempforai.wallpaper.data.repo

import com.tempforai.wallpaper.data.model.AccessLevel
import com.tempforai.wallpaper.data.model.AuthResponse
import com.tempforai.wallpaper.data.model.Category
import com.tempforai.wallpaper.data.model.Comment
import com.tempforai.wallpaper.data.model.CreateWallpaperRequest
import com.tempforai.wallpaper.data.model.DownloadResponse
import com.tempforai.wallpaper.data.model.Earnings
import com.tempforai.wallpaper.data.model.FavoriteResponse
import com.tempforai.wallpaper.data.model.FollowResponse
import com.tempforai.wallpaper.data.model.GooglePurchaseRequest
import com.tempforai.wallpaper.data.model.LikeResponse
import com.tempforai.wallpaper.data.model.Me
import com.tempforai.wallpaper.data.model.Page
import com.tempforai.wallpaper.data.model.Purchase
import com.tempforai.wallpaper.data.model.PurchaseResult
import com.tempforai.wallpaper.data.model.StoreProducts
import com.tempforai.wallpaper.data.model.TagCount
import com.tempforai.wallpaper.data.model.UpdateMeRequest
import com.tempforai.wallpaper.data.model.UploadTicket
import com.tempforai.wallpaper.data.model.UserProfile
import com.tempforai.wallpaper.data.model.Wallpaper
import com.tempforai.wallpaper.data.model.WallpaperKind
import com.tempforai.wallpaper.data.model.WallpaperStatus
import okhttp3.RequestBody

enum class FeedTab(val wire: String) {
    RECOMMENDED("recommended"),
    LATEST("latest"),
    POPULAR("popular"),
    FOLLOWING("following"),
}

data class FeedQuery(
    val tab: FeedTab = FeedTab.RECOMMENDED,
    val category: String? = null,
    val tag: String? = null,
    val kind: WallpaperKind? = null,
    val access: AccessLevel? = null,
)

/**
 * Everything the app needs from the backend. All functions throw
 * [com.tempforai.wallpaper.data.api.ApiException] on failure.
 */
interface WallpaperRepository {
    /** True for the in-memory demo implementation. */
    val isMock: Boolean

    // Auth
    suspend fun registerEmail(email: String, password: String, displayName: String): AuthResponse
    suspend fun loginEmail(email: String, password: String): AuthResponse
    /** Returns the number of seconds before another code may be requested. */
    suspend fun sendPhoneCode(phone: String): Int
    suspend fun verifyPhone(phone: String, code: String): AuthResponse
    suspend fun logout(refreshToken: String)

    // Me
    suspend fun me(): Me
    suspend fun updateMe(request: UpdateMeRequest): Me
    suspend fun deleteAccount()
    suspend fun myWallpapers(status: WallpaperStatus?, cursor: String?): Page<Wallpaper>
    suspend fun myFavorites(cursor: String?): Page<Wallpaper>
    suspend fun myLikes(cursor: String?): Page<Wallpaper>
    suspend fun myDownloads(cursor: String?): Page<Wallpaper>
    suspend fun myPurchases(cursor: String?): Page<Purchase>

    // Discovery
    suspend fun feed(query: FeedQuery, cursor: String?): Page<Wallpaper>
    suspend fun search(q: String, kind: WallpaperKind?, cursor: String?): Page<Wallpaper>
    suspend fun searchUsers(q: String, cursor: String?): Page<UserProfile>
    suspend fun categories(): List<Category>
    suspend fun popularTags(limit: Int = 30): List<TagCount>

    // Wallpapers
    suspend fun wallpaper(id: String): Wallpaper
    suspend fun related(id: String, cursor: String?): Page<Wallpaper>
    suspend fun download(id: String): DownloadResponse
    suspend fun setLiked(id: String, liked: Boolean): LikeResponse
    suspend fun setFavorited(id: String, favorited: Boolean): FavoriteResponse
    suspend fun comments(id: String, cursor: String?): Page<Comment>
    suspend fun postComment(id: String, body: String, parentId: String?): Comment
    suspend fun deleteComment(commentId: String)
    suspend fun report(targetType: String, targetId: String, reason: String)

    // Publishing
    suspend fun createUpload(filename: String, contentType: String, sizeBytes: Long, role: String): UploadTicket
    /** PUTs [body] to the presigned URL of [ticket]. */
    suspend fun upload(ticket: UploadTicket, body: RequestBody)
    suspend fun createWallpaper(request: CreateWallpaperRequest): Wallpaper
    suspend fun deleteWallpaper(id: String)

    // Social
    suspend fun user(id: String): UserProfile
    suspend fun userWallpapers(id: String, cursor: String?): Page<Wallpaper>
    suspend fun followers(id: String, cursor: String?): Page<UserProfile>
    suspend fun following(id: String, cursor: String?): Page<UserProfile>
    suspend fun setFollowing(id: String, follow: Boolean): FollowResponse

    // Store
    suspend fun storeProducts(): StoreProducts
    suspend fun verifyGooglePurchase(request: GooglePurchaseRequest): PurchaseResult
    suspend fun mockPurchase(productId: String, wallpaperId: String?): PurchaseResult
    suspend fun earnings(cursor: String?): Earnings

    /** GET /healthz; true when the server answers `{"status":"ok"}`. */
    suspend fun healthCheck(): Boolean
}
