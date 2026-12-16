package com.tempforai.wallpaper.ui.detail

import android.app.Activity
import android.content.Intent
import androidx.lifecycle.viewModelScope
import com.tempforai.wallpaper.AppContainer
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.billing.OfferType
import com.tempforai.wallpaper.billing.PurchaseOutcome
import com.tempforai.wallpaper.data.api.ApiException
import com.tempforai.wallpaper.data.api.ErrorCodes
import com.tempforai.wallpaper.data.model.AccessLevel
import com.tempforai.wallpaper.data.model.Comment
import com.tempforai.wallpaper.data.model.ReportTarget
import com.tempforai.wallpaper.data.model.UserProfile
import com.tempforai.wallpaper.data.model.Wallpaper
import com.tempforai.wallpaper.data.model.WallpaperKind
import com.tempforai.wallpaper.data.paging.Paginator
import com.tempforai.wallpaper.data.paging.PagingState
import com.tempforai.wallpaper.data.repo.WallpaperRepository
import com.tempforai.wallpaper.ui.common.BaseViewModel
import com.tempforai.wallpaper.ui.common.UiText
import com.tempforai.wallpaper.wallpaper.ApplyTarget
import com.tempforai.wallpaper.wallpaper.LiveApplyResult
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

enum class BusyAction { APPLYING, SAVING, DOWNLOADING_VIDEO, PURCHASING }

data class DetailUiState(
    val wallpaper: Wallpaper? = null,
    val loading: Boolean = true,
    val error: Throwable? = null,
    val creator: UserProfile? = null,
    val related: List<Wallpaper> = emptyList(),
    val busy: BusyAction? = null,
    val progress: Float? = null,
    val followBusy: Boolean = false,
)

sealed interface DetailEvent {
    data object RequireLogin : DetailEvent
    data object OpenPaywall : DetailEvent
    data object ShowPurchaseSheet : DetailEvent
    data class LaunchLivePicker(val intent: Intent, val fallback: Intent) : DetailEvent
}

class DetailViewModel(
    private val container: AppContainer,
    private val wallpaperId: String,
) : BaseViewModel() {

    private val repo: WallpaperRepository get() = container.repository

    private val _state = MutableStateFlow(DetailUiState())
    val state: StateFlow<DetailUiState> = _state.asStateFlow()

    private val _events = Channel<DetailEvent>(Channel.BUFFERED)
    val events: Flow<DetailEvent> = _events.receiveAsFlow()

    private val commentsPaginator = Paginator<Comment>(
        scope = viewModelScope,
        keyOf = { it.id },
        onError = ::showError,
    ) { cursor -> repo.comments(wallpaperId, cursor) }

    val comments: StateFlow<PagingState<Comment>> = commentsPaginator.state

    init {
        load()
    }

    fun load() {
        _state.update { it.copy(loading = true, error = null) }
        viewModelScope.launch {
            try {
                val wallpaper = repo.wallpaper(wallpaperId)
                _state.update { it.copy(wallpaper = wallpaper, loading = false) }
                loadSecondary(wallpaper)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _state.update { it.copy(loading = false, error = e) }
            }
        }
    }

    private fun loadSecondary(wallpaper: Wallpaper) {
        viewModelScope.launch {
            runCatchingNonCancel { repo.related(wallpaper.id, null).items }
                ?.let { related -> _state.update { it.copy(related = related) } }
        }
        val creatorId = wallpaper.creator?.id ?: return
        viewModelScope.launch {
            runCatchingNonCancel { repo.user(creatorId) }
                ?.let { creator -> _state.update { it.copy(creator = creator) } }
        }
    }

    private suspend fun <T> runCatchingNonCancel(block: suspend () -> T): T? = try {
        block()
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        null
    }

    private fun requireLogin(): Boolean {
        if (container.session.isLoggedIn) return true
        _events.trySend(DetailEvent.RequireLogin)
        return false
    }

    // ---- Like / favorite / follow (optimistic) ----

    fun toggleLike() {
        val w = _state.value.wallpaper ?: return
        if (!requireLogin()) return
        val target = !w.viewer.liked
        val optimistic = w.copy(
            viewer = w.viewer.copy(liked = target),
            stats = w.stats.copy(likes = (w.stats.likes + if (target) 1 else -1).coerceAtLeast(0)),
        )
        _state.update { it.copy(wallpaper = optimistic) }
        viewModelScope.launch {
            try {
                val res = repo.setLiked(w.id, target)
                updateWallpaper { it.copy(viewer = it.viewer.copy(liked = res.liked), stats = it.stats.copy(likes = res.likes)) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                updateWallpaper { it.copy(viewer = it.viewer.copy(liked = w.viewer.liked), stats = it.stats.copy(likes = w.stats.likes)) }
                handleError(e)
            }
        }
    }

    fun toggleFavorite() {
        val w = _state.value.wallpaper ?: return
        if (!requireLogin()) return
        val target = !w.viewer.favorited
        val optimistic = w.copy(
            viewer = w.viewer.copy(favorited = target),
            stats = w.stats.copy(favorites = (w.stats.favorites + if (target) 1 else -1).coerceAtLeast(0)),
        )
        _state.update { it.copy(wallpaper = optimistic) }
        viewModelScope.launch {
            try {
                val res = repo.setFavorited(w.id, target)
                updateWallpaper {
                    it.copy(viewer = it.viewer.copy(favorited = res.favorited), stats = it.stats.copy(favorites = res.favorites))
                }
                showMessage(UiText.Res(if (res.favorited) R.string.msg_favorited else R.string.msg_unfavorited))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                updateWallpaper {
                    it.copy(viewer = it.viewer.copy(favorited = w.viewer.favorited), stats = it.stats.copy(favorites = w.stats.favorites))
                }
                handleError(e)
            }
        }
    }

    fun toggleFollow() {
        val creator = _state.value.creator ?: return
        if (!requireLogin() || _state.value.followBusy) return
        val target = !creator.viewer.following
        val optimistic = creator.copy(
            viewer = creator.viewer.copy(following = target),
            stats = creator.stats.copy(followers = (creator.stats.followers + if (target) 1 else -1).coerceAtLeast(0)),
        )
        _state.update { it.copy(creator = optimistic, followBusy = true) }
        viewModelScope.launch {
            try {
                val res = repo.setFollowing(creator.id, target)
                _state.update { s ->
                    s.copy(
                        creator = s.creator?.let { c ->
                            c.copy(viewer = c.viewer.copy(following = res.following), stats = c.stats.copy(followers = res.followers))
                        },
                        followBusy = false,
                    )
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _state.update { it.copy(creator = creator, followBusy = false) }
                handleError(e)
            }
        }
    }

    private fun updateWallpaper(transform: (Wallpaper) -> Wallpaper) {
        _state.update { s -> s.copy(wallpaper = s.wallpaper?.let(transform)) }
    }

    private fun handleError(e: Throwable) {
        if (e is ApiException && e.isUnauthorized) {
            _events.trySend(DetailEvent.RequireLogin)
        }
        showError(e)
    }

    // ---- Entitlement ----

    /** Returns true when the full asset may be downloaded; otherwise routes to login/paywall/purchase. */
    private fun ensureEntitled(w: Wallpaper): Boolean {
        if (w.viewer.entitled) return true
        if (!container.session.isLoggedIn) {
            _events.trySend(DetailEvent.RequireLogin)
            return false
        }
        when (w.access) {
            AccessLevel.MEMBERSHIP -> _events.trySend(DetailEvent.OpenPaywall)
            AccessLevel.PAID -> _events.trySend(DetailEvent.ShowPurchaseSheet)
            AccessLevel.FREE -> return true
        }
        return false
    }

    fun unlock() {
        val w = _state.value.wallpaper ?: return
        ensureEntitled(w)
    }

    private fun handleDownloadError(w: Wallpaper, e: Throwable) {
        if (e is ApiException && e.isPaymentRequired) {
            _events.trySend(if (w.access == AccessLevel.PAID) DetailEvent.ShowPurchaseSheet else DetailEvent.OpenPaywall)
            return
        }
        handleError(e)
    }

    // ---- Apply / save ----

    /** For static/dynamic [target] selects home/lock/both; ignored for live wallpapers. */
    fun apply(target: ApplyTarget) {
        val w = _state.value.wallpaper ?: return
        if (_state.value.busy != null || !ensureEntitled(w)) return
        val busy = if (w.kind == WallpaperKind.LIVE) BusyAction.DOWNLOADING_VIDEO else BusyAction.APPLYING
        _state.update { it.copy(busy = busy, progress = null) }
        viewModelScope.launch {
            try {
                val download = repo.download(w.id)
                val asset = container.wallpaperApplier.pickAsset(w.kind, download)
                    ?: throw ApiException(0, ErrorCodes.NOT_FOUND, "no asset")
                if (w.kind == WallpaperKind.LIVE) {
                    val result = container.wallpaperApplier.prepareLive(asset.url) { p ->
                        _state.update { it.copy(progress = p) }
                    }
                    when (result) {
                        LiveApplyResult.Updated -> showMessage(UiText.Res(R.string.msg_live_updated))
                        is LiveApplyResult.OpenPicker -> _events.trySend(DetailEvent.LaunchLivePicker(result.intent, result.fallback))
                    }
                } else {
                    container.wallpaperApplier.applyStatic(asset.url, target)
                    showMessage(UiText.Res(R.string.msg_applied))
                }
                updateWallpaper { it.copy(stats = it.stats.copy(downloads = it.stats.downloads + 1)) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                handleDownloadError(w, e)
            } finally {
                _state.update { it.copy(busy = null, progress = null) }
            }
        }
    }

    fun saveToGallery() {
        val w = _state.value.wallpaper ?: return
        if (_state.value.busy != null || !ensureEntitled(w)) return
        _state.update { it.copy(busy = BusyAction.SAVING, progress = null) }
        viewModelScope.launch {
            try {
                val download = repo.download(w.id)
                val asset = container.wallpaperApplier.pickAsset(w.kind, download)
                    ?: throw ApiException(0, ErrorCodes.NOT_FOUND, "no asset")
                container.gallerySaver.save(asset.url, w.title, isVideo = w.kind == WallpaperKind.LIVE)
                showMessage(UiText.Res(R.string.msg_saved_to_gallery))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                handleDownloadError(w, e)
            } finally {
                _state.update { it.copy(busy = null, progress = null) }
            }
        }
    }

    fun onStoragePermissionDenied() {
        showMessage(UiText.Res(R.string.msg_storage_permission_denied))
    }

    fun onLivePickerUnavailable() {
        showMessage(UiText.Res(R.string.err_live_picker))
    }

    // ---- Purchase ----

    fun purchase(activity: Activity) {
        val w = _state.value.wallpaper ?: return
        if (!requireLogin() || _state.value.busy != null) return
        _state.update { it.copy(busy = BusyAction.PURCHASING) }
        viewModelScope.launch {
            try {
                val userId = container.session.me.value?.id ?: repo.me().also { container.session.updateMe(it) }.id
                val products = repo.storeProducts()
                val gateway = container.paymentGateway(products)
                val tierId = w.price?.tier
                val productId = w.price?.googleProductId
                    ?: products.tiers.firstOrNull { it.id == tierId }?.googleProductId
                val offer = gateway.offers(products).firstOrNull {
                    it.type == OfferType.TIER && (it.productId == productId || it.serverId == tierId)
                } ?: throw ApiException(0, ErrorCodes.PRODUCT_UNAVAILABLE, productId.orEmpty())
                when (val outcome = gateway.purchase(activity, offer, w.id, userId)) {
                    is PurchaseOutcome.Success -> {
                        showMessage(UiText.Res(R.string.msg_purchase_success))
                        refreshWallpaper()
                    }
                    PurchaseOutcome.Pending -> showMessage(UiText.Res(R.string.msg_purchase_pending))
                    PurchaseOutcome.Cancelled -> Unit
                    is PurchaseOutcome.Failed -> handleError(outcome.error)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                handleError(e)
            } finally {
                _state.update { it.copy(busy = null) }
            }
        }
    }

    /** Re-fetches viewer fields, e.g. after a purchase or returning from the paywall. */
    fun refreshWallpaper() {
        viewModelScope.launch {
            runCatchingNonCancel { repo.wallpaper(wallpaperId) }
                ?.let { fresh -> _state.update { it.copy(wallpaper = fresh) } }
        }
    }

    // ---- Report ----

    fun report(reason: String) {
        val w = _state.value.wallpaper ?: return
        if (!requireLogin()) return
        submitReport(ReportTarget.WALLPAPER, w.id, reason)
    }

    fun reportComment(comment: Comment, reason: String) {
        if (!requireLogin()) return
        submitReport(ReportTarget.COMMENT, comment.id, reason)
    }

    private fun submitReport(type: String, id: String, reason: String) {
        viewModelScope.launch {
            try {
                repo.report(type, id, reason)
                showMessage(UiText.Res(R.string.msg_reported))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                handleError(e)
            }
        }
    }

    // ---- Comments ----

    fun openComments() {
        if (!commentsPaginator.state.value.loadedOnce) commentsPaginator.refresh()
    }

    fun loadMoreComments() = commentsPaginator.loadMore()

    fun retryComments() = commentsPaginator.retry()

    /** [onSent] runs only after the server accepted the comment, so the UI keeps the draft on failure. */
    fun postComment(body: String, parentId: String?, onSent: () -> Unit) {
        val text = body.trim()
        if (text.isEmpty()) return
        if (text.length > MAX_COMMENT) {
            showMessage(UiText.Res(R.string.err_comment_too_long))
            return
        }
        if (!requireLogin()) return
        viewModelScope.launch {
            try {
                val comment = repo.postComment(wallpaperId, text, parentId)
                commentsPaginator.updateItems { listOf(comment) + it }
                updateWallpaper { it.copy(stats = it.stats.copy(comments = it.stats.comments + 1)) }
                onSent()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                handleError(e)
            }
        }
    }

    fun deleteComment(comment: Comment) {
        viewModelScope.launch {
            try {
                repo.deleteComment(comment.id)
                commentsPaginator.updateItems { list -> list.filterNot { it.id == comment.id } }
                updateWallpaper { it.copy(stats = it.stats.copy(comments = (it.stats.comments - 1).coerceAtLeast(0))) }
                showMessage(UiText.Res(R.string.msg_comment_deleted))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                handleError(e)
            }
        }
    }

    companion object {
        const val MAX_COMMENT = 500
    }
}
