package com.tempforai.wallpaper.ui.theme

import android.os.Build
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext

private val Pink = Color(0xFFE91E63)
private val PinkDark = Color(0xFFFF8AB3)
private val Violet = Color(0xFF6C4BD8)
private val VioletDark = Color(0xFFC6B6FF)

private val LightColors = lightColorScheme(
    primary = Pink,
    onPrimary = Color.White,
    secondary = Violet,
    onSecondary = Color.White,
    tertiary = Color(0xFF00897B),
    background = Color(0xFFFFFBFE),
    surface = Color(0xFFFFFBFE),
)

private val DarkColors = darkColorScheme(
    primary = PinkDark,
    onPrimary = Color(0xFF5E0B2A),
    secondary = VioletDark,
    onSecondary = Color(0xFF2B1773),
    tertiary = Color(0xFF80CBC4),
    background = Color(0xFF121014),
    surface = Color(0xFF121014),
)

/** Material 3 theme with dynamic color on Android 12+ and a pink/violet fallback. */
@Composable
fun WallpaperTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    dynamicColor: Boolean = true,
    content: @Composable () -> Unit,
) {
    val colorScheme = when {
        dynamicColor && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> {
            val context = LocalContext.current
            if (darkTheme) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        }
        darkTheme -> DarkColors
        else -> LightColors
    }
    MaterialTheme(colorScheme = colorScheme, content = content)
}
