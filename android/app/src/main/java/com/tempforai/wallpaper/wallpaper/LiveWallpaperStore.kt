package com.tempforai.wallpaper.wallpaper

import android.content.Context
import java.io.File

/** Location of the video looped by [VideoLiveWallpaperService]. */
object LiveWallpaperStore {
    private const val DIR = "live_wallpaper"

    fun directory(context: Context): File = File(context.filesDir, DIR).apply { mkdirs() }

    fun currentFile(context: Context): File = File(directory(context), "current.mp4")

    fun incomingFile(context: Context): File = File(directory(context), "incoming.mp4")

    /** Atomically replaces the current video with the freshly downloaded one. */
    fun promoteIncoming(context: Context): Boolean {
        val incoming = incomingFile(context)
        if (!incoming.exists() || incoming.length() == 0L) return false
        val current = currentFile(context)
        if (incoming.renameTo(current)) return true
        // Fallback when rename is not possible.
        incoming.copyTo(current, overwrite = true)
        incoming.delete()
        return true
    }
}
