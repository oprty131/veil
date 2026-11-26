package app.veil.mobile.ui

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.MediaController
import android.widget.Toast
import android.widget.VideoView
import androidx.compose.foundation.ExperimentalFoundationApi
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
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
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
import java.io.File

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
                        .clip(RoundedCornerShape(13.dp))
                        .background(if (mine) VeilViolet.copy(alpha = 0.16f) else VeilElevated.copy(alpha = 0.92f))
                        .combinedClickable(
                            onClick = {},
                            onLongClick = { menu = true },
                        )
                        .padding(horizontal = 11.dp, vertical = 8.dp),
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

            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(VeilFormat.clock(message.createdAt), color = VeilMuted.copy(alpha = 0.65f), fontSize = 8.sp)
                if (message.archived == true) {
                    Spacer(Modifier.width(5.dp))
                    Text("· ARCHIVED", color = VeilMuted.copy(alpha = 0.5f), fontSize = 7.sp, letterSpacing = 0.7.sp)
                }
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
                    .widthIn(max = 300.dp)
                    .heightIn(max = 280.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .clickable { viewer = true },
            )
            if (viewer) {
                ImageViewerDialog(model = imageModel, filename = attachment.filename) { viewer = false }
            }
        }
        attachment.isVideo -> key(localPath) { VideoAttachment(localPath) }
        else -> FileCard(attachment, localPath, context)
    }
}

@Composable
private fun ImageViewerDialog(model: Any, filename: String, onDismiss: () -> Unit) {
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        Box(Modifier.fillMaxSize().background(Color.Black)) {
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
                Icon(Icons.Outlined.Close, contentDescription = "Close image", tint = Color.White)
            }
        }
    }
}

@Composable
private fun VideoAttachment(path: String) {
    val context = LocalContext.current
    AndroidView(
        factory = { viewContext ->
            VideoView(viewContext).apply {
                val uri = Uri.parse(path)
                if (uri.scheme == "http" || uri.scheme == "https") {
                    setVideoURI(uri)
                } else {
                    setVideoPath(path)
                }
                val controller = MediaController(viewContext)
                controller.setAnchorView(this)
                setMediaController(controller)
            }
        },
        modifier = Modifier
            .fillMaxWidth()
            .height(220.dp)
            .clip(RoundedCornerShape(10.dp)),
    )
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
                attachment.filename,
                color = VeilText,
                fontSize = 11.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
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
