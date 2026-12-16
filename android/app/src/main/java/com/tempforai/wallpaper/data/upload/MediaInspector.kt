package com.tempforai.wallpaper.data.upload

import android.content.ContentResolver
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import androidx.annotation.RequiresApi
import java.io.ByteArrayOutputStream
import java.io.IOException
import kotlin.math.max
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Facts about a picked image/video needed for `POST /v1/uploads` and `POST /v1/wallpapers`. */
data class MediaInfo(
    val uri: Uri,
    val displayName: String,
    val mimeType: String,
    val sizeBytes: Long,
    val width: Int,
    val height: Int,
    val durationMs: Long?,
    val isVideo: Boolean,
    /** JPEG poster/thumbnail (long edge ≤ [MediaInspector.THUMB_LONG_EDGE]). */
    val thumbnail: ByteArray,
    val thumbnailWidth: Int,
    val thumbnailHeight: Int,
) {
    override fun equals(other: Any?): Boolean = other is MediaInfo && other.uri == uri && other.sizeBytes == sizeBytes
    override fun hashCode(): Int = uri.hashCode() * 31 + sizeBytes.hashCode()
}

class UnsupportedMediaException(val mimeType: String) : IOException("unsupported media type $mimeType")

class MediaInspector(private val context: Context) {

    private val resolver: ContentResolver get() = context.contentResolver

    suspend fun inspect(uri: Uri): MediaInfo = withContext(Dispatchers.IO) {
        val mime = normalizeMime(resolver.getType(uri))
        if (mime !in ALLOWED_TYPES) throw UnsupportedMediaException(mime)
        val (name, size) = queryNameAndSize(uri)
        val isVideo = mime.startsWith("video/")
        val limit = if (isVideo) MAX_VIDEO_BYTES else MAX_IMAGE_BYTES
        if (size <= 0L) throw IOException("unknown size")
        if (size > limit) throw FileTooLargeException(size, limit)
        if (isVideo) inspectVideo(uri, name, mime, size) else inspectImage(uri, name, mime, size)
    }

    private fun normalizeMime(type: String?): String {
        val lower = type?.lowercase() ?: return "application/octet-stream"
        return when (lower) {
            "image/jpg" -> "image/jpeg"
            "image/heif" -> "image/heic"
            else -> lower
        }
    }

    private fun queryNameAndSize(uri: Uri): Pair<String, Long> {
        var name = "upload"
        var size = -1L
        resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { c ->
            if (c.moveToFirst()) {
                val nameIdx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizeIdx = c.getColumnIndex(OpenableColumns.SIZE)
                if (nameIdx >= 0 && !c.isNull(nameIdx)) name = c.getString(nameIdx)
                if (sizeIdx >= 0 && !c.isNull(sizeIdx)) size = c.getLong(sizeIdx)
            }
        }
        if (size <= 0L) {
            size = runCatching { resolver.openFileDescriptor(uri, "r")?.use { it.statSize } }.getOrNull() ?: -1L
        }
        return name to size
    }

    private fun inspectImage(uri: Uri, name: String, mime: String, size: Long): MediaInfo {
        val (width, height, thumb) = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            decodeWithImageDecoder(uri)
        } else {
            decodeWithBitmapFactory(uri)
        }
        val jpeg = toJpeg(thumb)
        return MediaInfo(
            uri = uri, displayName = name, mimeType = mime, sizeBytes = size,
            width = width, height = height, durationMs = null, isVideo = false,
            thumbnail = jpeg, thumbnailWidth = thumb.width, thumbnailHeight = thumb.height,
        )
    }

    @RequiresApi(Build.VERSION_CODES.P)
    private fun decodeWithImageDecoder(uri: Uri): Triple<Int, Int, Bitmap> {
        var fullWidth = 0
        var fullHeight = 0
        val source = ImageDecoder.createSource(resolver, uri)
        val bitmap = ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
            fullWidth = info.size.width
            fullHeight = info.size.height
            val (tw, th) = thumbSize(fullWidth, fullHeight)
            decoder.setTargetSize(tw, th)
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        }
        return Triple(fullWidth, fullHeight, bitmap)
    }

    private fun decodeWithBitmapFactory(uri: Uri): Triple<Int, Int, Bitmap> {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        val width = bounds.outWidth
        val height = bounds.outHeight
        if (width <= 0 || height <= 0) throw IOException("cannot decode image")
        var sample = 1
        while (max(width, height) / (sample * 2) >= THUMB_LONG_EDGE) sample *= 2
        val opts = BitmapFactory.Options().apply { inSampleSize = sample }
        val decoded = resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, opts) }
            ?: throw IOException("cannot decode image")
        val (tw, th) = thumbSize(decoded.width, decoded.height)
        val scaled = if (tw != decoded.width) Bitmap.createScaledBitmap(decoded, tw, th, true) else decoded
        return Triple(width, height, scaled)
    }

    private fun inspectVideo(uri: Uri, name: String, mime: String, size: Long): MediaInfo {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(context, uri)
            val rawW = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
            val rawH = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
            val rotation = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            val duration = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
            val (width, height) = if (rotation == 90 || rotation == 270) rawH to rawW else rawW to rawH
            if (width <= 0 || height <= 0) throw IOException("cannot read video size")
            val (tw, th) = thumbSize(width, height)
            val maybeFrame: Bitmap? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                retriever.getScaledFrameAtTime(0L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, tw, th)
            } else {
                retriever.getFrameAtTime(0L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
            }
            val frame: Bitmap = maybeFrame ?: throw IOException("cannot read video frame")
            val thumb = if (frame.width > tw || frame.height > th) {
                val (sw, sh) = thumbSize(frame.width, frame.height)
                Bitmap.createScaledBitmap(frame, sw, sh, true)
            } else {
                frame
            }
            return MediaInfo(
                uri = uri, displayName = name, mimeType = mime, sizeBytes = size,
                width = width, height = height, durationMs = duration, isVideo = true,
                thumbnail = toJpeg(thumb), thumbnailWidth = thumb.width, thumbnailHeight = thumb.height,
            )
        } catch (e: IllegalArgumentException) {
            throw IOException("cannot read video", e)
        } finally {
            // MediaMetadataRetriever is only AutoCloseable from API 29, so release explicitly.
            runCatching { retriever.release() }
        }
    }

    /** Downscaled JPEG of an image picked for the avatar (long edge ≤ 512). */
    suspend fun avatarJpeg(uri: Uri): ByteArray = withContext(Dispatchers.IO) {
        val (_, _, bitmap) = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            decodeWithImageDecoder(uri)
        } else {
            decodeWithBitmapFactory(uri)
        }
        val longEdge = max(bitmap.width, bitmap.height)
        val scaled = if (longEdge > AVATAR_LONG_EDGE) {
            val s = AVATAR_LONG_EDGE.toFloat() / longEdge
            Bitmap.createScaledBitmap(bitmap, (bitmap.width * s).roundToInt().coerceAtLeast(1), (bitmap.height * s).roundToInt().coerceAtLeast(1), true)
        } else {
            bitmap
        }
        toJpeg(scaled)
    }

    private fun toJpeg(bitmap: Bitmap): ByteArray {
        val out = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.JPEG, 85, out)
        return out.toByteArray()
    }

    companion object {
        const val THUMB_LONG_EDGE = 960
        const val AVATAR_LONG_EDGE = 512
        const val MAX_IMAGE_BYTES = 50L * 1024 * 1024
        const val MAX_VIDEO_BYTES = 300L * 1024 * 1024
        val ALLOWED_TYPES = setOf("image/jpeg", "image/png", "image/heic", "image/webp", "video/mp4", "video/quicktime")

        /** Thumbnail size keeping aspect ratio with the long edge ≤ [THUMB_LONG_EDGE]. */
        fun thumbSize(width: Int, height: Int): Pair<Int, Int> {
            val longEdge = max(width, height)
            if (longEdge <= THUMB_LONG_EDGE) return width.coerceAtLeast(1) to height.coerceAtLeast(1)
            val s = THUMB_LONG_EDGE.toFloat() / longEdge
            return (width * s).roundToInt().coerceAtLeast(1) to (height * s).roundToInt().coerceAtLeast(1)
        }
    }
}

class FileTooLargeException(val size: Long, val limit: Long) : IOException("file too large: $size > $limit")
