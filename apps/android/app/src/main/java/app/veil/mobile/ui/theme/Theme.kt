package app.veil.mobile.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.Typography
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

val VeilBg = Color(0xFF08090F)
val VeilPanel = Color(0xFF0F1018)
val VeilElevated = Color(0xFF151624)
val VeilViolet = Color(0xFFA78BFA)
val VeilVioletDeep = Color(0xFF7C5CFC)
val VeilMint = Color(0xFF5EEAD4)
val VeilText = Color(0xFFF3F1FA)
val VeilMuted = Color(0xFF8E8AA6)
val VeilDanger = Color(0xFFFB7185)
val VeilBorder = Color(0x14FFFFFF)

val VeilBackdrop = Brush.verticalGradient(
    colors = listOf(Color(0xFF0B0B14), VeilBg, Color(0xFF07070C)),
)

private val VeilColors = darkColorScheme(
    primary = VeilViolet,
    onPrimary = Color(0xFF100A1C),
    primaryContainer = Color(0xFF2B2148),
    onPrimaryContainer = Color(0xFFEDE7FF),
    secondary = VeilMint,
    onSecondary = Color(0xFF04201C),
    background = VeilBg,
    onBackground = VeilText,
    surface = VeilPanel,
    onSurface = VeilText,
    surfaceVariant = VeilElevated,
    onSurfaceVariant = VeilMuted,
    outline = Color(0xFF2A2A3B),
    error = VeilDanger,
)

private val VeilTypography = Typography(
    headlineLarge = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Bold, fontSize = 32.sp, letterSpacing = (-0.8).sp),
    headlineSmall = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.SemiBold, fontSize = 22.sp),
    titleMedium = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.SemiBold, fontSize = 16.sp),
    bodyLarge = TextStyle(fontFamily = FontFamily.SansSerif, fontSize = 15.sp, lineHeight = 22.sp),
    bodyMedium = TextStyle(fontFamily = FontFamily.SansSerif, fontSize = 13.sp, lineHeight = 19.sp),
    labelSmall = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Medium, fontSize = 10.sp, letterSpacing = 0.6.sp),
)

@Composable
fun VeilTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = VeilColors,
        typography = VeilTypography,
        content = content,
    )
}
