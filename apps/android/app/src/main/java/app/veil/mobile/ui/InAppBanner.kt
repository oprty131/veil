package app.veil.mobile.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.roundToInt
import app.veil.mobile.data.AppModel

/**
 * Discord-style foreground banner. System notifications are intentionally
 * suppressed while the app is open; this is the lighter, in-app equivalent and
 * taps straight into the DM instead of opening the default notification shell.
 */
@Composable
fun InAppBannerHost(model: AppModel, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 12.dp, vertical = 8.dp)) {
        AnimatedContent(
            targetState = model.inAppBanner,
            transitionSpec = {
                (slideInVertically { -it } + fadeIn()) togetherWith
                    (slideOutVertically { -it } + fadeOut())
            },
            label = "in-app-banner",
        ) { banner ->
            if (banner != null) {
                val offsetY = remember(banner) { Animatable(0f) }
                val scope = rememberCoroutineScope()
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .offset { IntOffset(0, offsetY.value.roundToInt()) }
                        .graphicsLayer { alpha = 1f - (abs(offsetY.value) / 220f).coerceAtMost(0.7f) }
                        .clip(RoundedCornerShape(18.dp))
                        .background(Color(0xFF2B2D31))
                        .clickable { model.openInAppBanner() }
                        .pointerInput(banner) {
                            detectVerticalDragGestures(
                                onVerticalDrag = { change, amount ->
                                    change.consume()
                                    scope.launch { offsetY.snapTo(offsetY.value + amount) }
                                },
                                onDragEnd = {
                                    scope.launch {
                                        if (abs(offsetY.value) > 48f) {
                                            val target = if (offsetY.value < 0) -300f else 300f
                                            offsetY.animateTo(target)
                                            model.dismissInAppBanner()
                                        } else {
                                            offsetY.animateTo(0f, spring(stiffness = 700f))
                                        }
                                    }
                                },
                                onDragCancel = {
                                    scope.launch { offsetY.animateTo(0f, spring(stiffness = 700f)) }
                                },
                            )
                        }
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Avatar(banner.senderName, banner.avatarUrl, 40.dp)
                    Spacer(Modifier.width(10.dp))
                    Column(Modifier.weight(1f)) {
                        Text(
                            banner.senderName,
                            color = Color(0xFFF2F3F5),
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (banner.replyTo != null) {
                            Text(
                                "↪ ${banner.replyTo}",
                                color = Color(0xFFAAB4FF),
                                fontSize = 10.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        Text(
                            banner.body,
                            color = Color(0xFFD5D8DC),
                            fontSize = 12.sp,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
}
