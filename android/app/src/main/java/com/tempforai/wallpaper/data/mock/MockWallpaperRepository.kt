package com.tempforai.wallpaper.data.mock

import com.tempforai.wallpaper.data.api.ApiException
import com.tempforai.wallpaper.data.api.ErrorCodes
import com.tempforai.wallpaper.data.api.TokenStore
import com.tempforai.wallpaper.data.model.AccessLevel
import com.tempforai.wallpaper.data.model.Asset
import com.tempforai.wallpaper.data.model.AssetRole
import com.tempforai.wallpaper.data.model.AuthResponse
import com.tempforai.wallpaper.data.model.Category
import com.tempforai.wallpaper.data.model.Comment
import com.tempforai.wallpaper.data.model.CreateWallpaperRequest
import com.tempforai.wallpaper.data.model.DownloadResponse
import com.tempforai.wallpaper.data.model.Earnings
import com.tempforai.wallpaper.data.model.FavoriteResponse
import com.tempforai.wallpaper.data.model.FollowResponse
import com.tempforai.wallpaper.data.model.GooglePurchaseRequest
import com.tempforai.wallpaper.data.model.LedgerEntry
import com.tempforai.wallpaper.data.model.LikeResponse
import com.tempforai.wallpaper.data.model.Me
import com.tempforai.wallpaper.data.model.Membership
import com.tempforai.wallpaper.data.model.Page
import com.tempforai.wallpaper.data.model.Purchase
import com.tempforai.wallpaper.data.model.PurchaseResult
import com.tempforai.wallpaper.data.model.StoreProducts
import com.tempforai.wallpaper.data.model.TagCount
import com.tempforai.wallpaper.data.model.UpdateMeRequest
import com.tempforai.wallpaper.data.model.UploadTicket
import com.tempforai.wallpaper.data.model.UserProfile
import com.tempforai.wallpaper.data.model.UserViewer
import com.tempforai.wallpaper.data.model.Wallpaper
import com.tempforai.wallpaper.data.model.WallpaperKind
import com.tempforai.wallpaper.data.model.WallpaperStatus
import com.tempforai.wallpaper.data.model.WallpaperViewer
import com.tempforai.wallpaper.data.repo.FeedQuery
import com.tempforai.wallpaper.data.repo.FeedTab
import com.tempforai.wallpaper.data.repo.WallpaperRepository
import java.time.Instant
import java.time.temporal.ChronoUnit
import java.util.UUID
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.RequestBody
import okio.blackholeSink
import okio.buffer

/**
 * In-memory backend used when no server URL is configured ("演示数据").
 * Behaves like the real API (auth required where the API requires it, cursor paging,
 * optimistic toggles return server counts) so the whole UI can be exercised offline.
 */
class MockWallpaperRepository(
    private val tokenStore: TokenStore,
    private val latencyMs: Long = 250,
    private val pageSize: Int = 12,
) : WallpaperRepository {

    override val isMock: Boolean = true

    private val mutex = Mutex()

    private val wallpapers: MutableList<Wallpaper> = MockData.wallpapers().toMutableList()
    private val uploads: MutableList<Wallpaper> = MockData.myUploads().toMutableList()
    private val comments = mutableMapOf<String, MutableList<Comment>>()
    private val liked = mutableSetOf<String>()
    private val favorited = mutableSetOf<String>()
    private val owned = mutableSetOf<String>()
    private val downloads = mutableListOf<String>()
    private val purchases = mutableListOf<Purchase>()
    private val followingIds = mutableSetOf(MockData.creators[0].id, MockData.creators[2].id)
    private var me: Me = Me(
        id = MockData.ME_ID,
        displayName = MockData.meProfile.displayName,
        avatarUrl = MockData.meProfile.avatarUrl,
        bio = MockData.meProfile.bio,
        email = "demo@example.com",
        phone = null,
        role = "user",
        membership = Membership(active = false),
        createdAt = MockData.meProfile.createdAt,
    )

    private val loggedIn: Boolean get() = !tokenStore.accessToken.isNullOrEmpty()

    private suspend fun simulateLatency() {
        if (latencyMs > 0) delay(latencyMs)
    }

    private fun requireAuth() {
        if (!loggedIn) throw ApiException(401, ErrorCodes.UNAUTHORIZED, "login required")
    }

    private fun notFound(): Nothing = throw ApiException(404, ErrorCodes.NOT_FOUND, "not found")

    private fun authResponse(): AuthResponse =
        AuthResponse(accessToken = "mock-access-${UUID.randomUUID()}", refreshToken = "mock-refresh", expiresIn = 3600, user = me)

    private fun <T> paginate(all: List<T>, cursor: String?): Page<T> {
        val start = cursor?.toIntOrNull()?.coerceAtLeast(0) ?: 0
        val end = (start + pageSize).coerceAtMost(all.size)
        val items = if (start >= all.size) emptyList() else all.subList(start, end).toList()
        val next = if (end < all.size) end.toString() else null
        return Page(items, next)
    }

    /** Adds viewer specific fields like the server does for the current token. */
    private fun decorate(w: Wallpaper): Wallpaper {
        val entitled = when (w.access) {
            AccessLevel.FREE -> true
            AccessLevel.MEMBERSHIP -> loggedIn && (me.membership.active || w.creator?.id == me.id)
            AccessLevel.PAID -> loggedIn && (w.id in owned || w.creator?.id == me.id)
        }
        val viewer = if (loggedIn) {
            WallpaperViewer(liked = w.id in liked, favorited = w.id in favorited, owned = w.id in owned, entitled = entitled)
        } else {
            WallpaperViewer(entitled = w.access == AccessLevel.FREE)
        }
        val commentCount = comments[w.id]?.size ?: w.stats.comments
        return w.copy(viewer = viewer, stats = w.stats.copy(comments = commentCount))
    }

    private fun findWallpaper(id: String): Wallpaper? =
        wallpapers.firstOrNull { it.id == id } ?: uploads.firstOrNull { it.id == id }

    private fun replaceWallpaper(updated: Wallpaper) {
        val i = wallpapers.indexOfFirst { it.id == updated.id }
        if (i >= 0) wallpapers[i] = updated
        val j = uploads.indexOfFirst { it.id == updated.id }
        if (j >= 0) uploads[j] = updated
    }

    // ---- Auth ----

    override suspend fun registerEmail(email: String, password: String, displayName: String): AuthResponse {
        simulateLatency()
        if (!email.contains('@')) throw ApiException(400, ErrorCodes.BAD_REQUEST, "invalid email")
        if (password.length < 8) throw ApiException(400, ErrorCodes.BAD_REQUEST, "password too short")
        mutex.withLock { me = me.copy(email = email, displayName = displayName.ifBlank { me.displayName }) }
        return authResponse()
    }

    override suspend fun loginEmail(email: String, password: String): AuthResponse {
        simulateLatency()
        if (!email.contains('@') || password.length < 8) {
            throw ApiException(401, ErrorCodes.UNAUTHORIZED, "invalid credentials")
        }
        mutex.withLock { me = me.copy(email = email) }
        return authResponse()
    }

    override suspend fun sendPhoneCode(phone: String): Int {
        simulateLatency()
        if (!phone.startsWith("+") || phone.length < 8) throw ApiException(400, ErrorCodes.BAD_REQUEST, "invalid phone")
        return 60
    }

    override suspend fun verifyPhone(phone: String, code: String): AuthResponse {
        simulateLatency()
        if (code.length != 6 || !code.all { it.isDigit() }) {
            throw ApiException(400, ErrorCodes.INVALID_CODE, "invalid code")
        }
        mutex.withLock { me = me.copy(phone = phone) }
        return authResponse()
    }

    override suspend fun logout(refreshToken: String) {
        simulateLatency()
    }

    // ---- Me ----

    override suspend fun me(): Me {
        simulateLatency()
        requireAuth()
        return mutex.withLock { me }
    }

    override suspend fun updateMe(request: UpdateMeRequest): Me {
        simulateLatency()
        requireAuth()
        return mutex.withLock {
            me = me.copy(
                displayName = request.displayName ?: me.displayName,
                bio = request.bio ?: me.bio,
                avatarUrl = request.avatarKey?.let { MockUrls.avatar(it.removePrefix("mock/").take(8)) } ?: me.avatarUrl,
            )
            me
        }
    }

    override suspend fun deleteAccount() {
        simulateLatency()
        requireAuth()
        mutex.withLock {
            liked.clear(); favorited.clear(); owned.clear(); downloads.clear(); purchases.clear(); uploads.clear()
            me = me.copy(membership = Membership(active = false))
        }
    }

    override suspend fun myWallpapers(status: WallpaperStatus?, cursor: String?): Page<Wallpaper> {
        simulateLatency()
        requireAuth()
        return mutex.withLock {
            paginate(uploads.filter { status == null || it.status == status }.map(::decorate), cursor)
        }
    }

    override suspend fun myFavorites(cursor: String?): Page<Wallpaper> = myList(cursor) { it.id in favorited }

    override suspend fun myLikes(cursor: String?): Page<Wallpaper> = myList(cursor) { it.id in liked }

    override suspend fun myDownloads(cursor: String?): Page<Wallpaper> {
        simulateLatency()
        requireAuth()
        return mutex.withLock {
            paginate(downloads.mapNotNull { id -> findWallpaper(id) }.map(::decorate), cursor)
        }
    }

    private suspend fun myList(cursor: String?, predicate: (Wallpaper) -> Boolean): Page<Wallpaper> {
        simulateLatency()
        requireAuth()
        return mutex.withLock { paginate(wallpapers.filter(predicate).map(::decorate), cursor) }
    }

    override suspend fun myPurchases(cursor: String?): Page<Purchase> {
        simulateLatency()
        requireAuth()
        return mutex.withLock { paginate(purchases.asReversed(), cursor) }
    }

    // ---- Discovery ----

    override suspend fun feed(query: FeedQuery, cursor: String?): Page<Wallpaper> {
        simulateLatency()
        if (query.tab == FeedTab.FOLLOWING) requireAuth()
        return mutex.withLock {
            var list = wallpapers.filter { it.status == WallpaperStatus.APPROVED }
            query.category?.let { slug -> list = list.filter { it.category?.slug == slug } }
            query.tag?.let { tag -> list = list.filter { tag in it.tags } }
            query.kind?.let { kind -> list = list.filter { it.kind == kind } }
            query.access?.let { access -> list = list.filter { it.access == access } }
            list = when (query.tab) {
                FeedTab.RECOMMENDED -> list.sortedBy { (it.id.hashCode() * 31) % 97 }
                FeedTab.LATEST -> list.sortedByDescending { it.createdAt.orEmpty() }
                FeedTab.POPULAR -> list.sortedByDescending { it.stats.likes }
                FeedTab.FOLLOWING -> list.filter { it.creator?.id in followingIds }
            }
            paginate(list.map(::decorate), cursor)
        }
    }

    override suspend fun search(q: String, kind: WallpaperKind?, cursor: String?): Page<Wallpaper> {
        simulateLatency()
        val needle = q.trim().lowercase()
        return mutex.withLock {
            val list = wallpapers.filter { w ->
                (kind == null || w.kind == kind) && (
                    needle.isEmpty() ||
                        w.title.lowercase().contains(needle) ||
                        w.description.lowercase().contains(needle) ||
                        w.tags.any { it.lowercase().contains(needle) } ||
                        w.creator?.displayName?.lowercase()?.contains(needle) == true
                    )
            }
            paginate(list.map(::decorate), cursor)
        }
    }

    override suspend fun searchUsers(q: String, cursor: String?): Page<UserProfile> {
        simulateLatency()
        val needle = q.trim().lowercase()
        return mutex.withLock {
            paginate(
                MockData.creators.filter { it.displayName.lowercase().contains(needle) }.map(::decorateUser),
                cursor,
            )
        }
    }

    override suspend fun categories(): List<Category> {
        simulateLatency()
        return MockData.categories
    }

    override suspend fun popularTags(limit: Int): List<TagCount> {
        simulateLatency()
        return mutex.withLock {
            wallpapers.flatMap { it.tags }
                .groupingBy { it }
                .eachCount()
                .map { (name, count) -> TagCount(name, count) }
                .sortedWith(compareByDescending<TagCount> { it.count }.thenBy { it.name })
                .take(limit)
        }
    }

    // ---- Wallpapers ----

    override suspend fun wallpaper(id: String): Wallpaper {
        simulateLatency()
        return mutex.withLock { findWallpaper(id)?.let(::decorate) } ?: notFound()
    }

    override suspend fun related(id: String, cursor: String?): Page<Wallpaper> {
        simulateLatency()
        return mutex.withLock {
            val source = findWallpaper(id) ?: notFound()
            val list = wallpapers.filter {
                it.id != id && (it.category?.id == source.category?.id || it.tags.any { t -> t in source.tags })
            }
            paginate(list.map(::decorate), cursor)
        }
    }

    override suspend fun download(id: String): DownloadResponse {
        simulateLatency()
        return mutex.withLock {
            val w = decorate(findWallpaper(id) ?: notFound())
            if (!w.viewer.entitled) {
                if (!loggedIn) throw ApiException(401, ErrorCodes.UNAUTHORIZED, "login required")
                throw ApiException(402, ErrorCodes.PAYMENT_REQUIRED, "payment required")
            }
            if (loggedIn) {
                downloads.remove(id)
                downloads.add(0, id)
            }
            replaceWallpaper(w.copy(stats = w.stats.copy(downloads = w.stats.downloads + 1)))
            val seed = "wp-" + wallpapers.indexOfFirst { it.id == id }.coerceAtLeast(0)
            val original = Asset(
                role = AssetRole.ORIGINAL,
                url = w.previewUrl?.substringBefore('?')?.let { "$it?w=${w.width}&h=${w.height}" }
                    ?: MockUrls.gradient(seed, w.width, w.height),
                contentType = "image/jpeg",
                width = w.width,
                height = w.height,
            )
            val assets = buildList<Asset> {
                when (w.kind) {
                    WallpaperKind.LIVE -> {
                        add(Asset(AssetRole.VIDEO, MockUrls.SAMPLE_VIDEO, "video/mp4", w.width, w.height, null, w.durationMs))
                        add(original.copy(role = AssetRole.THUMBNAIL))
                    }
                    WallpaperKind.DYNAMIC -> {
                        add(original.copy(role = AssetRole.PREVIEW))
                    }
                    WallpaperKind.STATIC -> add(original)
                }
            }
            DownloadResponse(assets = assets, expiresAt = Instant.now().plus(1, ChronoUnit.HOURS).toString())
        }
    }

    override suspend fun setLiked(id: String, liked: Boolean): LikeResponse {
        simulateLatency()
        requireAuth()
        return mutex.withLock {
            val w = findWallpaper(id) ?: notFound()
            val changed = if (liked) this.liked.add(id) else this.liked.remove(id)
            val delta = if (!changed) 0 else if (liked) 1 else -1
            val count = (w.stats.likes + delta).coerceAtLeast(0)
            replaceWallpaper(w.copy(stats = w.stats.copy(likes = count)))
            LikeResponse(liked = liked, likes = count)
        }
    }

    override suspend fun setFavorited(id: String, favorited: Boolean): FavoriteResponse {
        simulateLatency()
        requireAuth()
        return mutex.withLock {
            val w = findWallpaper(id) ?: notFound()
            val changed = if (favorited) this.favorited.add(id) else this.favorited.remove(id)
            val delta = if (!changed) 0 else if (favorited) 1 else -1
            val count = (w.stats.favorites + delta).coerceAtLeast(0)
            replaceWallpaper(w.copy(stats = w.stats.copy(favorites = count)))
            FavoriteResponse(favorited = favorited, favorites = count)
        }
    }

    private fun commentList(wallpaperId: String): MutableList<Comment> =
        comments.getOrPut(wallpaperId) { MockData.commentsFor(wallpaperId).toMutableList() }

    override suspend fun comments(id: String, cursor: String?): Page<Comment> {
        simulateLatency()
        return mutex.withLock {
            val list = commentList(id).map { it.copy(canDelete = loggedIn && it.user?.id == me.id) }
            paginate(list, cursor)
        }
    }

    override suspend fun postComment(id: String, body: String, parentId: String?): Comment {
        simulateLatency()
        requireAuth()
        val text = body.trim()
        if (text.isEmpty() || text.length > 500) throw ApiException(400, ErrorCodes.BAD_REQUEST, "comment length")
        return mutex.withLock {
            if (findWallpaper(id) == null) notFound()
            val comment = Comment(
                id = UUID.randomUUID().toString(),
                wallpaperId = id,
                parentId = parentId,
                body = text,
                user = MockData.meProfile.toSummary().copy(displayName = me.displayName, avatarUrl = me.avatarUrl),
                createdAt = Instant.now().toString(),
                canDelete = true,
            )
            commentList(id).add(0, comment)
            comment
        }
    }

    override suspend fun deleteComment(commentId: String) {
        simulateLatency()
        requireAuth()
        mutex.withLock {
            val list = comments.values.firstOrNull { l -> l.any { it.id == commentId } } ?: notFound()
            val comment = list.first { it.id == commentId }
            if (comment.user?.id != me.id) throw ApiException(403, ErrorCodes.FORBIDDEN, "forbidden")
            list.remove(comment)
        }
    }

    override suspend fun report(targetType: String, targetId: String, reason: String) {
        simulateLatency()
        requireAuth()
    }

    // ---- Publishing ----

    override suspend fun createUpload(filename: String, contentType: String, sizeBytes: Long, role: String): UploadTicket {
        simulateLatency()
        requireAuth()
        val allowed = setOf("image/jpeg", "image/png", "image/heic", "image/webp", "video/mp4", "video/quicktime")
        if (contentType !in allowed) throw ApiException(400, ErrorCodes.BAD_REQUEST, "unsupported type")
        val key = "mock/${UUID.randomUUID()}/$filename"
        return UploadTicket(
            key = key,
            uploadUrl = "mock://upload/$key",
            method = "PUT",
            headers = mapOf("Content-Type" to contentType),
        )
    }

    override suspend fun upload(ticket: UploadTicket, body: RequestBody) {
        // Stream the body into nothing so progress callbacks still fire.
        val sink = blackholeSink().buffer()
        body.writeTo(sink)
        sink.close()
        simulateLatency()
    }

    override suspend fun createWallpaper(request: CreateWallpaperRequest): Wallpaper {
        simulateLatency()
        requireAuth()
        if (request.title.isBlank()) throw ApiException(400, ErrorCodes.BAD_REQUEST, "title required")
        if (request.assets.none { it.role == AssetRole.THUMBNAIL }) {
            throw ApiException(400, ErrorCodes.BAD_REQUEST, "thumbnail required")
        }
        val main = request.assets.firstOrNull { it.role == AssetRole.ORIGINAL || it.role == AssetRole.VIDEO }
            ?: throw ApiException(400, ErrorCodes.BAD_REQUEST, "original or video required")
        val w = main.width ?: 1080
        val h = main.height ?: 1920
        val seed = "upload-" + main.key.hashCode()
        return mutex.withLock {
            val wallpaper = Wallpaper(
                id = UUID.randomUUID().toString(),
                title = request.title,
                description = request.description,
                kind = request.kind,
                status = WallpaperStatus.PENDING,
                access = request.access,
                price = request.priceTier?.let { MockData.price(it) },
                width = w,
                height = h,
                durationMs = main.durationMs,
                thumbnailUrl = MockUrls.gradient(seed, (w / 4).coerceAtLeast(1), (h / 4).coerceAtLeast(1)),
                previewUrl = MockUrls.gradient(seed, (w / 2).coerceAtLeast(1), (h / 2).coerceAtLeast(1)),
                category = MockData.categories.firstOrNull { it.id == request.categoryId },
                tags = request.tags,
                creator = MockData.meProfile.toSummary().copy(displayName = me.displayName, avatarUrl = me.avatarUrl),
                createdAt = Instant.now().toString(),
            )
            uploads.add(0, wallpaper)
            decorate(wallpaper)
        }
    }

    override suspend fun deleteWallpaper(id: String) {
        simulateLatency()
        requireAuth()
        mutex.withLock {
            if (!uploads.removeAll { it.id == id }) throw ApiException(403, ErrorCodes.FORBIDDEN, "forbidden")
        }
    }

    // ---- Social ----

    private fun decorateUser(user: UserProfile): UserProfile = user.copy(
        viewer = UserViewer(following = loggedIn && user.id in followingIds, isSelf = loggedIn && user.id == me.id),
        stats = user.stats.copy(
            followers = user.stats.followers + if (loggedIn && user.id in followingIds) 1 else 0,
        ),
    )

    private fun profileOf(id: String): UserProfile? = when (id) {
        me.id -> MockData.meProfile.copy(displayName = me.displayName, avatarUrl = me.avatarUrl, bio = me.bio)
        else -> MockData.creators.firstOrNull { it.id == id }
    }

    override suspend fun user(id: String): UserProfile {
        simulateLatency()
        return mutex.withLock { profileOf(id)?.let(::decorateUser) } ?: notFound()
    }

    override suspend fun userWallpapers(id: String, cursor: String?): Page<Wallpaper> {
        simulateLatency()
        return mutex.withLock {
            paginate(wallpapers.filter { it.creator?.id == id && it.status == WallpaperStatus.APPROVED }.map(::decorate), cursor)
        }
    }

    override suspend fun followers(id: String, cursor: String?): Page<UserProfile> {
        simulateLatency()
        return mutex.withLock {
            val list = MockData.creators.filter { it.id != id }.take(3).map(::decorateUser)
            paginate(list, cursor)
        }
    }

    override suspend fun following(id: String, cursor: String?): Page<UserProfile> {
        simulateLatency()
        return mutex.withLock {
            val list = if (id == me.id) {
                MockData.creators.filter { it.id in followingIds }
            } else {
                MockData.creators.filter { it.id != id }.takeLast(2)
            }
            paginate(list.map(::decorateUser), cursor)
        }
    }

    override suspend fun setFollowing(id: String, follow: Boolean): FollowResponse {
        simulateLatency()
        requireAuth()
        return mutex.withLock {
            val user = profileOf(id) ?: notFound()
            if (id == me.id) throw ApiException(400, ErrorCodes.BAD_REQUEST, "cannot follow yourself")
            if (follow) followingIds.add(id) else followingIds.remove(id)
            FollowResponse(following = follow, followers = decorateUser(user).stats.followers)
        }
    }

    // ---- Store ----

    override suspend fun storeProducts(): StoreProducts {
        simulateLatency()
        return MockData.storeProducts
    }

    override suspend fun verifyGooglePurchase(request: GooglePurchaseRequest): PurchaseResult =
        mockPurchase(request.productId, request.wallpaperId)

    override suspend fun mockPurchase(productId: String, wallpaperId: String?): PurchaseResult {
        simulateLatency()
        requireAuth()
        return mutex.withLock {
            val products = MockData.storeProducts
            val membership = products.memberships.firstOrNull { it.googleProductId == productId || it.id == productId }
            val tier = products.tiers.firstOrNull { it.googleProductId == productId || it.id == productId }
            val now = Instant.now()
            val purchase = when {
                membership != null -> {
                    val days = if (membership.period == "P1Y") 365L else 30L
                    val expires = now.plus(days, ChronoUnit.DAYS).toString()
                    me = me.copy(membership = Membership(active = true, expiresAt = expires, productId = productId))
                    Purchase(
                        id = UUID.randomUUID().toString(), store = "mock", productId = productId, wallpaperId = null,
                        kind = "membership", amountCents = membership.amountCents, currency = membership.currency,
                        status = "active", purchasedAt = now.toString(), expiresAt = expires,
                    )
                }
                tier != null -> {
                    val id = wallpaperId ?: throw ApiException(400, ErrorCodes.BAD_REQUEST, "wallpaper_id required")
                    if (findWallpaper(id) == null) notFound()
                    owned.add(id)
                    Purchase(
                        id = UUID.randomUUID().toString(), store = "mock", productId = productId, wallpaperId = id,
                        kind = "wallpaper", amountCents = tier.amountCents, currency = tier.currency,
                        status = "active", purchasedAt = now.toString(),
                    )
                }
                else -> throw ApiException(400, ErrorCodes.BAD_REQUEST, "unknown product")
            }
            purchases.add(purchase)
            PurchaseResult(purchase = purchase, me = me)
        }
    }

    override suspend fun earnings(cursor: String?): Earnings {
        simulateLatency()
        requireAuth()
        val entries = (1..5).map { i ->
            LedgerEntry(
                id = "le-$i",
                source = if (i % 2 == 0) "membership_pool" else "sale",
                wallpaperId = wallpapers.getOrNull(i)?.id,
                grossCents = 600L * i,
                storeFeeCents = 90L * i,
                platformFeeCents = 150L * i,
                creatorCents = 360L * i,
                status = if (i <= 2) "pending" else "paid",
                createdAt = MockData.timeAgo(i * 48L),
            )
        }
        return Earnings(
            currency = "CNY",
            pendingCents = entries.filter { it.status == "pending" }.sumOf { it.creatorCents },
            paidCents = entries.filter { it.status == "paid" }.sumOf { it.creatorCents },
            entries = paginate(entries, cursor),
        )
    }

    override suspend fun healthCheck(): Boolean = true
}
