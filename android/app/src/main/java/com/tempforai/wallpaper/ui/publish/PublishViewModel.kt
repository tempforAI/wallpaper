package com.tempforai.wallpaper.ui.publish

import android.net.Uri
import androidx.lifecycle.viewModelScope
import com.tempforai.wallpaper.AppContainer
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.data.model.AccessLevel
import com.tempforai.wallpaper.data.model.AssetInput
import com.tempforai.wallpaper.data.model.AssetRole
import com.tempforai.wallpaper.data.model.Category
import com.tempforai.wallpaper.data.model.CreateWallpaperRequest
import com.tempforai.wallpaper.data.model.TierProduct
import com.tempforai.wallpaper.data.model.WallpaperKind
import com.tempforai.wallpaper.data.upload.ByteArrayProgressBody
import com.tempforai.wallpaper.data.upload.ContentUriRequestBody
import com.tempforai.wallpaper.data.upload.MediaInfo
import com.tempforai.wallpaper.ui.common.BaseViewModel
import com.tempforai.wallpaper.ui.common.UiText
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MediaType.Companion.toMediaTypeOrNull

data class PublishUiState(
    val media: MediaInfo? = null,
    val inspecting: Boolean = false,
    val title: String = "",
    val description: String = "",
    val tags: String = "",
    val categoryId: String? = null,
    val kind: WallpaperKind = WallpaperKind.STATIC,
    val access: AccessLevel = AccessLevel.FREE,
    val priceTier: String? = null,
    val categories: List<Category> = emptyList(),
    val tiers: List<TierProduct> = emptyList(),
    val uploading: Boolean = false,
    val progress: Float = 0f,
    val published: Boolean = false,
)

class PublishViewModel(private val container: AppContainer) : BaseViewModel() {

    private val repo get() = container.repository

    private val _state = MutableStateFlow(PublishUiState())
    val state: StateFlow<PublishUiState> = _state.asStateFlow()

    private var uploadJob: Job? = null

    init {
        viewModelScope.launch {
            try {
                val categories = repo.categories()
                _state.update { it.copy(categories = categories) }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Category is optional.
            }
        }
        viewModelScope.launch {
            try {
                val tiers = repo.storeProducts().tiers
                _state.update { it.copy(tiers = tiers, priceTier = it.priceTier ?: tiers.firstOrNull()?.id) }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Without tiers only free / membership can be chosen.
            }
        }
    }

    fun onMediaPicked(uri: Uri) {
        _state.update { it.copy(inspecting = true) }
        viewModelScope.launch {
            try {
                val info = container.mediaInspector.inspect(uri)
                _state.update {
                    it.copy(
                        media = info,
                        inspecting = false,
                        kind = if (info.isVideo) WallpaperKind.LIVE else if (it.kind == WallpaperKind.LIVE) WallpaperKind.STATIC else it.kind,
                        title = it.title.ifBlank { info.displayName.substringBeforeLast('.').take(MAX_TITLE) },
                    )
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _state.update { it.copy(inspecting = false) }
                showError(e)
            }
        }
    }

    fun setTitle(v: String) = _state.update { it.copy(title = v.take(MAX_TITLE)) }
    fun setDescription(v: String) = _state.update { it.copy(description = v.take(MAX_DESCRIPTION)) }
    fun setTags(v: String) = _state.update { it.copy(tags = v) }
    fun setCategory(id: String?) = _state.update { it.copy(categoryId = id) }
    fun setKind(kind: WallpaperKind) = _state.update { s ->
        val media = s.media
        // Video can only be published as live; images as static or dynamic.
        val allowed = when {
            media == null -> true
            media.isVideo -> kind == WallpaperKind.LIVE
            else -> kind != WallpaperKind.LIVE
        }
        if (allowed) s.copy(kind = kind) else s
    }
    fun setAccess(access: AccessLevel) = _state.update { it.copy(access = access) }
    fun setPriceTier(tier: String) = _state.update { it.copy(priceTier = tier) }

    fun reset() {
        _state.update {
            PublishUiState(categories = it.categories, tiers = it.tiers, priceTier = it.tiers.firstOrNull()?.id)
        }
    }

    fun publish() {
        val s = _state.value
        if (s.uploading) return
        val media = s.media ?: return showMessage(UiText.Res(R.string.err_pick_media))
        if (s.title.isBlank()) return showMessage(UiText.Res(R.string.err_title_required))
        if (s.access == AccessLevel.PAID && s.priceTier == null) return showMessage(UiText.Res(R.string.err_price_required))
        _state.update { it.copy(uploading = true, progress = 0f) }
        uploadJob = viewModelScope.launch {
            try {
                val resolver = container.appContext.contentResolver
                val mainRole = if (media.isVideo) AssetRole.VIDEO else AssetRole.ORIGINAL
                val mainTicket = repo.createUpload(media.displayName, media.mimeType, media.sizeBytes, mainRole)
                val contentType = mainTicket.headers["Content-Type"] ?: media.mimeType
                var lastPercent = -1
                val body = ContentUriRequestBody(
                    resolver = resolver,
                    uri = media.uri,
                    mediaType = contentType.toMediaTypeOrNull(),
                    length = media.sizeBytes,
                ) { written, total ->
                    val percent = if (total > 0) ((written * 100) / total).toInt() else 0
                    if (percent != lastPercent) {
                        lastPercent = percent
                        _state.update { it.copy(progress = percent / 100f * MAIN_SHARE) }
                    }
                }
                repo.upload(mainTicket, body)

                val thumbTicket = repo.createUpload("thumbnail.jpg", JPEG, media.thumbnail.size.toLong(), AssetRole.THUMBNAIL)
                repo.upload(thumbTicket, ByteArrayProgressBody(media.thumbnail, (thumbTicket.headers["Content-Type"] ?: JPEG).toMediaType()))
                _state.update { it.copy(progress = 0.97f) }

                val tags = s.tags.split(',', '，', ' ', '#')
                    .map { it.trim() }
                    .filter { it.isNotEmpty() }
                    .distinct()
                    .take(MAX_TAGS)
                val request = CreateWallpaperRequest(
                    title = s.title.trim(),
                    description = s.description.trim(),
                    kind = s.kind,
                    categoryId = s.categoryId,
                    tags = tags,
                    access = s.access,
                    priceTier = if (s.access == AccessLevel.PAID) s.priceTier else null,
                    assets = listOf(
                        AssetInput(
                            role = mainRole,
                            key = mainTicket.key,
                            contentType = media.mimeType,
                            width = media.width,
                            height = media.height,
                            sizeBytes = media.sizeBytes,
                            durationMs = media.durationMs,
                        ),
                        AssetInput(
                            role = AssetRole.THUMBNAIL,
                            key = thumbTicket.key,
                            contentType = JPEG,
                            width = media.thumbnailWidth,
                            height = media.thumbnailHeight,
                            sizeBytes = media.thumbnail.size.toLong(),
                        ),
                    ),
                )
                repo.createWallpaper(request)
                _state.update { it.copy(uploading = false, progress = 1f, published = true) }
                showMessage(UiText.Res(R.string.msg_published))
            } catch (e: CancellationException) {
                _state.update { it.copy(uploading = false) }
                throw e
            } catch (e: Exception) {
                _state.update { it.copy(uploading = false) }
                showError(e)
            }
        }
    }

    fun cancelUpload() {
        uploadJob?.cancel()
    }

    fun consumePublished() {
        reset()
    }

    companion object {
        const val MAX_TITLE = 60
        const val MAX_DESCRIPTION = 500
        const val MAX_TAGS = 10
        private const val MAIN_SHARE = 0.9f
        private const val JPEG = "image/jpeg"
    }
}
