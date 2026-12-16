package com.tempforai.wallpaper.wallpaper

import android.content.Context
import android.graphics.Bitmap
import android.graphics.drawable.BitmapDrawable
import androidx.core.graphics.drawable.toBitmap
import coil.imageLoader
import coil.request.ErrorResult
import coil.request.ImageRequest
import coil.request.SuccessResult
import coil.size.Scale
import com.tempforai.wallpaper.data.api.ApiException
import com.tempforai.wallpaper.data.api.ErrorCodes
import com.tempforai.wallpaper.data.mock.MockUrls
import java.io.File
import java.io.IOException
import java.io.OutputStream
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request

/** Downloads asset URLs (presigned, no auth header) and `mock://` demo images. */
class AssetFetcher(
    private val context: Context,
    private val clientProvider: () -> OkHttpClient,
) {

    /** Decodes an image so that it covers [minWidth]×[minHeight] (larger sources are sampled down). */
    suspend fun loadBitmap(url: String, minWidth: Int, minHeight: Int): Bitmap {
        val request = ImageRequest.Builder(context)
            .data(url)
            .size(minWidth, minHeight)
            .scale(Scale.FILL)
            .allowHardware(false)
            .build()
        return when (val result = context.imageLoader.execute(request)) {
            is SuccessResult -> {
                val drawable = result.drawable
                (drawable as? BitmapDrawable)?.bitmap ?: drawable.toBitmap()
            }
            is ErrorResult -> throw ApiException(0, ErrorCodes.NETWORK, result.throwable.message.orEmpty())
        }
    }

    /** Streams [url] into [target] (via a temp file), reporting progress 0..1 when the size is known. */
    suspend fun downloadToFile(url: String, target: File, onProgress: (Float) -> Unit = {}): File =
        withContext(Dispatchers.IO) {
            val temp = File(target.parentFile, target.name + ".part")
            try {
                temp.outputStream().use { out -> writeAssetTo(url, out, onProgress) }
                if (target.exists()) target.delete()
                if (!temp.renameTo(target)) {
                    temp.copyTo(target, overwrite = true)
                    temp.delete()
                }
                target
            } catch (e: IOException) {
                temp.delete()
                throw ApiException(0, ErrorCodes.NETWORK, e.message.orEmpty())
            }
        }

    /** Writes the bytes of [url] to [out]. Demo (`mock://`) images are rendered as JPEG. */
    suspend fun writeAssetTo(url: String, out: OutputStream, onProgress: (Float) -> Unit = {}) {
        if (MockUrls.isMock(url)) {
            val bitmap = loadBitmap(url, 1440, 1440)
            withContext(Dispatchers.IO) { bitmap.compress(Bitmap.CompressFormat.JPEG, 92, out) }
            onProgress(1f)
            return
        }
        withContext(Dispatchers.IO) {
            val request = Request.Builder().url(url).get().build()
            clientProvider().newCall(request).execute().use { response ->
                if (!response.isSuccessful) throw IOException("HTTP ${response.code}")
                val body = response.body ?: throw IOException("empty body")
                val total = body.contentLength()
                body.byteStream().use { input ->
                    val buffer = ByteArray(DEFAULT_BUFFER)
                    var written = 0L
                    while (true) {
                        ensureActive()
                        val read = input.read(buffer)
                        if (read < 0) break
                        out.write(buffer, 0, read)
                        written += read
                        if (total > 0) onProgress((written.toFloat() / total).coerceIn(0f, 1f))
                    }
                }
            }
        }
    }

    private companion object {
        const val DEFAULT_BUFFER = 64 * 1024
    }
}
