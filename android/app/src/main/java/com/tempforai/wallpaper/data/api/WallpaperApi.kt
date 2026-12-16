package com.tempforai.wallpaper.data.api

import com.tempforai.wallpaper.data.model.AuthResponse
import com.tempforai.wallpaper.data.model.Category
import com.tempforai.wallpaper.data.model.Comment
import com.tempforai.wallpaper.data.model.CreateCommentRequest
import com.tempforai.wallpaper.data.model.CreateWallpaperRequest
import com.tempforai.wallpaper.data.model.DownloadRequest
import com.tempforai.wallpaper.data.model.DownloadResponse
import com.tempforai.wallpaper.data.model.Earnings
import com.tempforai.wallpaper.data.model.EmailLoginRequest
import com.tempforai.wallpaper.data.model.EmailRegisterRequest
import com.tempforai.wallpaper.data.model.FavoriteResponse
import com.tempforai.wallpaper.data.model.FollowResponse
import com.tempforai.wallpaper.data.model.GooglePurchaseRequest
import com.tempforai.wallpaper.data.model.HealthResponse
import com.tempforai.wallpaper.data.model.ItemsResponse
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
import com.tempforai.wallpaper.data.model.SendCodeResponse
import com.tempforai.wallpaper.data.model.StoreProducts
import com.tempforai.wallpaper.data.model.TagCount
import com.tempforai.wallpaper.data.model.UpdateMeRequest
import com.tempforai.wallpaper.data.model.UpdateWallpaperRequest
import com.tempforai.wallpaper.data.model.UploadRequest
import com.tempforai.wallpaper.data.model.UploadTicket
import com.tempforai.wallpaper.data.model.UserProfile
import com.tempforai.wallpaper.data.model.Wallpaper
import retrofit2.Response
import retrofit2.http.Body
import retrofit2.http.DELETE
import retrofit2.http.GET
import retrofit2.http.PATCH
import retrofit2.http.POST
import retrofit2.http.Path
import retrofit2.http.Query

/**
 * Retrofit description of docs/api.md. The base URL is the server root (no `/v1`),
 * so `/healthz` can be reached too. Null query parameters are omitted by Retrofit.
 */
interface WallpaperApi {

    @GET("healthz")
    suspend fun health(): HealthResponse

    // ---- Auth ----

    @POST("v1/auth/email/register")
    suspend fun registerEmail(@Body body: EmailRegisterRequest): AuthResponse

    @POST("v1/auth/email/login")
    suspend fun loginEmail(@Body body: EmailLoginRequest): AuthResponse

    @POST("v1/auth/phone/send-code")
    suspend fun sendPhoneCode(@Body body: PhoneSendCodeRequest): SendCodeResponse

    @POST("v1/auth/phone/verify")
    suspend fun verifyPhone(@Body body: PhoneVerifyRequest): AuthResponse

    @POST("v1/auth/refresh")
    suspend fun refresh(@Body body: RefreshRequest): AuthResponse

    @POST("v1/auth/logout")
    suspend fun logout(@Body body: RefreshRequest): Response<Unit>

    // ---- Me ----

    @GET("v1/me")
    suspend fun me(): Me

    @PATCH("v1/me")
    suspend fun updateMe(@Body body: UpdateMeRequest): Me

    @DELETE("v1/me")
    suspend fun deleteMe(): Response<Unit>

    @GET("v1/me/wallpapers")
    suspend fun myWallpapers(
        @Query("status") status: String?,
        @Query("cursor") cursor: String?,
        @Query("limit") limit: Int?,
    ): Page<Wallpaper>

    @GET("v1/me/favorites")
    suspend fun myFavorites(@Query("cursor") cursor: String?, @Query("limit") limit: Int?): Page<Wallpaper>

    @GET("v1/me/likes")
    suspend fun myLikes(@Query("cursor") cursor: String?, @Query("limit") limit: Int?): Page<Wallpaper>

    @GET("v1/me/downloads")
    suspend fun myDownloads(@Query("cursor") cursor: String?, @Query("limit") limit: Int?): Page<Wallpaper>

    @GET("v1/me/purchases")
    suspend fun myPurchases(@Query("cursor") cursor: String?, @Query("limit") limit: Int?): Page<Purchase>

    // ---- Feed and discovery ----

    @GET("v1/feed")
    suspend fun feed(
        @Query("tab") tab: String,
        @Query("category") category: String?,
        @Query("tag") tag: String?,
        @Query("kind") kind: String?,
        @Query("access") access: String?,
        @Query("cursor") cursor: String?,
        @Query("limit") limit: Int?,
    ): Page<Wallpaper>

    @GET("v1/search")
    suspend fun search(
        @Query("q") q: String,
        @Query("kind") kind: String?,
        @Query("cursor") cursor: String?,
        @Query("limit") limit: Int?,
    ): Page<Wallpaper>

    @GET("v1/search/users")
    suspend fun searchUsers(
        @Query("q") q: String,
        @Query("cursor") cursor: String?,
        @Query("limit") limit: Int?,
    ): Page<UserProfile>

    @GET("v1/categories")
    suspend fun categories(): ItemsResponse<Category>

    @GET("v1/tags/popular")
    suspend fun popularTags(@Query("limit") limit: Int): ItemsResponse<TagCount>

    // ---- Wallpapers ----

    @GET("v1/wallpapers/{id}")
    suspend fun wallpaper(@Path("id") id: String): Wallpaper

    @GET("v1/wallpapers/{id}/related")
    suspend fun related(
        @Path("id") id: String,
        @Query("cursor") cursor: String?,
        @Query("limit") limit: Int?,
    ): Page<Wallpaper>

    @POST("v1/wallpapers/{id}/download")
    suspend fun download(@Path("id") id: String, @Body body: DownloadRequest): DownloadResponse

    @POST("v1/wallpapers/{id}/like")
    suspend fun like(@Path("id") id: String): LikeResponse

    @DELETE("v1/wallpapers/{id}/like")
    suspend fun unlike(@Path("id") id: String): LikeResponse

    @POST("v1/wallpapers/{id}/favorite")
    suspend fun favorite(@Path("id") id: String): FavoriteResponse

    @DELETE("v1/wallpapers/{id}/favorite")
    suspend fun unfavorite(@Path("id") id: String): FavoriteResponse

    @GET("v1/wallpapers/{id}/comments")
    suspend fun comments(
        @Path("id") id: String,
        @Query("cursor") cursor: String?,
        @Query("limit") limit: Int?,
    ): Page<Comment>

    @POST("v1/wallpapers/{id}/comments")
    suspend fun postComment(@Path("id") id: String, @Body body: CreateCommentRequest): Comment

    @DELETE("v1/comments/{id}")
    suspend fun deleteComment(@Path("id") id: String): Response<Unit>

    @POST("v1/reports")
    suspend fun report(@Body body: ReportRequest): Response<Unit>

    // ---- Publishing ----

    @POST("v1/uploads")
    suspend fun createUpload(@Body body: UploadRequest): UploadTicket

    @POST("v1/wallpapers")
    suspend fun createWallpaper(@Body body: CreateWallpaperRequest): Wallpaper

    @PATCH("v1/wallpapers/{id}")
    suspend fun updateWallpaper(@Path("id") id: String, @Body body: UpdateWallpaperRequest): Wallpaper

    @DELETE("v1/wallpapers/{id}")
    suspend fun deleteWallpaper(@Path("id") id: String): Response<Unit>

    // ---- Social ----

    @GET("v1/users/{id}")
    suspend fun user(@Path("id") id: String): UserProfile

    @GET("v1/users/{id}/wallpapers")
    suspend fun userWallpapers(
        @Path("id") id: String,
        @Query("cursor") cursor: String?,
        @Query("limit") limit: Int?,
    ): Page<Wallpaper>

    @GET("v1/users/{id}/followers")
    suspend fun followers(
        @Path("id") id: String,
        @Query("cursor") cursor: String?,
        @Query("limit") limit: Int?,
    ): Page<UserProfile>

    @GET("v1/users/{id}/following")
    suspend fun following(
        @Path("id") id: String,
        @Query("cursor") cursor: String?,
        @Query("limit") limit: Int?,
    ): Page<UserProfile>

    @POST("v1/users/{id}/follow")
    suspend fun follow(@Path("id") id: String): FollowResponse

    @DELETE("v1/users/{id}/follow")
    suspend fun unfollow(@Path("id") id: String): FollowResponse

    // ---- Store and payments ----

    @GET("v1/store/products")
    suspend fun storeProducts(): StoreProducts

    @POST("v1/purchases/google")
    suspend fun verifyGooglePurchase(@Body body: GooglePurchaseRequest): PurchaseResult

    @POST("v1/purchases/mock")
    suspend fun mockPurchase(@Body body: MockPurchaseRequest): PurchaseResult

    // ---- Creator ----

    @GET("v1/creator/earnings")
    suspend fun earnings(@Query("cursor") cursor: String?, @Query("limit") limit: Int?): Earnings
}
