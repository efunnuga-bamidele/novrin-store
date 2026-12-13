package org.novrin.store.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

/** Same palette as the website: neutral surfaces, one brand accent. Follows the system light/dark setting. */
private val light = lightColorScheme(
    primary = Color(0xFF3554D1),
    onPrimary = Color.White,
    primaryContainer = Color(0xFFEAEEFC),
    onPrimaryContainer = Color(0xFF1C2E80),
    secondary = Color(0xFF3554D1),
    background = Color.White,
    onBackground = Color(0xFF15171C),
    surface = Color.White,
    onSurface = Color(0xFF15171C),
    surfaceVariant = Color(0xFFF5F6F8),
    onSurfaceVariant = Color(0xFF5D6270),
    surfaceContainer = Color(0xFFF5F6F8),
    surfaceContainerHigh = Color(0xFFECEEF2),
    outline = Color(0xFF8A8F9C),
    outlineVariant = Color(0xFFE3E5EA),
    error = Color(0xFFC62828),
)

private val dark = darkColorScheme(
    primary = Color(0xFF8BA2FF),
    onPrimary = Color(0xFF0F1424),
    primaryContainer = Color(0xFF1E2540),
    onPrimaryContainer = Color(0xFFD5DDFF),
    secondary = Color(0xFF8BA2FF),
    background = Color(0xFF111318),
    onBackground = Color(0xFFE9EAEE),
    surface = Color(0xFF111318),
    onSurface = Color(0xFFE9EAEE),
    surfaceVariant = Color(0xFF1A1D24),
    onSurfaceVariant = Color(0xFFA2A7B3),
    surfaceContainer = Color(0xFF1A1D24),
    surfaceContainerHigh = Color(0xFF232731),
    outline = Color(0xFF767B88),
    outlineVariant = Color(0xFF2B2F3A),
    error = Color(0xFFFF8A80),
)

/** Named roles used across the screens; each reads the current theme. */
object Novrin {
    val Bg: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.background
    val Surface: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.surfaceContainer
    val Surface2: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.surfaceContainerHigh
    val Accent: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.primary
    val AccentSoft: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.primaryContainer
    val Text: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.onSurface
    val Muted: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.onSurfaceVariant
    val Dim: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.outline
    val Line: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.outlineVariant
    val Error: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.error
    val AccentBrush: Brush @Composable @ReadOnlyComposable get() = SolidColor(MaterialTheme.colorScheme.primary)
}

private val type = Typography(
    headlineMedium = TextStyle(fontSize = 26.sp, fontWeight = FontWeight.Bold),
    titleLarge = TextStyle(fontSize = 19.sp, fontWeight = FontWeight.SemiBold),
    titleMedium = TextStyle(fontSize = 16.sp, fontWeight = FontWeight.Medium),
    bodyMedium = TextStyle(fontSize = 14.sp, lineHeight = 21.sp),
    labelSmall = TextStyle(fontSize = 12.sp),
)

@Composable
fun NovrinTheme(content: @Composable () -> Unit) =
    MaterialTheme(colorScheme = if (isSystemInDarkTheme()) dark else light, typography = type, content = content)

fun parseAccent(hex: String?): Color = try {
    Color(android.graphics.Color.parseColor(hex ?: "#3554d1"))
} catch (_: IllegalArgumentException) {
    Color(0xFF3554D1)
}
