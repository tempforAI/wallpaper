package com.tempforai.wallpaper.wallpaper

import kotlin.math.max
import kotlin.math.roundToInt

/** Pixel rectangle (right/bottom exclusive). Plain Kotlin so it is unit-testable on the JVM. */
data class CropRect(val left: Int, val top: Int, val right: Int, val bottom: Int) {
    val width: Int get() = right - left
    val height: Int get() = bottom - top
}

data class PixelSize(val width: Int, val height: Int)

object CropMath {

    /**
     * The largest rectangle with the target's aspect ratio, centred in the source image
     * (i.e. what `ContentScale.Crop` would show on a screen of [targetWidth]×[targetHeight]).
     */
    fun centerCrop(srcWidth: Int, srcHeight: Int, targetWidth: Int, targetHeight: Int): CropRect {
        require(srcWidth > 0 && srcHeight > 0) { "source must not be empty" }
        require(targetWidth > 0 && targetHeight > 0) { "target must not be empty" }
        // Compare ratios with integer cross multiplication to avoid rounding drift.
        val srcWider = srcWidth.toLong() * targetHeight > targetWidth.toLong() * srcHeight
        return if (srcWider) {
            val w = (srcHeight.toDouble() * targetWidth / targetHeight).roundToInt().coerceIn(1, srcWidth)
            val left = (srcWidth - w) / 2
            CropRect(left, 0, left + w, srcHeight)
        } else {
            val h = (srcWidth.toDouble() * targetHeight / targetWidth).roundToInt().coerceIn(1, srcHeight)
            val top = (srcHeight - h) / 2
            CropRect(0, top, srcWidth, top + h)
        }
    }

    /** Final bitmap size: the crop scaled down to the target, never upscaled. */
    fun outputSize(crop: CropRect, targetWidth: Int, targetHeight: Int): PixelSize {
        if (crop.width <= targetWidth && crop.height <= targetHeight) return PixelSize(crop.width, crop.height)
        val scale = minOf(targetWidth.toDouble() / crop.width, targetHeight.toDouble() / crop.height)
        return PixelSize(
            max(1, (crop.width * scale).roundToInt()),
            max(1, (crop.height * scale).roundToInt()),
        )
    }
}
