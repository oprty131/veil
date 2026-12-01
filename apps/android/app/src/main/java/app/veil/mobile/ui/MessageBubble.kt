package app.veil.mobile.ui

import android.content.ActivityNotFoundException
import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.content.Intent
import android.net.Uri
import android.widget.MediaController
import android.widget.Toast
import android.widget.VideoView
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Reply
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.geometry.isSpecified
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import androidx.core.content.FileProvider
import app.veil.mobile.core.Attachment
import app.veil.mobile.core.Conversation
import app.veil.mobile.core.Message
import app.veil.mobile.data.AppModel
import app.veil.mobile.ui.theme.VeilBorder
import app.veil.mobile.ui.theme.VeilElevated
import app.veil.mobile.ui.theme.VeilMint
import app.veil.mobile.ui.theme.VeilMuted
import app.veil.mobile.ui.theme.VeilText
import app.veil.mobile.ui.theme.VeilViolet
import coil.compose.AsyncImage
import kotlinx.coroutines.delay
import coil.request.ImageRequest
import coil.request.videoFrameMillis
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/**
 * Discord-like cards: landscape media fills the bubble width, portrait clips
 * get a tall TikTok-style card instead of a squashed letterbox.
 */
private fun isPortrait(attachment: Attachment): Boolean {
    val width = attachment.width ?: return false
    val height = attachment.height ?: return false
    return height > width * 1.15f
}

private fun mediaAspect(attachment: Attachment): Float {
    val width = attachment.width ?: return 16f / 9f
    val height = attachment.height ?: return 16f / 9f
    if (width <= 0 || height <= 0) return 16f / 9f
    return (width.toFloat() / height.toFloat()).coerceIn(0.62f, 1.9f)
}

/** Width for one media card: portrait clips stay narrower so they fit the chat. */
private fun mediaWidth(attachment: Attachment): androidx.compose.ui.unit.Dp =
    if (isPortrait(attachment)) 258.dp else 344.dp

/**
 * Explicit card size that keeps the picture's own shape: the width comes from
 * the bubble, the height from the real aspect ratio, capped so a tall phone
 * clip still fits on screen. No cropping, no letterboxing.
 */
/** Shrink a natural size into the card limits without ever changing its shape. */
private fun fitCard(
    naturalWidth: androidx.compose.ui.unit.Dp,
    naturalHeight: androidx.compose.ui.unit.Dp,
): Pair<androidx.compose.ui.unit.Dp, androidx.compose.ui.unit.Dp> {
    val maxWidth = 340.dp
    val maxHeight = 440.dp
    if (naturalWidth <= 0.dp || naturalHeight <= 0.dp) return maxWidth to (maxWidth * 9f / 16f)
    var w = naturalWidth
    var h = naturalHeight
    if (w > maxWidth) {
        h = h * (maxWidth / w)
        w = maxWidth
    }
    if (h > maxHeight) {
        w = w * (maxHeight / h)
        h = maxHeight
    }
    return w to h
}

private fun mediaCardSize(attachment: Attachment): Pair<androidx.compose.ui.unit.Dp, androidx.compose.ui.unit.Dp> {
    val maxWidth = mediaWidth(attachment)
    val maxHeight = 440.dp
    val width = attachment.width ?: 0
    val height = attachment.height ?: 0
    if (width <= 0 || height <= 0) return maxWidth to (maxWidth * 9f / 16f)
    var w = maxWidth
    var h = w * height.toFloat() / width.toFloat()
    if (h > maxHeight) {
        h = maxHeight
        w = h * width.toFloat() / height.toFloat()
    }
    return w to h
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun MessageBubble(
    message: Message,
    conversation: Conversation,
    model: AppModel,
    highlighted: Boolean = false,
    onJumpTo: ((String) -> Unit)? = null,
) {
    val mine = message.senderId == model.me
    val sender = conversation.members.firstOrNull { it.id == message.senderId }
    val clipboard = LocalClipboardManager.current
    val context = LocalContext.current
    var menu by remember { mutableStateOf(false) }
    val deleted = message.deletedAt != null
    val text = message.body.text?.takeIf { it.isNotBlank() }
    val caption = message.body.caption?.takeIf { it.isNotBlank() }
    val mediaOnly = message.attachments.isNotEmpty() && text == null && caption == null
    val replyLeading = model.replyDirection == "leading"
    var swipe by remember(message.id, model.replyDirection) { mutableStateOf(0f) }
    var galleryRequest by remember(message.id) { mutableStateOf<Pair<List<Attachment>, Int>?>(null) }
    val swipeLimit = with(androidx.compose.ui.platform.LocalDensity.current) { 84.dp.toPx() }
    val swipeTrigger = with(androidx.compose.ui.platform.LocalDensity.current) { 52.dp.toPx() }
    val highlightColor = VeilViolet.copy(alpha = 0.22f)

    Box(modifier = Modifier.fillMaxWidth()) {
        // Reply affordance behind the row while dragging. It always sits on the
        // leading edge, like iOS: your own bubble slides right to reveal it too.
        if (swipe > 0f) {
            Box(
                modifier = Modifier
                    .align(if (replyLeading) Alignment.CenterStart else Alignment.CenterEnd)
                    .padding(horizontal = 16.dp)
                    .size(26.dp)
                    .clip(CircleShape)
                    .background(VeilViolet.copy(alpha = (swipe / swipeLimit).coerceIn(0f, 1f) * 0.6f)),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    Icons.Outlined.Reply,
                    contentDescription = null,
                    tint = VeilText.copy(alpha = 0.85f),
                    modifier = Modifier.size(14.dp),
                )
            }
        }
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .offset { androidx.compose.ui.unit.IntOffset((if (replyLeading) swipe else -swipe).toInt(), 0) }
                .pointerInput(message.id, model.replyDirection) {
                    detectHorizontalDragGestures(
                        onDragEnd = {
                            if (swipe >= swipeTrigger) model.reply(message)
                            swipe = 0f
                        },
                        onDragCancel = { swipe = 0f },
                    ) { change, amount ->
                        // The Gestures setting picks which direction reveals
                        // the reply arrow; only that direction consumes drags.
                        val next = if (replyLeading) {
                            (swipe + amount).coerceIn(0f, swipeLimit)
                        } else {
                            (swipe - amount).coerceIn(0f, swipeLimit)
                        }
                        if (next > 0f) {
                            swipe = next
                            change.consume()
                        }
                    }
                }
                .padding(vertical = 3.dp),
            horizontalArrangement = if (mine) Arrangement.End else Arrangement.Start,
            verticalAlignment = Alignment.Top,
        ) {
        if (!mine) {
            Avatar(sender?.displayName ?: "Member", sender?.avatarUrl, 31.dp)
            Spacer(Modifier.width(8.dp))
        }
        Column(
            horizontalAlignment = if (mine) Alignment.End else Alignment.Start,
            modifier = Modifier.widthIn(max = if (message.attachments.isNotEmpty()) 344.dp else 330.dp),
        ) {
            if (!mine) {
                Text(
                    sender?.displayName ?: "Member",
                    color = VeilText.copy(alpha = 0.88f),
                    fontSize = 11.sp,
                    fontWeight = FontWeight.SemiBold,
                )
                Spacer(Modifier.height(2.dp))
            }

            Box {
                Column(
                    modifier = Modifier
                        .clip(RoundedCornerShape(if (mediaOnly) 10.dp else 13.dp))
                        .background(
                            if (highlighted) highlightColor
                            else if (mediaOnly) Color.Transparent
                            else if (mine) VeilViolet.copy(alpha = 0.16f)
                            else VeilElevated.copy(alpha = 0.92f),
                        )
                        .combinedClickable(
                            onClick = {},
                            onLongClick = { menu = true },
                        )
                        .padding(
                            horizontal = if (mediaOnly) 0.dp else 11.dp,
                            vertical = if (mediaOnly) 0.dp else 8.dp,
                        ),
                    verticalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    if (!deleted && message.replyTo != null) {
                        val target = model.selectedMessages.firstOrNull { it.id == message.replyTo }
                        val specific = message.body.replyAttachmentId?.let { id ->
                            target?.attachments?.firstOrNull { it.id == id }
                        }
                        val visual = specific?.takeIf { it.isImage || it.isVideo }
                            ?: if (message.body.replyAttachmentId == null) {
                                target?.attachments?.firstOrNull { it.isImage || it.isVideo }
                            } else null
                        ReplyQuote(
                            name = target?.senderId?.let { id ->
                                conversation.members.firstOrNull { it.id == id }?.displayName
                            } ?: "Message",
                            snippet = specific?.filename
                                ?: target?.let { replySnippet(it) } ?: "Original message",
                            attachment = visual,
                            onOpen = message.replyTo?.let { id -> { onJumpTo?.invoke(id) } },
                        )
                    }
                    if (!deleted) {
                        // Pictures and clips share a grid; documents and voice
                        // notes stay as full-width rows, matching iOS. A PDF in
                        // a 150 pt grid cell was squashed and unreadable.
                        val visual = message.attachments.filter { it.isImage || it.isVideo }
                        val files = message.attachments.filter { !it.isImage && !it.isVideo }
                        if (visual.size > 1) {
                            MediaGrid(
                                visual,
                                model,
                                message.clientId,
                                onReply = { target -> model.reply(message, target) },
                                onOpen = { index -> galleryRequest = visual to index },
                            )
                        } else {
                            visual.forEach { attachment ->
                                AttachmentView(attachment, model, message.clientId) {
                                    model.reply(message, attachment)
                                }
                            }
                        }
                        files.forEach { attachment ->
                            AttachmentView(attachment, model, message.clientId)
                        }
                    }
                    when {
                        deleted -> Text(
                            "This message was deleted",
                            color = VeilMuted,
                            fontSize = 12.sp,
                            fontStyle = FontStyle.Italic,
                        )
                        message.type == "call" -> Text(
                            text ?: "Call",
                            color = VeilText,
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Medium,
                        )
                        text != null -> {
                            val link = firstLink(text)
                            val display = displayWithoutLink(text)
                            if (display.isNotEmpty()) {
                                androidx.compose.foundation.text.BasicText(
                                    text = display,
                                    style = androidx.compose.ui.text.TextStyle(
                                        color = VeilText,
                                        fontSize = 14.sp,
                                        lineHeight = 20.sp,
                                    ),
                                )
                            }
                            if (link != null) {
                                Text(
                                    link,
                                    color = Color(0xFF5AA9FF),
                                    fontSize = 14.sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier
                                        .clickable { openInAppBrowser(context, link) }
                                        .padding(vertical = 2.dp),
                                )
                            }
                        }
                        else -> Unit
                    }
                    if (!deleted && caption != null && message.attachments.isNotEmpty()) {
                        Text(caption, color = VeilText.copy(alpha = 0.9f), fontSize = 12.sp)
                    }
                }

                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    if (!deleted) {
                        DropdownMenuItem(
                            text = { Text("Reply", fontSize = 12.sp) },
                            leadingIcon = { Icon(Icons.Outlined.Reply, contentDescription = null, modifier = Modifier.size(16.dp)) },
                            onClick = {
                                model.reply(message)
                                menu = false
                            },
                        )
                    }
                    if (mine && !deleted && message.attachments.isEmpty() && text != null) {
                        DropdownMenuItem(
                            text = { Text("Edit message", fontSize = 12.sp) },
                            leadingIcon = { Icon(Icons.Outlined.Edit, contentDescription = null, modifier = Modifier.size(16.dp)) },
                            onClick = {
                                model.startEdit(message)
                                menu = false
                            },
                        )
                    }
                    if (!deleted && text != null) {
                        DropdownMenuItem(
                            text = { Text("Copy text", fontSize = 12.sp) },
                            leadingIcon = { Icon(Icons.Outlined.ContentCopy, contentDescription = null, modifier = Modifier.size(16.dp)) },
                            onClick = {
                                clipboard.setText(AnnotatedString(text))
                                menu = false
                            },
                        )
                    }
                    if (mine && !deleted) {
                        DropdownMenuItem(
                            text = { Text("Delete message", fontSize = 12.sp, color = app.veil.mobile.ui.theme.VeilDanger) },
                            leadingIcon = { Icon(Icons.Outlined.Delete, contentDescription = null, tint = app.veil.mobile.ui.theme.VeilDanger, modifier = Modifier.size(16.dp)) },
                            onClick = {
                                model.deleteMessage(message)
                                menu = false
                            },
                        )
                    }
                }
            }

            Row(verticalAlignment = Alignment.CenterVertically) {
                val stamp = when {
                    message.editedAt != null -> VeilFormat.clock(message.createdAt) + " · edited"
                    else -> VeilFormat.clock(message.createdAt)
                }
                if (stamp.isNotBlank()) {
                    Text(stamp, color = VeilMuted.copy(alpha = 0.65f), fontSize = 8.sp)
                }
            }
        }
    }
    }
    galleryRequest?.let { (items, start) ->
        MediaGalleryDialog(items, start) { galleryRequest = null }
    }
}

private fun replySnippet(message: Message): String =
    message.body.text ?: message.body.caption ?: when {
        message.attachments.any { it.isAudio } -> "Voice message"
        message.attachments.any { it.isVideo } -> "Video"
        message.attachments.any { it.isImage } -> "Photo"
        message.attachments.isNotEmpty() -> message.attachments.first().filename
        else -> "Message"
    }

private fun replyThumbModel(attachment: Attachment): Any {
    val url = attachment.url
    return when {
        url.startsWith("content://") || url.startsWith("http") -> url
        url.startsWith("file://") -> Uri.parse(url)
        else -> File(url)
    }
}

@Composable
private fun ReplyQuote(
    name: String,
    snippet: String,
    attachment: Attachment? = null,
    onOpen: (() -> Unit)?,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(8.dp))
            .background(Color.White.copy(alpha = 0.06f))
            .then(if (onOpen != null) Modifier.clickable { onOpen() } else Modifier)
            .padding(horizontal = 8.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .width(2.dp)
                .height(24.dp)
                .clip(RoundedCornerShape(2.dp))
                .background(VeilViolet),
        )
        Spacer(Modifier.width(7.dp))
        if (attachment != null) {
            AsyncImage(
                model = replyThumbModel(attachment),
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.size(28.dp).clip(RoundedCornerShape(6.dp)),
            )
            Spacer(Modifier.width(7.dp))
        }
        Column {
            Text(name, color = VeilViolet, fontSize = 10.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(snippet, color = VeilMuted, fontSize = 10.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

private val anyLink = Regex("https?://[^\\s]+")

/** First link in a message, even when it has a caption around it. */
private fun firstLink(text: String): String? {
    val match = anyLink.find(text) ?: return null
    return match.value.trimEnd('.', ',', ')', ']', '!', '?', ';', ':', '\'')
}

/**
 * Removes the first link by range so trailing punctuation and surrounding
 * whitespace do not leave a duplicate behind. The old string replace missed
 * when the visible URL was trimmed but the match was not.
 */
private fun displayWithoutLink(text: String): String {
    val match = anyLink.find(text) ?: return text
    val value = match.value.trimEnd('.', ',', ')', ']', '!', '?', ';', ':', '\'')
    if (value.isEmpty()) return text
    val end = match.range.first + value.length
    if (end > text.length) return text
    return (text.substring(0, match.range.first) + text.substring(end))
        .replace("  ", " ")
        .replace(" \n", "\n")
        .replace("\n ", "\n")
        .trim()
}

@Composable
private fun LinkEmbed(text: String, model: AppModel) {
    var info by remember(text) { mutableStateOf<app.veil.mobile.data.EmbedInfo?>(null) }
    var loading by remember(text) { mutableStateOf(true) }
    var playing by remember(text) { mutableStateOf(false) }
    LaunchedEffect(text) {
        info = model.resolveEmbed(text)
        loading = false
    }
    val resolved = info
    when {
        resolved != null -> {
            var poster by remember(resolved.url) { mutableStateOf<Bitmap?>(null) }
            var aspect by remember(resolved.url) { mutableStateOf(16f / 9f) }
            LaunchedEffect(resolved.url) {
                withContext(Dispatchers.IO) {
                    val frame = VideoThumbnails.loadPoster(resolved.url)
                    if (frame != null) {
                        poster = frame
                        aspect = frame.width.toFloat() / frame.height.toFloat().coerceAtLeast(1f)
                    }
                }
            }
            var cardWidth = 300.dp
            var cardHeight = cardWidth / aspect.coerceIn(0.5f, 2.2f)
            if (cardHeight > 400.dp) {
                cardHeight = 400.dp
                cardWidth = cardHeight * aspect.coerceIn(0.5f, 2.2f)
            }
            Box(
                modifier = Modifier
                    .size(cardWidth, cardHeight)
                    .clip(RoundedCornerShape(14.dp))
                    .background(Color.Black.copy(alpha = 0.22f))
                    .clickable { playing = true },
                contentAlignment = Alignment.Center,
            ) {
                val frame = poster
                if (frame != null) {
                    Image(
                        bitmap = frame.asImageBitmap(),
                        contentDescription = resolved.title,
                        contentScale = ContentScale.Fit,
                        modifier = Modifier.fillMaxSize(),
                    )
                } else {
                    CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp, color = VeilViolet)
                }
                Box(
                    modifier = Modifier
                        .size(46.dp)
                        .clip(RoundedCornerShape(50))
                        .background(Color.Black.copy(alpha = 0.5f)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Filled.PlayArrow, contentDescription = "Play link", tint = Color.White, modifier = Modifier.size(28.dp))
                }
            }
            if (playing) VideoPlayerDialog(resolved.url) { playing = false }
        }
        loading -> Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.padding(vertical = 2.dp),
        ) {
            CircularProgressIndicator(modifier = Modifier.size(12.dp), strokeWidth = 1.6.dp, color = VeilMuted)
            Spacer(Modifier.width(6.dp))
            Text("Loading preview…", color = VeilMuted, fontSize = 10.sp)
        }
        else -> {
            val context = LocalContext.current
            Text(
                runCatching { Uri.parse(text).host }.getOrNull() ?: text,
                color = VeilViolet,
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                modifier = Modifier
                    .clip(RoundedCornerShape(10.dp))
                    .background(VeilElevated.copy(alpha = 0.5f))
                    .clickable { openInAppBrowser(context, text) }
                    .padding(horizontal = 9.dp, vertical = 7.dp),
            )
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun MediaGrid(
    attachments: List<Attachment>,
    model: AppModel,
    clientId: String?,
    onReply: ((Attachment) -> Unit)? = null,
    onOpen: ((Int) -> Unit)? = null,
) {
    val columns = if (attachments.size == 3) 3 else 2
    Column(
        modifier = Modifier.widthIn(max = 344.dp).fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        attachments.chunked(columns).forEach { row ->
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                row.forEach { attachment ->
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .aspectRatio(1f)
                            .clip(RoundedCornerShape(10.dp)),
                    ) {
                        MediaCell(
                            attachment,
                            model,
                            clientId,
                            attachments.indexOf(attachment),
                            onReply,
                            onOpen,
                        )
                    }
                }
                repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun MediaCell(
    attachment: Attachment,
    model: AppModel,
    clientId: String?,
    index: Int,
    onReply: ((Attachment) -> Unit)? = null,
    onOpen: ((Int) -> Unit)? = null,
) {
    var path by remember(attachment.id) { mutableStateOf<String?>(null) }
    var viewer by remember(attachment.id) { mutableStateOf(false) }
    var playing by remember(attachment.id) { mutableStateOf(false) }
    var thumbnail by remember(attachment.id) { mutableStateOf<Bitmap?>(null) }

    LaunchedEffect(attachment.id) {
        val local = attachment.url.startsWith("content://") || attachment.url.startsWith("file://")
        path = if (local || attachment.isImage || attachment.isVideo) {
            if (attachment.url.startsWith("http") || local) attachment.url else model.mediaPath(attachment)
        } else {
            model.mediaPath(attachment)
        }
        if (attachment.isVideo && path != null) {
            thumbnail = withContext(Dispatchers.IO) { VideoThumbnails.loadNow(path!!) }
        }
    }

    val source = path ?: return
    val modelAny: Any = when {
        source.startsWith("http") || source.startsWith("content://") -> source
        source.startsWith("file://") -> Uri.parse(source)
        else -> File(source)
    }

    if (attachment.isVideo) {
        Box(
            Modifier.fillMaxSize()
                .background(Color.Black.copy(alpha = 0.2f))
                .combinedClickable(
                    onClick = { playing = true },
                    onLongClick = { onReply?.invoke(attachment) },
                ),
        ) {
            val frame = thumbnail
            if (frame != null) {
                Image(frame.asImageBitmap(), contentDescription = "Video", contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
            } else {
                AsyncImage(
                    model = ImageRequest.Builder(LocalContext.current).data(source).videoFrameMillis(1_000).build(),
                    contentDescription = "Video",
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }
            Box(
                modifier = Modifier.align(Alignment.Center).size(34.dp).clip(RoundedCornerShape(50)).background(Color.Black.copy(alpha = 0.45f)),
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Filled.PlayArrow, contentDescription = null, tint = Color.White, modifier = Modifier.size(20.dp))
            }
            UploadScrim(model.uploads[attachment.id], clientId, attachment.id, model)
            if (playing) VideoPlayerDialog(source) { playing = false }
        }
    } else {
        Box(Modifier.fillMaxSize()) {
            AsyncImage(
                model = modelAny,
                contentDescription = attachment.filename,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize().combinedClickable(
                    onClick = { if (onOpen != null) onOpen(index) else viewer = true },
                    onLongClick = { onReply?.invoke(attachment) },
                ),
            )
            UploadScrim(model.uploads[attachment.id], clientId, attachment.id, model)
        }
        if (viewer) ImageViewerDialog(model = modelAny, filename = attachment.filename) { viewer = false }
    }
}

@Composable
private fun androidx.compose.foundation.layout.BoxScope.UploadScrim(
    state: app.veil.mobile.data.UploadState?,
    clientId: String?,
    localId: String,
    model: AppModel,
) {
    if (state == null) return
    Box(Modifier.matchParentSize().background(Color.Black.copy(alpha = 0.38f))) {
        if (state.failed != null) {
            Column(
                modifier = Modifier
                    .align(Alignment.Center)
                    .clip(RoundedCornerShape(8.dp))
                    .clickable(enabled = clientId != null) { clientId?.let { model.retryAttachment(it, localId) } }
                    .padding(6.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text("Upload failed", color = Color.White, fontSize = 10.sp, fontWeight = FontWeight.SemiBold)
                Text("Tap to retry", color = Color.White.copy(alpha = 0.8f), fontSize = 9.sp)
            }
        } else {
            CircularProgressIndicator(
                modifier = Modifier.align(Alignment.Center).size(20.dp),
                strokeWidth = 2.dp,
                color = Color.White,
            )
        }
        if (clientId != null && state.cancellable) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(4.dp)
                    .size(22.dp)
                    .clip(CircleShape)
                    .background(Color.Black.copy(alpha = 0.62f))
                    .clickable { model.cancelAttachment(clientId, localId) },
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    Icons.Outlined.Close,
                    contentDescription = "Cancel upload",
                    tint = Color.White,
                    modifier = Modifier.size(12.dp),
                )
            }
        }
    }
}

@Composable
@OptIn(ExperimentalFoundationApi::class)
internal fun AttachmentView(
    attachment: Attachment,
    model: AppModel,
    clientId: String? = null,
    onReply: (() -> Unit)? = null,
) {
    val context = LocalContext.current
    var path by remember(attachment.id) { mutableStateOf<String?>(null) }
    var failed by remember(attachment.id) { mutableStateOf(false) }
    var viewer by remember(attachment.id) { mutableStateOf(false) }

    LaunchedEffect(attachment.id, attachment.url) {
        if (attachment.url.isBlank()) {
            path = null
            failed = true
            return@LaunchedEffect
        }
        // Play videos directly from the signed, range-capable URL. Downloading
        // the whole file first made large videos look broken and delayed playback.
        val local = attachment.url.startsWith("content://") || attachment.url.startsWith("file://")
        val remote = attachment.url.startsWith("http")
        when {
            local -> {
                path = attachment.url
                failed = false
            }
            attachment.isVideo || attachment.isImage || attachment.isAudio -> {
                // Local picks and remote media are rendered straight from their
                // URL. Voice notes used to be downloaded through the API first,
                // which is why they showed "Attachment unavailable" while the
                // download was slow or failed.
                path = if (remote) attachment.url else withTimeoutOrNull(45_000) { model.mediaPath(attachment) }
                failed = path == null
            }
            else -> {
                // Documents show their card immediately. Downloading the whole
                // file just to render a filename made PDFs and archives look
                // like they never loaded; the tap handler downloads on demand.
                path = attachment.url
                failed = false
            }
        }
    }

    val localPath = path
    when {
        localPath == null && !failed -> Row(
            modifier = Modifier
                .clip(RoundedCornerShape(10.dp))
                .background(VeilElevated.copy(alpha = 0.65f))
                .padding(12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(9.dp),
        ) {
            CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = VeilMuted)
            Text("Loading ${attachment.kind}…", color = VeilMuted, fontSize = 11.sp)
        }
        localPath == null -> Text("Attachment unavailable", color = VeilMuted, fontSize = 11.sp)
        attachment.isImage -> {
            val imageModel: Any = when {
                localPath.startsWith("http") || localPath.startsWith("content://") -> localPath
                localPath.startsWith("file://") -> Uri.parse(localPath)
                else -> File(localPath)
            }
            var reload by remember(attachment.id) { mutableStateOf(0) }
            val painter = key(reload) { coil.compose.rememberAsyncImagePainter(model = imageModel) }
            val density = androidx.compose.ui.platform.LocalDensity.current
            val intrinsic = painter.intrinsicSize
            // Some senders upload without pixel dimensions. AsyncImagePainter
            // reports Unspecified until the bitmap has been measured, so the
            // old null fallback left a spinner forever even though the picture
            // had loaded. Always give the card a concrete size.
            val card: Pair<androidx.compose.ui.unit.Dp, androidx.compose.ui.unit.Dp> = when {
                attachment.width != null && attachment.height != null -> mediaCardSize(attachment)
                intrinsic.isSpecified && intrinsic.width > 0f && intrinsic.height > 0f -> with(density) {
                    fitCard(intrinsic.width.toDp(), intrinsic.height.toDp())
                }
                else -> 240.dp to 160.dp
            }
            val painterState = painter.state
            var stalled by remember(attachment.id, reload) { mutableStateOf(false) }
            LaunchedEffect(painterState, reload) {
                if (painterState is coil.compose.AsyncImagePainter.State.Loading) {
                    // Some old/expired URLs never report an error, which used to
                    // leave the bubble spinning forever. After 20 s offer reload.
                    delay(45_000)
                    stalled = true
                }
            }
            if (painterState is coil.compose.AsyncImagePainter.State.Error || stalled) {
                Box(
                    modifier = Modifier
                        .size(card.first, card.second)
                        .clip(RoundedCornerShape(14.dp))
                        .background(Color.Black.copy(alpha = 0.16f))
                        .clickable { reload += 1 },
                    contentAlignment = Alignment.Center,
                ) {
                    Text("Tap to reload", color = VeilMuted, fontSize = 11.sp)
                }
            } else {
                Box(
                    modifier = Modifier
                        .size(card.first, card.second)
                        .clip(RoundedCornerShape(14.dp)),
                ) {
                    Image(
                        painter = painter,
                        contentDescription = attachment.filename,
                        contentScale = ContentScale.Fit,
                        modifier = Modifier
                            .fillMaxSize()
                            .background(Color.Black.copy(alpha = 0.10f))
                            .combinedClickable(
                                onClick = { viewer = true },
                                onLongClick = { onReply?.invoke() },
                            ),
                    )
                    if (painterState is coil.compose.AsyncImagePainter.State.Loading) {
                        CircularProgressIndicator(
                            modifier = Modifier.align(Alignment.Center).size(18.dp),
                            strokeWidth = 2.dp,
                            color = VeilMuted,
                        )
                    }
                    UploadScrim(model.uploads[attachment.id], clientId, attachment.id, model)
                }
            }
            if (viewer) {
                ImageViewerDialog(model = imageModel, filename = attachment.filename) { viewer = false }
            }
        }
        attachment.isVideo -> key(localPath) { VideoAttachment(localPath, attachment) }
        attachment.isAudio -> key(localPath) { AudioAttachment(localPath) }
        else -> FileCard(attachment, localPath, context, model)
    }
}

@Composable
private fun ImageViewerDialog(model: Any, filename: String, onDismiss: () -> Unit) {
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        Box(Modifier.fillMaxSize()) {
            AsyncImage(
                model = model,
                contentDescription = filename,
                contentScale = ContentScale.Fit,
                modifier = Modifier.fillMaxSize().padding(12.dp),
            )
            IconButton(
                onClick = onDismiss,
                modifier = Modifier.align(Alignment.TopEnd).padding(10.dp),
            ) {
                Icon(
                    Icons.Outlined.Close,
                    contentDescription = "Close image",
                    tint = Color.White,
                    modifier = Modifier
                        .size(30.dp)
                        .clip(RoundedCornerShape(50))
                        .background(Color.Black.copy(alpha = 0.45f))
                        .padding(6.dp),
                )
            }
        }
    }
}

@Composable
private fun VideoAttachment(path: String, attachment: Attachment) {
    val context = LocalContext.current
    var playing by remember { mutableStateOf(false) }
    var thumbnail by remember(path) { mutableStateOf(VideoThumbnails.cached(path)) }
    LaunchedEffect(path) {
        if (thumbnail == null) {
            thumbnail = withContext(Dispatchers.IO) { VideoThumbnails.loadNow(path) }
        }
    }
    val frame = thumbnail
    val density = androidx.compose.ui.platform.LocalDensity.current
    val videoCard = when {
        attachment.width != null && attachment.height != null -> mediaCardSize(attachment)
        frame != null -> with(density) { fitCard(frame.width.toDp(), frame.height.toDp()) }
        else -> 300.dp to 180.dp
    }
    Box(
        modifier = Modifier
            .size(videoCard.first, videoCard.second)
            .clip(RoundedCornerShape(14.dp))
            .background(Color.Black.copy(alpha = 0.18f))
            .clickable { playing = true },
        contentAlignment = Alignment.Center,
    ) {
        if (frame != null) {
            Image(
                bitmap = frame.asImageBitmap(),
                contentDescription = "Video",
                contentScale = ContentScale.Fit,
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            AsyncImage(
                model = ImageRequest.Builder(context)
                    .data(path)
                    .videoFrameMillis(1_000)
                    .crossfade(true)
                    .build(),
                contentDescription = "Video",
                contentScale = ContentScale.Fit,
                modifier = Modifier.fillMaxSize(),
            )
        }
        Box(
            modifier = Modifier
                .size(48.dp)
                .clip(RoundedCornerShape(50))
                .background(Color.Black.copy(alpha = 0.5f)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Filled.PlayArrow, contentDescription = "Play video", tint = Color.White, modifier = Modifier.size(30.dp))
        }
        val duration = attachment.durationMs
        if (duration != null && duration > 0) {
            Text(
                VeilFormat.duration(duration.toInt()),
                color = Color.White,
                fontSize = 9.sp,
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(6.dp)
                    .clip(RoundedCornerShape(6.dp))
                    .background(Color.Black.copy(alpha = 0.55f))
                    .padding(horizontal = 5.dp, vertical = 2.dp),
            )
        }
    }
    if (playing) VideoPlayerDialog(path) { playing = false }
}

object VideoThumbnails {
    private val cache = ConcurrentHashMap<String, Bitmap>()
    private val loading = ConcurrentHashMap.newKeySet<String>()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    fun cached(path: String): Bitmap? = cache[path]

    fun loadNow(path: String): Bitmap? {
        cache[path]?.let { return it }
        if (!loading.add(path)) return null
        return try {
            loadVideoFrame(path)?.also { cache[path] = it }
        } finally {
            loading.remove(path)
        }
    }

    /** A frame from ~25% in, so intros and watermarks are skipped. */
    fun loadPoster(path: String): Bitmap? {
        cache[path]?.let { return it }
        if (!loading.add(path)) return null
        return try {
            val retriever = MediaMetadataRetriever()
            try {
                retriever.setDataSource(path)
                val duration = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
                val at = if (duration > 0) (duration / 4).coerceAtMost(5_000L) else 1_000L
                retriever.getFrameAtTime(at * 1_000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    ?.also { cache[path] = it }
            } finally {
                runCatching { retriever.release() }
            }
        } catch (_: Throwable) {
            null
        } finally {
            loading.remove(path)
        }
    }

    fun prefetch(paths: Collection<String>) {
        for (path in paths) {
            if (path.isBlank() || cache.containsKey(path) || !loading.add(path)) continue
            scope.launch {
                try { loadVideoFrame(path)?.let { cache[path] = it } }
                finally { loading.remove(path) }
            }
        }
    }
}

private fun loadVideoFrame(path: String): Bitmap? {
    val retriever = MediaMetadataRetriever()
    return try {
        if (path.startsWith("http://") || path.startsWith("https://")) {
            retriever.setDataSource(path, emptyMap())
        } else {
            retriever.setDataSource(path)
        }
        retriever.getFrameAtTime(1_000_000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
    } catch (error: Throwable) {
        null
    } finally {
        runCatching { retriever.release() }
    }
}

private object ActiveMedia {
    var video: ExoPlayer? = null
    var audio: ExoPlayer? = null

    fun pauseAudio() {
        audio?.let { runCatching { it.pause() } }
        audio = null
    }
}

@Composable
private fun VideoPlayerDialog(path: String, onDismiss: () -> Unit) {
    val context = LocalContext.current
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        Box(Modifier.fillMaxSize()) {
            val player = remember(path) {
                ActiveMedia.video?.pause()
                ActiveMedia.pauseAudio()
                ExoPlayer.Builder(context).build().apply {
                    val uri = when {
                        path.startsWith("http://") || path.startsWith("https://") ||
                            path.startsWith("content://") || path.startsWith("file://") -> Uri.parse(path)
                        else -> Uri.fromFile(File(path))
                    }
                    setMediaItem(MediaItem.fromUri(uri))
                    prepare()
                    playWhenReady = true
                }
            }
            DisposableEffect(player) {
                ActiveMedia.video = player
                onDispose {
                    if (ActiveMedia.video === player) ActiveMedia.video = null
                    player.release()
                }
            }
            AndroidView(
                factory = { viewContext ->
                    PlayerView(viewContext).apply {
                        this.player = player
                        useController = true
                        setShowBuffering(PlayerView.SHOW_BUFFERING_WHEN_PLAYING)
                        setShutterBackgroundColor(android.graphics.Color.TRANSPARENT)
                    }
                },
                modifier = Modifier.fillMaxSize(),
            )
            IconButton(
                onClick = onDismiss,
                modifier = Modifier.align(Alignment.TopEnd).padding(10.dp),
            ) {
                Icon(Icons.Outlined.Close, contentDescription = "Close video", tint = Color.White)
            }
        }
    }
}

@Composable
private fun AudioAttachment(path: String) {
    val context = LocalContext.current
    var playing by remember { mutableStateOf(false) }
    val player = remember(path) {
        ExoPlayer.Builder(context).build().apply {
            val uri = when {
                path.startsWith("http") || path.startsWith("content://") || path.startsWith("file://") -> Uri.parse(path)
                else -> Uri.fromFile(File(path))
            }
            setMediaItem(MediaItem.fromUri(uri))
            prepare()
        }
    }
    DisposableEffect(player) {
        val listener = object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) {
                if (state == Player.STATE_ENDED) {
                    playing = false
                    if (ActiveMedia.audio === player) ActiveMedia.audio = null
                }
            }
        }
        player.addListener(listener)
        onDispose {
            player.removeListener(listener)
            if (ActiveMedia.audio === player) ActiveMedia.audio = null
            player.release()
        }
    }
    var position by remember { mutableStateOf(0L) }
    var duration by remember { mutableStateOf(0L) }
    LaunchedEffect(player) {
        while (true) {
            position = runCatching { player.currentPosition }.getOrDefault(0)
            duration = runCatching { player.duration.coerceAtLeast(0) }.getOrDefault(0)
            delay(150)
        }
    }
    val bars = remember(path) { waveformBars(path) }
    val total = if (duration > 0) duration else 1L
    val progress = (position.toFloat() / total).coerceIn(0f, 1f)

    fun toggle() {
        if (playing) {
            player.pause()
            playing = false
            if (ActiveMedia.audio === player) ActiveMedia.audio = null
        } else {
            ActiveMedia.video?.pause()
            ActiveMedia.audio?.let { if (it !== player) it.pause() }
            ActiveMedia.audio = player
            player.play()
            playing = true
        }
    }

    fun seek(fraction: Float) {
        val target = (total * fraction.coerceIn(0f, 1f)).toLong()
        player.seekTo(target)
        position = target
    }

    Row(
        modifier = Modifier
            .widthIn(max = 262.dp)
            .width(238.dp)
            .clip(RoundedCornerShape(14.dp))
            .background(Color.Black.copy(alpha = 0.14f))
            .padding(horizontal = 9.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            modifier = Modifier
                .size(36.dp)
                .clip(RoundedCornerShape(50))
                .background(VeilViolet)
                .clickable { toggle() },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                contentDescription = if (playing) "Pause voice message" else "Play voice message",
                tint = Color(0xFF100A1C),
                modifier = Modifier.size(20.dp),
            )
        }
        Spacer(Modifier.width(10.dp))
        Column(modifier = Modifier.weight(1f)) {
            Waveform(
                progress = progress,
                bars = bars,
                playedColor = VeilViolet,
                restColor = VeilMuted.copy(alpha = 0.45f),
                modifier = Modifier
                    .fillMaxWidth()
                    .height(26.dp)
                    .pointerInput(total) {
                        detectTapGestures { offset -> seek(offset.x / size.width) }
                    }
                    .pointerInput(total) {
                        detectHorizontalDragGestures { change, _ -> seek(change.position.x / size.width) }
                    },
            )
            Spacer(Modifier.height(3.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(VeilFormat.duration(position.toInt()), color = VeilText.copy(alpha = 0.9f), fontSize = 9.sp)
                Spacer(Modifier.weight(1f))
                Text(VeilFormat.duration(duration.toInt().coerceAtLeast(0)), color = VeilMuted, fontSize = 9.sp)
            }
        }
    }
}

@Composable
private fun FileCard(attachment: Attachment, path: String, context: Context, model: AppModel) {
    val scope = rememberCoroutineScope()
    var opening by remember(attachment.id) { mutableStateOf(false) }
    fun open() {
        if (opening) return
        val direct = path.startsWith("content://") || path.startsWith("file://") || File(path).exists()
        if (direct) {
            openLocalFile(context, path, attachment.mime)
            return
        }
        scope.launch {
            opening = true
            val local = model.mediaPath(attachment)
            opening = false
            if (local != null) {
                openLocalFile(context, local, attachment.mime)
            } else {
                Toast.makeText(context, "Could not download attachment", Toast.LENGTH_SHORT).show()
            }
        }
    }
    Row(
        modifier = Modifier
            .widthIn(max = 300.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(Color.Black.copy(alpha = 0.18f))
            .clickable { open() }
            .padding(9.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            modifier = Modifier
                .size(34.dp)
                .clip(RoundedCornerShape(8.dp))
                .background(VeilViolet.copy(alpha = 0.18f)),
            contentAlignment = Alignment.Center,
        ) {
            if (opening) {
                CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = VeilViolet)
            } else {
                Icon(Icons.Outlined.Description, contentDescription = null, tint = VeilViolet, modifier = Modifier.size(18.dp))
            }
        }
        Spacer(Modifier.width(9.dp))
        Column(Modifier.weight(1f)) {
            Text(
                if (attachment.kind == "file") attachment.filename else when (attachment.kind) {
                    "video" -> "Video"
                    "audio" -> "Voice message"
                    "image" -> "Photo"
                    else -> "File"
                },
                color = VeilText,
                fontSize = 11.sp,
                maxLines = 1,
            )
            Text(VeilFormat.bytes(context, attachment.bytes), color = VeilMuted, fontSize = 9.sp)
        }
    }
}

fun openLocalFile(context: Context, path: String, mime: String) {
    try {
        val uri = when {
            path.startsWith("content://") -> Uri.parse(path)
            path.startsWith("file://") -> Uri.parse(path)
            else -> FileProvider.getUriForFile(context, "${context.packageName}.files", File(path))
        }
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, mime.ifBlank { "*/*" })
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        context.startActivity(Intent.createChooser(intent, "Open attachment"))
    } catch (error: ActivityNotFoundException) {
        Toast.makeText(context, "No app can open this file", Toast.LENGTH_SHORT).show()
    } catch (error: Exception) {
        Toast.makeText(context, "That file is not ready yet", Toast.LENGTH_SHORT).show()
    }
}


/** Opens links in Veil's own in-app browser. */
fun openInAppBrowser(context: Context, url: String) {
    app.veil.mobile.ui.BrowserActivity.open(context, url)
}
