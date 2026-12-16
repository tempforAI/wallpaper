package com.tempforai.wallpaper.wallpaper

import android.content.ContentValues
import android.content.Context
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.annotation.RequiresApi
import com.tempforai.wallpaper.data.api.ApiException
import com.tempforai.wallpaper.data.api.ErrorCodes
import java.io.File
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Saves images to Pictures/Wallpaper and videos to Movies/Wallpaper through MediaStore.
 * API 29+ needs no permission; API 26–28 needs WRITE_EXTERNAL_STORAGE (requested by the UI).
 */
class GallerySaver(
    private val context: Context,
    private val fetcher: AssetFetcher,
) {
    val needsLegacyPermission: Boolean get() = Build.VERSION.SDK_INT < Build.VERSION_CODES.Q

    suspend fun save(url: String, baseName: String, isVideo: Boolean) {
        val safeName = baseName.replace(Regex("[\\\\/:*?\"<>|]"), "_").take(60).ifBlank { "wallpaper" }
        val fileName = "${safeName}_${System.currentTimeMillis()}" + if (isVideo) ".mp4" else ".jpg"
        val mime = if (isVideo) "video/mp4" else "image/jpeg"
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                saveScoped(url, fileName, mime, isVideo)
            } else {
                saveLegacy(url, fileName, mime, isVideo)
            }
        } catch (e: IOException) {
            throw ApiException(0, ErrorCodes.NETWORK, e.message.orEmpty())
        } catch (e: SecurityException) {
            throw ApiException(0, ErrorCodes.FORBIDDEN, e.message.orEmpty())
        }
    }

    @RequiresApi(Build.VERSION_CODES.Q)
    private suspend fun saveScoped(url: String, fileName: String, mime: String, isVideo: Boolean) {
        val resolver = context.contentResolver
        val collection: Uri = if (isVideo) {
            MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        } else {
            MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        }
        val relative = (if (isVideo) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES) + "/Wallpaper"
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, relative)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val item = withContext(Dispatchers.IO) { resolver.insert(collection, values) }
            ?: throw IOException("MediaStore insert failed")
        try {
            val stream = withContext(Dispatchers.IO) { resolver.openOutputStream(item) }
                ?: throw IOException("cannot open output")
            stream.use { fetcher.writeAssetTo(url, it) }
            withContext(Dispatchers.IO) {
                val done = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
                resolver.update(item, done, null, null)
            }
        } catch (e: Exception) {
            withContext(Dispatchers.IO) { runCatching { resolver.delete(item, null, null) } }
            throw e
        }
    }

    private suspend fun saveLegacy(url: String, fileName: String, mime: String, isVideo: Boolean) {
        @Suppress("DEPRECATION")
        val root = Environment.getExternalStoragePublicDirectory(
            if (isVideo) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES,
        )
        val dir = File(root, "Wallpaper")
        withContext(Dispatchers.IO) { if (!dir.exists() && !dir.mkdirs()) throw IOException("mkdirs failed") }
        val file = File(dir, fileName)
        try {
            withContext(Dispatchers.IO) { file.outputStream() }.use { fetcher.writeAssetTo(url, it) }
        } catch (e: Exception) {
            file.delete()
            throw e
        }
        MediaScannerConnection.scanFile(context, arrayOf(file.absolutePath), arrayOf(mime), null)
    }
}
