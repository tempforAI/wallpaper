package com.tempforai.wallpaper.wallpaper

import org.junit.Assert.assertEquals
import org.junit.Test

class CropMathTest {

    @Test
    fun landscapeImageOnPortraitScreenCropsTheSides() {
        val crop = CropMath.centerCrop(3840, 2160, 1080, 2400)
        assertEquals(2160, crop.height)
        assertEquals(972, crop.width) // 2160 * 1080 / 2400
        assertEquals((3840 - 972) / 2, crop.left)
        assertEquals(0, crop.top)
    }

    @Test
    fun tallImageOnPortraitScreenCropsTopAndBottom() {
        val crop = CropMath.centerCrop(1000, 4000, 1080, 1920)
        assertEquals(1000, crop.width)
        assertEquals(1778, crop.height) // 1000 * 1920 / 1080 rounded
        assertEquals((4000 - 1778) / 2, crop.top)
    }

    @Test
    fun sameRatioKeepsEverything() {
        assertEquals(CropRect(0, 0, 1080, 1920), CropMath.centerCrop(1080, 1920, 540, 960))
    }

    @Test
    fun outputNeverUpscales() {
        val small = CropRect(0, 0, 500, 900)
        assertEquals(PixelSize(500, 900), CropMath.outputSize(small, 1080, 1920))

        val big = CropRect(0, 0, 2160, 3840)
        assertEquals(PixelSize(1080, 1920), CropMath.outputSize(big, 1080, 1920))
    }
}
