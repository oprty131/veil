package app.veil.mobile.ui

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.OpenInNew
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.veil.mobile.core.Attachment
import app.veil.mobile.data.AppModel
import coil.compose.AsyncImage

/** Full-screen swipeable gallery for every photo in one message. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun MediaGalleryDialog(
    attachments: List<Attachment>,
    startIndex: Int,
    onDismiss: () -> Unit,
) {
    if (attachments.isEmpty()) return
    val pager = rememberPagerState(
        initialPage = startIndex.coerceIn(0, attachments.lastIndex),
        pageCount = { attachments.size },
    )
    val context = LocalContext.current
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        Box(Modifier.fillMaxSize().background(Color.Black)) {
            HorizontalPager(state = pager, modifier = Modifier.fillMaxSize()) { page ->
                val attachment = attachments[page]
                AsyncImage(
                    model = galleryModel(attachment),
                    contentDescription = attachment.filename,
                    contentScale = ContentScale.Fit,
                    modifier = Modifier.fillMaxSize().padding(12.dp),
                )
            }
            val current = attachments[pager.currentPage]
            val remote = current.url.takeIf { it.startsWith("http://") || it.startsWith("https://") }
            Row(
                modifier = Modifier.align(Alignment.TopEnd).padding(12.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (remote != null) {
                    IconButton(
                        onClick = {
                            runCatching {
                                context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(remote)))
                            }
                        },
                        modifier = Modifier
                            .size(38.dp)
                            .background(Color.Black.copy(alpha = 0.5f), CircleShape),
                    ) {
                        Icon(Icons.Outlined.OpenInNew, contentDescription = "Open image in browser", tint = Color.White, modifier = Modifier.size(18.dp))
                    }
                    IconButton(
                        onClick = { downloadMedia(context, remote, current.filename) },
                        modifier = Modifier
                            .size(38.dp)
                            .background(Color.Black.copy(alpha = 0.5f), CircleShape),
                    ) {
                        Icon(Icons.Outlined.Download, contentDescription = "Download image", tint = Color.White, modifier = Modifier.size(18.dp))
                    }
                }
                IconButton(
                    onClick = onDismiss,
                    modifier = Modifier
                        .size(38.dp)
                        .background(Color.Black.copy(alpha = 0.5f), CircleShape),
                ) {
                    Icon(Icons.Outlined.Close, contentDescription = "Close gallery", tint = Color.White, modifier = Modifier.size(20.dp))
                }
            }
            if (attachments.size > 1) {
                Text(
                    "${pager.currentPage + 1} / ${attachments.size}",
                    color = Color.White,
                    fontSize = 11.sp,
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .padding(20.dp)
                        .background(Color.Black.copy(alpha = 0.45f), RoundedCornerShape(20.dp))
                        .padding(horizontal = 10.dp, vertical = 5.dp),
                )
            }
        }
    }
}

private fun galleryModel(attachment: Attachment): Any {
    val url = attachment.url
    return when {
        url.startsWith("content://") || url.startsWith("http") -> url
        url.startsWith("file://") -> Uri.parse(url)
        else -> url
    }
}
