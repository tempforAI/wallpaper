package com.tempforai.wallpaper.data.repo

import com.tempforai.wallpaper.data.api.ApiClient
import com.tempforai.wallpaper.data.api.ApiException
import com.tempforai.wallpaper.data.api.ErrorCodes
import com.tempforai.wallpaper.data.api.apiCall
import com.tempforai.wallpaper.data.api.requireSuccess
import com.tempforai.wallpaper.data.model.AuthResponse
import com.tempforai.wallpaper.data.model.Category
import com.tempforai.wallpaper.data.model.Comment
import com.tempforai.wallpaper.data.model.CreateCommentRequest
import com.tempforai.wallpaper.data.model.CreateWallpaperRequest
import com.tempforai.wallpaper.data.model.DownloadRequest
import com.tempforai.wallpaper.data.model.DownloadResponse
import com.tempforai.wallpaper.data.model.EmailLoginRequest
import com.tempforai.wallpaper.data.model.EmailRegisterRequest
import com.tempforai.wallpaper.data.model.Earnings
import com.tempforai.wallpaper.data.model.FavoriteResponse
import com.tempforai.wallpaper.data.model.FollowResponse
import com.tempforai.wallpaper.data.model.GooglePurchaseRequest
import com.tempforai.wallpaper.data.model.LikeResponse
import com.tempforai.wallpaper.data.model.Me
import com.tempforai.wallpaper.data.model.MockPurchaseRequest
import com.tempforai.wallpaper.data.model.Page
import com.tempforai.wallpaper.data.model.PhoneSendCodeRequest
import com.tempforai.wallpaper.data.model.PhoneVerifyRequest
import com.tempforai.wallpaper.data.model.Purchase
import com.tempforai.wallpaper.data.model.PurchaseResult
import com.tempforai.wallpaper.data.model.RefreshRequest
import com.tempforai.wallpaper.data.model.ReportRequest
import com.tempforai.wallpaper.data.model.StoreProducts
import com.tempforai.wallpaper.data.model.TagCount
import com.tempforai.wallpaper.data.model.UpdateMeRequest
import com.tempforai.wallpaper.data.model.UploadRequest
import com.tempforai.wallpaper.data.model.UploadTicket
import com.tempforai.wallpaper.data.model.UserProfile
import com.tempforai.wallpaper.data.model.Wallpaper
import com.tempforai.wallpaper.data.model.WallpaperKind
import com.tempforai.wallpaper.data.model.WallpaperStatus
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.Request
import okhttp3.RequestBody

class RemoteWallpaperRepository(
    private val client: ApiClient,
    private val pageSize: Int = DEFAULT_PAGE_SIZE,
) : WallpaperRepository {

    private val api get() = client.api

    override val isMock: Boolean = false

    override suspend fun registerEmail(email: String, password: String, displayName: String): AuthResponse =
        apiCall { api.registerEmail(EmailRegisterRequest(email, password, displayName)) }

    override suspend fun loginEmail(email: String, password: String): AuthResponse =
        apiCall { api.loginEmail(EmailLoginRequest(email, password)) }

    override suspend fun sendPhoneCode(phone: String): Int =
        apiCall { api.sendPhoneCode(PhoneSendCodeRequest(phone)) }.retryAfter

    override suspend fun verifyPhone(phone: String, code: String): AuthResponse =
        apiCall { api.verifyPhone(PhoneVerifyRequest(phone, code)) }

    override suspend fun logout(refreshToken: String) =
        apiCall { api.logout(RefreshRequest(refreshToken)).requireSuccess() }

    override suspend fun me(): Me = apiCall { api.me() }

    override suspend fun updateMe(request: UpdateMeRequest): Me = apiCall { api.updateMe(request) }

    override suspend fun deleteAccount() = apiCall { api.deleteMe().requireSuccess() }

    override suspend fun myWallpapers(status: WallpaperStatus?, cursor: String?): Page<Wallpaper> =
        apiCall { api.myWallpapers(status?.wire, cursor, pageSize) }

    override suspend fun myFavorites(cursor: String?): Page<Wallpaper> =
        apiCall { api.myFavorites(cursor, pageSize) }

    override suspend fun myLikes(cursor: String?): Page<Wallpaper> =
        apiCall { api.myLikes(cursor, pageSize) }

    override suspend fun myDownloads(cursor: String?): Page<Wallpaper> =
        apiCall { api.myDownloads(cursor, pageSize) }

    override suspend fun myPurchases(cursor: String?): Page<Purchase> =
        apiCall { api.myPurchases(cursor, pageSize) }

    override suspend fun feed(query: FeedQuery, cursor: String?): Page<Wallpaper> = apiCall {
        api.feed(
            tab = query.tab.wire,
            category = query.category,
            tag = query.tag,
            kind = query.kind?.wire,
            access = query.access?.wire,
            cursor = cursor,
            limit = pageSize,
        )
    }

    override suspend fun search(q: String, kind: WallpaperKind?, cursor: String?): Page<Wallpaper> =
        apiCall { api.search(q, kind?.wire, cursor, pageSize) }

    override suspend fun searchUsers(q: String, cursor: String?): Page<UserProfile> =
        apiCall { api.searchUsers(q, cursor, pageSize) }

    override suspend fun categories(): List<Category> = apiCall { api.categories() }.items

    override suspend fun popularTags(limit: Int): List<TagCount> = apiCall { api.popularTags(limit) }.items

    override suspend fun wallpaper(id: String): Wallpaper = apiCall { api.wallpaper(id) }

    override suspend fun related(id: String, cursor: String?): Page<Wallpaper> =
        apiCall { api.related(id, cursor, pageSize) }

    override suspend fun download(id: String): DownloadResponse =
        apiCall { api.download(id, DownloadRequest(platform = "android")) }

    override suspend fun setLiked(id: String, liked: Boolean): LikeResponse =
        apiCall { if (liked) api.like(id) else api.unlike(id) }

    override suspend fun setFavorited(id: String, favorited: Boolean): FavoriteResponse =
        apiCall { if (favorited) api.favorite(id) else api.unfavorite(id) }

    override suspend fun comments(id: String, cursor: String?): Page<Comment> =
        apiCall { api.comments(id, cursor, pageSize) }

    override suspend fun postComment(id: String, body: String, parentId: String?): Comment =
        apiCall { api.postComment(id, CreateCommentRequest(body = body, parentId = parentId)) }

    override suspend fun deleteComment(commentId: String) =
        apiCall { api.deleteComment(commentId).requireSuccess() }

    override suspend fun report(targetType: String, targetId: String, reason: String) =
        apiCall { api.report(ReportRequest(targetType, targetId, reason)).requireSuccess() }

    override suspend fun createUpload(
        filename: String,
        contentType: String,
        sizeBytes: Long,
        role: String,
    ): UploadTicket = apiCall { api.createUpload(UploadRequest(filename, contentType, sizeBytes, role)) }

    override suspend fun upload(ticket: UploadTicket, body: RequestBody) = withContext(Dispatchers.IO) {
        val request = Request.Builder()
            .url(ticket.uploadUrl)
            .method(ticket.method.ifBlank { "PUT" }.uppercase(), body)
            .apply { ticket.headers.forEach { (name, value) -> header(name, value) } }
            .build()
        try {
            client.plainClient.newCall(request).execute().use { response ->
                if (!response.isSuccessful) {
                    throw ApiException(response.code, ErrorCodes.INTERNAL, "upload failed: HTTP ${response.code}")
                }
            }
        } catch (e: IOException) {
            throw ApiException(0, ErrorCodes.NETWORK, e.message.orEmpty())
        }
    }

    override suspend fun createWallpaper(request: CreateWallpaperRequest): Wallpaper =
        apiCall { api.createWallpaper(request) }

    override suspend fun deleteWallpaper(id: String) = apiCall { api.deleteWallpaper(id).requireSuccess() }

    override suspend fun user(id: String): UserProfile = apiCall { api.user(id) }

    override suspend fun userWallpapers(id: String, cursor: String?): Page<Wallpaper> =
        apiCall { api.userWallpapers(id, cursor, pageSize) }

    override suspend fun followers(id: String, cursor: String?): Page<UserProfile> =
        apiCall { api.followers(id, cursor, pageSize) }

    override suspend fun following(id: String, cursor: String?): Page<UserProfile> =
        apiCall { api.following(id, cursor, pageSize) }

    override suspend fun setFollowing(id: String, follow: Boolean): FollowResponse =
        apiCall { if (follow) api.follow(id) else api.unfollow(id) }

    override suspend fun storeProducts(): StoreProducts = apiCall { api.storeProducts() }

    override suspend fun verifyGooglePurchase(request: GooglePurchaseRequest): PurchaseResult =
        apiCall { api.verifyGooglePurchase(request) }

    override suspend fun mockPurchase(productId: String, wallpaperId: String?): PurchaseResult =
        apiCall { api.mockPurchase(MockPurchaseRequest(productId, wallpaperId)) }

    override suspend fun earnings(cursor: String?): Earnings = apiCall { api.earnings(cursor, pageSize) }

    override suspend fun healthCheck(): Boolean = apiCall { api.health() }.status == "ok"

    companion object {
        const val DEFAULT_PAGE_SIZE = 20
    }
}
