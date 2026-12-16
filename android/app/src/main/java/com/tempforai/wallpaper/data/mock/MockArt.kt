package com.tempforai.wallpaper.data.mock

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.Shader
import java.util.Random

/** Deterministic generative artwork for demo wallpapers (works offline). */
object MockArt {

    fun render(seed: String, width: Int, height: Int): Bitmap {
        val w = width.coerceIn(8, 2048)
        val h = height.coerceIn(8, 2048)
        val random = Random(seed.hashCode().toLong() * 7919L)
        val hue = random.nextFloat() * 360f
        val c1 = Color.HSVToColor(floatArrayOf(hue, 0.55f + random.nextFloat() * 0.3f, 0.9f))
        val c2 = Color.HSVToColor(floatArrayOf((hue + 40f + random.nextFloat() * 80f) % 360f, 0.65f, 0.6f))
        val c3 = Color.HSVToColor(floatArrayOf((hue + 180f) % 360f, 0.5f, 0.3f))

        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.shader = LinearGradient(
            0f, 0f, w.toFloat(), h.toFloat(),
            intArrayOf(c1, c2, c3), null, Shader.TileMode.CLAMP,
        )
        canvas.drawRect(0f, 0f, w.toFloat(), h.toFloat(), paint)

        val blobs = 3 + random.nextInt(3)
        repeat(blobs) {
            val cx = random.nextFloat() * w
            val cy = random.nextFloat() * h
            val radius = (0.25f + random.nextFloat() * 0.45f) * maxOf(w, h)
            val glow = Color.HSVToColor(110, floatArrayOf((hue + random.nextFloat() * 120f) % 360f, 0.4f, 1f))
            paint.shader = RadialGradient(cx, cy, radius, glow, Color.TRANSPARENT, Shader.TileMode.CLAMP)
            canvas.drawCircle(cx, cy, radius, paint)
        }
        return bitmap
    }
}
