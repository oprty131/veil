package app.veil.mobile.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.veil.mobile.R
import app.veil.mobile.ui.theme.VeilBorder
import app.veil.mobile.ui.theme.VeilMint
import app.veil.mobile.ui.theme.VeilPanel
import coil.compose.SubcomposeAsyncImage
import coil.compose.SubcomposeAsyncImageContent
import coil.request.ImageRequest

@Composable
fun VeilLogo(size: Dp) {
    androidx.compose.foundation.Image(
        painter = painterResource(R.drawable.veil_mark),
        contentDescription = "Veil",
        modifier = Modifier
            .size(size)
            .clip(RoundedCornerShape(size * 0.27f)),
        contentScale = ContentScale.Crop,
    )
}

@Composable
fun Avatar(
    name: String,
    url: String?,
    size: Dp,
    online: Boolean = false,
    grayscale: Boolean = false,
    modifier: Modifier = Modifier,
) {
    Box(modifier = modifier.size(size)) {
        val initials = VeilFormat.initials(name)
        val hue = VeilFormat.hue(name)
        // Discord greys a caller's avatar until they actually join the room,
        // then restores the real profile colour. Keep the fallback gradient in
        // the same greyscale so initials and photos behave identically.
        val filterSaturation by animateFloatAsState(
            targetValue = if (grayscale) 0f else 1f,
            animationSpec = tween(420),
            label = "avatar-colour",
        )
        val top by animateColorAsState(
            targetValue = Color.hsv(hue, if (grayscale) 0f else 0.55f, if (grayscale) 0.56f else 0.78f),
            animationSpec = tween(420),
            label = "avatar-top",
        )
        val bottom by animateColorAsState(
            targetValue = Color.hsv(hue, if (grayscale) 0f else 0.65f, if (grayscale) 0.38f else 0.46f),
            animationSpec = tween(420),
            label = "avatar-bottom",
        )
        val colourFilter = remember(filterSaturation) {
            ColorFilter.colorMatrix(ColorMatrix().apply { setToSaturation(filterSaturation) })
        }
        SubcomposeAsyncImage(
            model = ImageRequest.Builder(androidx.compose.ui.platform.LocalContext.current)
                .data(url)
                // Avatars should pop in from cache instantly; the 180 ms fade
                // made them look like they loaded late on every launch.
                .crossfade(false)
                .build(),
            contentDescription = name,
            contentScale = ContentScale.Crop,
            colorFilter = colourFilter,
            modifier = Modifier
                .size(size)
                .clip(CircleShape)
                .background(Brush.linearGradient(listOf(top, bottom))),
            loading = { Initials(initials, size, grayscale) },
            error = { Initials(initials, size, grayscale) },
            success = { SubcomposeAsyncImageContent() },
        )
        if (online) {
            Box(
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .size(size * 0.27f)
                    .clip(CircleShape)
                    .background(VeilMint),
            )
        }
    }
}

@Composable
private fun Initials(value: String, size: Dp, grayscale: Boolean = false) {
    Box(modifier = Modifier.size(size), contentAlignment = Alignment.Center) {
        Text(
            text = value,
            color = Color.White.copy(alpha = if (grayscale) 0.72f else 0.94f),
            fontSize = (size.value * 0.33f).sp,
            fontWeight = FontWeight.SemiBold,
        )
    }
}

@Composable
fun SectionLabel(text: String) {
    Text(
        text = text.uppercase(),
        color = app.veil.mobile.ui.theme.VeilMuted,
        fontSize = 9.sp,
        fontWeight = FontWeight.SemiBold,
        letterSpacing = 1.2.sp,
    )
}
