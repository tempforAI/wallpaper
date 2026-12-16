package com.tempforai.wallpaper.wallpaper

import android.app.WallpaperManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.os.Build
import android.util.DisplayMetrics
import android.view.WindowManager
import com.tempforai.wallpaper.data.api.ApiException
import com.tempforai.wallpaper.data.api.ErrorCodes
import com.tempforai.wallpaper.data.model.Asset
import com.tempforai.wallpaper.data.model.AssetRole
import com.tempforai.wallpaper.data.model.DownloadResponse
import com.tempforai.wallpaper.data.model.WallpaperKind
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

enum class ApplyTarget { HOME, LOCK, BOTH }

/** Result of applying a live wallpaper: either done, or the picker must be opened. */
sealed interface LiveApplyResult {
    /** Our service is already the live wallpaper; it reloads the new video when visible. */
    data object Updated : LiveApplyResult
    data class OpenPicker(val intent: Intent, val fallback: Intent) : LiveApplyResult
}

class WallpaperApplier(
    private val context: Context,
    private val fetcher: AssetFetcher,
) {
    private val wallpaperManager: WallpaperManager get() = WallpaperManager.getInstance(context)

    /** Picks the asset to use on Android for a wallpaper kind (see docs/api.md). */
    fun pickAsset(kind: WallpaperKind, download: DownloadResponse): Asset? {
        val byRole = download.assets.associateBy { it.role }
        return when (kind) {
            WallpaperKind.LIVE -> byRole[AssetRole.VIDEO] ?: byRole[AssetRole.PREVIEW_VIDEO]
            // dynamic = macOS time-of-day HEIC; other platforms use the preview image.
            WallpaperKind.DYNAMIC -> byRole[AssetRole.PREVIEW] ?: byRole[AssetRole.ORIGINAL]
            WallpaperKind.STATIC -> byRole[AssetRole.ORIGINAL] ?: byRole[AssetRole.PREVIEW]
        }
    }

    /** Downloads, centre-crops to the screen aspect ratio and sets a still wallpaper. */
    suspend fun applyStatic(url: String, target: ApplyTarget) {
        if (!wallpaperManager.isWallpaperSupported || !wallpaperManager.isSetWallpaperAllowed) {
            throw ApiException(0, ErrorCodes.FORBIDDEN, "wallpaper not allowed")
        }
        val screen = screenSize()
        val source = fetcher.loadBitmap(url, screen.width, screen.height)
        withContext(Dispatchers.Default) {
            val crop = CropMath.centerCrop(source.width, source.height, screen.width, screen.height)
            val out = CropMath.outputSize(crop, screen.width, screen.height)
            val cropped = Bitmap.createBitmap(source, crop.left, crop.top, crop.width, crop.height)
            val finalBitmap = if (cropped.width != out.width || cropped.height != out.height) {
                Bitmap.createScaledBitmap(cropped, out.width, out.height, true)
            } else {
                cropped
            }
            val flags = when (target) {
                ApplyTarget.HOME -> WallpaperManager.FLAG_SYSTEM
                ApplyTarget.LOCK -> WallpaperManager.FLAG_LOCK
                ApplyTarget.BOTH -> WallpaperManager.FLAG_SYSTEM or WallpaperManager.FLAG_LOCK
            }
            withContext(Dispatchers.IO) {
                wallpaperManager.setBitmap(finalBitmap, null, true, flags)
            }
        }
    }

    /**
     * Downloads the video into app storage and returns how to activate it. The service plays
     * whatever file [LiveWallpaperStore.currentFile] points to.
     */
    suspend fun prepareLive(videoUrl: String, onProgress: (Float) -> Unit = {}): LiveApplyResult {
        val incoming = LiveWallpaperStore.incomingFile(context)
        fetcher.downloadToFile(videoUrl, incoming, onProgress)
        withContext(Dispatchers.IO) {
            if (!LiveWallpaperStore.promoteIncoming(context)) {
                throw ApiException(0, ErrorCodes.NETWORK, "empty video")
            }
        }
        val current = wallpaperManager.wallpaperInfo
        if (current != null &&
            current.packageName == context.packageName &&
            current.serviceName == VideoLiveWallpaperService::class.java.name
        ) {
            return LiveApplyResult.Updated
        }
        return LiveApplyResult.OpenPicker(intent = liveWallpaperIntent(), fallback = chooserIntent())
    }

    fun liveWallpaperIntent(): Intent = Intent(WallpaperManager.ACTION_CHANGE_LIVE_WALLPAPER)
        .putExtra(
            WallpaperManager.EXTRA_LIVE_WALLPAPER_COMPONENT,
            ComponentName(context, VideoLiveWallpaperService::class.java),
        )

    private fun chooserIntent(): Intent = Intent(WallpaperManager.ACTION_LIVE_WALLPAPER_CHOOSER)

    /** Physical screen size in pixels, portrait orientation. */
    fun screenSize(): PixelSize {
        val wm = context.getSystemService(WindowManager::class.java)
        val (w, h) = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && wm != null) {
            val bounds = wm.maximumWindowMetrics.bounds
            bounds.width() to bounds.height()
        } else {
            val metrics = DisplayMetrics()
            @Suppress("DEPRECATION")
            wm?.defaultDisplay?.getRealMetrics(metrics)
            val fallback = context.resources.displayMetrics
            (if (metrics.widthPixels > 0) metrics.widthPixels else fallback.widthPixels) to
                (if (metrics.heightPixels > 0) metrics.heightPixels else fallback.heightPixels)
        }
        val shortSide = minOf(w, h).coerceAtLeast(1)
        val longSide = maxOf(w, h).coerceAtLeast(1)
        return PixelSize(shortSide, longSide)
    }
}
