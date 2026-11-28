package app.veil.mobile.ui

import androidx.compose.foundation.Canvas
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import kotlin.math.max

/**
 * Stable pseudo-random bar heights for a clip. The same attachment always draws
 * the same shape, so the waveform does not shimmer while the player ticks.
 */
fun waveformBars(seed: String, count: Int = 34): List<Float> {
    var state = seed.hashCode().toLong() or 1L
    return List(count) {
        state = state * 6364136223846793005L + 1442695040888963407L
        val value = ((state ushr 33).toInt() and 0x7fff) / 32767f
        0.28f + value * 0.72f
    }
}

@Composable
fun Waveform(
    progress: Float,
    bars: List<Float>,
    modifier: Modifier = Modifier,
    playedColor: Color,
    restColor: Color,
) {
    Canvas(modifier = modifier) {
        if (bars.isEmpty()) return@Canvas
        val gap = 3.dp.toPx()
        val barWidth = max(1.5.dp.toPx(), (size.width - gap * (bars.size - 1)) / bars.size)
        val clamped = progress.coerceIn(0f, 1f)
        bars.forEachIndexed { index, value ->
            val height = size.height * value
            val x = index * (barWidth + gap)
            val played = (index + 0.5f) / bars.size <= clamped
            drawRoundRect(
                color = if (played) playedColor else restColor,
                topLeft = Offset(x, (size.height - height) / 2f),
                size = Size(barWidth, height),
                cornerRadius = CornerRadius(barWidth / 2f, barWidth / 2f),
            )
        }
    }
}
