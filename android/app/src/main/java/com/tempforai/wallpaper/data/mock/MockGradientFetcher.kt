package com.tempforai.wallpaper.data.mock

import android.graphics.drawable.BitmapDrawable
import android.net.Uri
import coil.ImageLoader
import coil.decode.DataSource
import coil.fetch.DrawableResult
import coil.fetch.FetchResult
import coil.fetch.Fetcher
import coil.request.Options
import coil.size.Dimension
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Coil fetcher for `mock://gradient/<seed>?w=<width>&h=<height>` demo images. The image keeps
 * the aspect ratio from the query and is rendered at most at the requested size.
 */
class MockGradientFetcher(
    private val uri: Uri,
    private val options: Options,
) : Fetcher {

    override suspend fun fetch(): FetchResult = withContext(Dispatchers.Default) {
        val seed = uri.lastPathSegment ?: "seed"
        val qw = uri.getQueryParameter("w")?.toIntOrNull()?.takeIf { it > 0 } ?: 540
        val qh = uri.getQueryParameter("h")?.toIntOrNull()?.takeIf { it > 0 } ?: 960
        val reqW = (options.size.width as? Dimension.Pixels)?.px
        val reqH = (options.size.height as? Dimension.Pixels)?.px
        // Fit the requested box (or 1080 px) while keeping the aspect ratio of the query.
        val boxW = minOf(reqW ?: MAX_SIDE, MAX_SIDE).toFloat()
        val boxH = minOf(reqH ?: MAX_SIDE, MAX_SIDE).toFloat()
        val scale = maxOf(boxW / qw, boxH / qh).coerceAtMost(1f)
        val w = (qw * scale).toInt().coerceAtLeast(8)
        val h = (qh * scale).toInt().coerceAtLeast(8)
        val bitmap = MockArt.render(seed, w, h)
        DrawableResult(
            drawable = BitmapDrawable(options.context.resources, bitmap),
            isSampled = scale < 1f,
            dataSource = DataSource.MEMORY,
        )
    }

    class Factory : Fetcher.Factory<Uri> {
        override fun create(data: Uri, options: Options, imageLoader: ImageLoader): Fetcher? =
            if (data.scheme == MockUrls.SCHEME) MockGradientFetcher(data, options) else null
    }

    private companion object {
        const val MAX_SIDE = 1440
    }
}
