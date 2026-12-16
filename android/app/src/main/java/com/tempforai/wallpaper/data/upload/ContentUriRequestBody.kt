package com.tempforai.wallpaper.data.upload

import android.content.ContentResolver
import android.net.Uri
import java.io.IOException
import okhttp3.MediaType
import okhttp3.RequestBody
import okio.Buffer
import okio.BufferedSink
import okio.source

/**
 * Streams a content:// Uri to OkHttp without loading it into memory, reporting progress.
 * [length] must be the exact size so presigned PUTs get a Content-Length.
 */
class ContentUriRequestBody(
    private val resolver: ContentResolver,
    private val uri: Uri,
    private val mediaType: MediaType?,
    private val length: Long,
    private val onProgress: (written: Long, total: Long) -> Unit,
) : RequestBody() {

    override fun contentType(): MediaType? = mediaType

    override fun contentLength(): Long = length

    override fun writeTo(sink: BufferedSink) {
        val input = resolver.openInputStream(uri) ?: throw IOException("cannot open $uri")
        input.source().use { source ->
            val buffer = Buffer()
            var written = 0L
            while (true) {
                val read = source.read(buffer, SEGMENT)
                if (read == -1L) break
                sink.write(buffer, read)
                written += read
                onProgress(written, length)
            }
        }
    }

    private companion object {
        const val SEGMENT = 64L * 1024L
    }
}

/** Byte array body with progress (used for generated thumbnails/avatars). */
class ByteArrayProgressBody(
    private val bytes: ByteArray,
    private val mediaType: MediaType?,
    private val onProgress: (written: Long, total: Long) -> Unit = { _, _ -> },
) : RequestBody() {
    override fun contentType(): MediaType? = mediaType
    override fun contentLength(): Long = bytes.size.toLong()
    override fun writeTo(sink: BufferedSink) {
        var offset = 0
        while (offset < bytes.size) {
            val count = minOf(CHUNK, bytes.size - offset)
            sink.write(bytes, offset, count)
            offset += count
            onProgress(offset.toLong(), bytes.size.toLong())
        }
    }

    private companion object {
        const val CHUNK = 32 * 1024
    }
}
