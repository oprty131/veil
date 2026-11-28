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
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Slider
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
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
import java.io.File
import java.util.concurrent.ConcurrentHashMap

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun MessageBubble(message: Message, conversation: Conversation, model: AppModel) {
    val mine = message.senderId == model.me
    val sender = conversation.members.firstOrNull { it.id == message.senderId }
    val clipboard = LocalClipboardManager.current
    val context = LocalContext.current
    var menu by remember { mutableStateOf(false) }
    val deleted = message.deletedAt != null
    val text = message.body.text?.takeIf { it.isNotBlank() }
    val caption = message.body.caption?.takeIf { it.isNotBlank() }
    val mediaOnly = message.attachments.isNotEmpty() && text == null && caption == null

    Row(
        modifier = Modifier.fillMaxWidth().padding(vertical = 3.dp),
        horizontalArrangement = if (mine) Arrangement.End else Arrangement.Start,
        verticalAlignment = Alignment.Top,
    ) {
        if (!mine) {
            Avatar(sender?.displayName ?: "Member", sender?.avatarUrl, 31.dp)
            Spacer(Modifier.width(8.dp))
        }
        Column(
            horizontalAlignment = if (mine) Alignment.End else Alignment.Start,
            modifier = Modifier.widthIn(max = 330.dp),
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
                            if (mediaOnly) Color.Transparent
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
                    if (!deleted) {
                        message.attachments.forEach { attachment ->
                            AttachmentView(attachment, model)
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
                            "Call started",
                            color = VeilText,
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Medium,
                        )
                        text != null -> Text(
                            text,
                            color = VeilText,
                            fontSize = 14.sp,
                            lineHeight = 20.sp,
                        )
                        else -> Unit
                    }
                    if (!deleted && caption != null && message.attachments.isNotEmpty()) {
                        Text(caption, color = VeilText.copy(alpha = 0.9f), fontSize = 12.sp)
                    }
                }

                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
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

            val sending = message.id.startsWith("local-")
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(if (sending) "Sending…" else VeilFormat.clock(message.createdAt), color = VeilMuted.copy(alpha = 0.65f), fontSize = 8.sp)
            }
        }
    }
}

@Composable
private fun AttachmentView(attachment: Attachment, model: AppModel) {
    val context = LocalContext.current
    var path by remember(attachment.id) { mutableStateOf<String?>(null) }
    var failed by remember(attachment.id) { mutableStateOf(false) }
    var viewer by remember(attachment.id) { mutableStateOf(false) }

    LaunchedEffect(attachment.id) {
        // Play videos directly from the signed, range-capable URL. Downloading
        // the whole file first made large videos look broken and delayed playback.
        if ((attachment.isVideo || attachment.isImage) && attachment.url.startsWith("http")) {
            path = attachment.url
            failed = false
        } else {
            path = model.mediaPath(attachment)
            failed = path == null
        }
    }

    val localPath = path
    when {
        localPath == null && !failed -> Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(90.dp)
                .clip(RoundedCornerShape(10.dp))
                .background(Color.Black.copy(alpha = 0.22f)),
            contentAlignment = Alignment.Center,
        ) {
            CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp, color = VeilMuted)
        }
        localPath == null -> Text("Attachment unavailable", color = VeilMuted, fontSize = 11.sp)
        attachment.isImage -> {
            val imageModel: Any = if (localPath.startsWith("http")) localPath else File(localPath)
            AsyncImage(
                model = imageModel,
                contentDescription = attachment.filename,
                contentScale = ContentScale.Fit,
                modifier = Modifier
                    .widthIn(max = 340.dp)
                    .heightIn(max = 380.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .clickable { viewer = true },
            )
            if (viewer) {
                ImageViewerDialog(model = imageModel, filename = attachment.filename) { viewer = false }
            }
        }
        attachment.isVideo -> key(localPath) { VideoAttachment(localPath) }
        attachment.isAudio -> key(localPath) { AudioAttachment(localPath) }
        else -> FileCard(attachment, localPath, context)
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
private fun VideoAttachment(path: String) {
    val context = LocalContext.current
    var playing by remember { mutableStateOf(false) }
    var thumbnail by remember(path) { mutableStateOf(VideoThumbnails.cached(path)) }
    LaunchedEffect(path) {
        if (thumbnail == null) {
            thumbnail = withContext(Dispatchers.IO) { VideoThumbnails.loadNow(path) }
        }
    }
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(220.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(Color.Black.copy(alpha = 0.18f))
            .clickable { playing = true },
        contentAlignment = Alignment.Center,
    ) {
        // Coil's video decoder gives the card an immediate poster frame instead
        // of the black box VideoView showed until playback began.
        val frame = thumbnail
        if (frame != null) {
            Image(
                bitmap = frame.asImageBitmap(),
                contentDescription = "Video",
                contentScale = ContentScale.Crop,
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
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        }
        Box(
            modifier = Modifier
                .size(46.dp)
                .clip(RoundedCornerShape(50))
                .background(Color.Black.copy(alpha = 0.55f)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Filled.PlayArrow, contentDescription = "Play video", tint = Color.White, modifier = Modifier.size(28.dp))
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
                    val uri = if (path.startsWith("http://") || path.startsWith("https://")) {
                        Uri.parse(path)
                    } else {
                        Uri.fromFile(File(path))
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
            val uri = if (path.startsWith("http://") || path.startsWith("https://")) Uri.parse(path) else Uri.fromFile(File(path))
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
            delay(200)
        }
    }
    Column(
        modifier = Modifier
            .widthIn(max = 280.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(Color.Black.copy(alpha = 0.16f))
            .padding(horizontal = 10.dp, vertical = 7.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(
                onClick = {
                    if (playing) {
                        player.pause()
                        playing = false
                        if (ActiveMedia.audio === player) ActiveMedia.audio = null
                    } else {
                        // Only one clip may sound at a time: a voice message
                        // pauses any playing video and the previous voice note.
                        ActiveMedia.video?.pause()
                        ActiveMedia.audio?.let { if (it !== player) it.pause() }
                        ActiveMedia.audio = player
                        player.play()
                        playing = true
                    }
                },
                modifier = Modifier.size(30.dp),
            ) {
                Icon(
                    if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                    contentDescription = if (playing) "Pause voice message" else "Play voice message",
                    tint = VeilViolet,
                )
            }
            Spacer(Modifier.width(5.dp))
            Text("Voice message", color = VeilText, fontSize = 12.sp)
            Spacer(Modifier.weight(1f))
            Text(VeilFormat.duration(position.toInt()), color = VeilMuted, fontSize = 9.sp)
        }
        Slider(
            value = position.toFloat().coerceIn(0f, duration.toFloat().coerceAtLeast(1f)),
            onValueChange = {
                player.seekTo(it.toLong())
                position = it.toLong()
            },
            valueRange = 0f..duration.toFloat().coerceAtLeast(1f),
            modifier = Modifier.height(20.dp),
        )
    }
}

@Composable
private fun FileCard(attachment: Attachment, path: String, context: Context) {
    Row(
        modifier = Modifier
            .widthIn(max = 300.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(Color.Black.copy(alpha = 0.18f))
            .clickable { openLocalFile(context, path, attachment.mime) }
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
            Icon(Icons.Outlined.Description, contentDescription = null, tint = VeilViolet, modifier = Modifier.size(18.dp))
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
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", File(path))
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
