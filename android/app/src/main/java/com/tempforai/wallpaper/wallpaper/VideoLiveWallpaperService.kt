package com.tempforai.wallpaper.wallpaper

import android.graphics.Color
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.service.wallpaper.WallpaperService
import android.util.Log
import android.view.SurfaceHolder

/**
 * Live wallpaper that loops the video chosen in the app ([LiveWallpaperStore.currentFile]),
 * muted and scaled to fill the screen (centre crop). Playback pauses while invisible and the
 * player is released with the surface/engine.
 */
class VideoLiveWallpaperService : WallpaperService() {

    override fun onCreateEngine(): Engine = VideoEngine()

    private inner class VideoEngine : Engine() {

        private var player: MediaPlayer? = null
        private var surfaceHolder: SurfaceHolder? = null
        private var loadedFileStamp: Long = -1L

        override fun onSurfaceCreated(holder: SurfaceHolder) {
            super.onSurfaceCreated(holder)
            surfaceHolder = holder
            startPlayer(holder)
        }

        override fun onSurfaceDestroyed(holder: SurfaceHolder) {
            releasePlayer()
            surfaceHolder = null
            super.onSurfaceDestroyed(holder)
        }

        override fun onVisibilityChanged(visible: Boolean) {
            super.onVisibilityChanged(visible)
            val holder = surfaceHolder ?: return
            if (visible) {
                val file = LiveWallpaperStore.currentFile(this@VideoLiveWallpaperService)
                val stamp = if (file.exists()) file.lastModified() else -1L
                if (stamp != loadedFileStamp || player == null) {
                    // The app picked a new video while we were in the background.
                    releasePlayer()
                    startPlayer(holder)
                } else {
                    runCatching { player?.start() }
                }
            } else {
                runCatching { player?.takeIf { it.isPlaying }?.pause() }
            }
        }

        override fun onDestroy() {
            releasePlayer()
            super.onDestroy()
        }

        private fun startPlayer(holder: SurfaceHolder) {
            val file = LiveWallpaperStore.currentFile(this@VideoLiveWallpaperService)
            if (!file.exists() || file.length() == 0L) {
                loadedFileStamp = -1L
                drawPlaceholder(holder)
                return
            }
            loadedFileStamp = file.lastModified()
            val mp = MediaPlayer()
            try {
                mp.setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                        .build(),
                )
                mp.setSurface(holder.surface)
                mp.setDataSource(file.absolutePath)
                mp.isLooping = true
                mp.setVolume(0f, 0f)
                mp.setOnPreparedListener { prepared ->
                    prepared.setVideoScalingMode(MediaPlayer.VIDEO_SCALING_MODE_SCALE_TO_FIT_WITH_CROPPING)
                    if (isVisible) prepared.start()
                }
                mp.setOnErrorListener { _, what, extra ->
                    Log.w(TAG, "playback error what=$what extra=$extra")
                    true
                }
                mp.prepareAsync()
                player = mp
            } catch (e: Exception) {
                Log.w(TAG, "cannot play live wallpaper", e)
                mp.release()
                player = null
            }
        }

        private fun releasePlayer() {
            player?.let { p ->
                runCatching { p.stop() }
                p.release()
            }
            player = null
        }

        private fun drawPlaceholder(holder: SurfaceHolder) {
            val canvas = runCatching { holder.lockCanvas() }.getOrNull() ?: return
            try {
                canvas.drawColor(Color.BLACK)
            } finally {
                holder.unlockCanvasAndPost(canvas)
            }
        }
    }

    private companion object {
        const val TAG = "VideoWallpaper"
    }
}
