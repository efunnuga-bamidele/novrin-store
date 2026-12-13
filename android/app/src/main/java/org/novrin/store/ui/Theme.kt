package org.novrin.store.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

object Novrin {
    val Bg = Color(0xFF0B0D22)
    val Surface = Color(0xFF161A42)
    val Surface2 = Color(0xFF1D2252)
    val Violet = Color(0xFF7C5CFF)
    val Blue = Color(0xFF3FA9FF)
    val Teal = Color(0xFF2EE6C5)
    val Muted = Color(0xFFA3A8D6)
    val Dim = Color(0xFF6D72A3)
    val Text = Color(0xFFEEF0FF)
    val Gradient = Brush.linearGradient(listOf(Violet, Blue, Teal))
}

private val scheme = darkColorScheme(
    primary = Novrin.Violet,
    onPrimary = Color.White,
    secondary = Novrin.Teal,
    tertiary = Novrin.Blue,
    background = Novrin.Bg,
    onBackground = Novrin.Text,
    surface = Novrin.Bg,
    onSurface = Novrin.Text,
    surfaceVariant = Novrin.Surface,
    onSurfaceVariant = Novrin.Muted,
    surfaceContainer = Novrin.Surface,
    surfaceContainerHigh = Novrin.Surface2,
    outline = Color(0x33FFFFFF),
)

private val type = Typography(
    headlineMedium = TextStyle(fontSize = 28.sp, fontWeight = FontWeight.Bold),
    titleLarge = TextStyle(fontSize = 20.sp, fontWeight = FontWeight.Bold),
    titleMedium = TextStyle(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
    bodyMedium = TextStyle(fontSize = 14.sp, lineHeight = 21.sp),
    labelSmall = TextStyle(fontSize = 12.sp),
)

@Composable
fun NovrinTheme(content: @Composable () -> Unit) =
    MaterialTheme(colorScheme = scheme, typography = type, content = content)

fun parseAccent(hex: String?): Color = try {
    Color(android.graphics.Color.parseColor(hex ?: "#7c5cff"))
} catch (_: IllegalArgumentException) {
    Novrin.Violet
}
