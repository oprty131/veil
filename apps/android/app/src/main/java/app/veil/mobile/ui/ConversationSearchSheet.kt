package app.veil.mobile.ui

import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.veil.mobile.core.Attachment
import app.veil.mobile.core.Message
import app.veil.mobile.data.AppModel
import app.veil.mobile.ui.theme.VeilBorder
import app.veil.mobile.ui.theme.VeilElevated
import app.veil.mobile.ui.theme.VeilMuted
import app.veil.mobile.ui.theme.VeilPanel
import app.veil.mobile.ui.theme.VeilText
import app.veil.mobile.ui.theme.VeilViolet
import coil.compose.AsyncImage
import java.io.File
import java.time.Duration
import java.time.Instant

/** Search the open DM by text, attachment kind and age. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConversationSearchSheet(model: AppModel, onJump: (String) -> Unit, onDismiss: () -> Unit) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var query by remember { mutableStateOf("") }
    var kind by remember { mutableStateOf("All") }
    var age by remember { mutableStateOf("All time") }
    val conversation = model.selectedConversation
    val members = conversation?.members.orEmpty()
    val now = Instant.now()

    val results = model.selectedMessages.asReversed().filter { message ->
        if (message.deletedAt != null) return@filter false
        when (kind) {
            "Photos" -> if (message.attachments.none { it.isImage }) return@filter false
            "Videos" -> if (message.attachments.none { it.isVideo }) return@filter false
            "Files" -> if (message.attachments.none { !it.isImage && !it.isVideo && !it.isAudio }) return@filter false
            "Voice" -> if (message.attachments.none { it.isAudio }) return@filter false
        }
        val seconds = when (age) {
            "Today" -> 86_400L
            "7 days" -> 7 * 86_400L
            "30 days" -> 30 * 86_400L
            else -> null
        }
        if (seconds != null) {
            val created = runCatching { Instant.parse(message.createdAt) }.getOrNull() ?: return@filter false
            if (Duration.between(created, now).seconds > seconds) return@filter false
        }
        val needle = query.trim().lowercase()
        if (needle.isEmpty()) return@filter true
        val haystack = listOf(
            message.body.text.orEmpty(),
            message.body.caption.orEmpty(),
            message.attachments.joinToString(" ") { it.filename },
        ).joinToString(" ").lowercase()
        haystack.contains(needle)
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = VeilPanel,
        contentColor = VeilText,
        dragHandle = null,
    ) {
        Column(
            Modifier.fillMaxWidth().fillMaxHeight(0.92f).padding(horizontal = 16.dp, vertical = 14.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Search this DM", color = VeilText, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.weight(1f))
                IconButton(onClick = onDismiss) {
                    Icon(Icons.Outlined.Close, contentDescription = "Close", tint = VeilMuted)
                }
            }
            OutlinedTextField(
                value = query,
                onValueChange = { query = it },
                placeholder = { Text("Text, caption or filename", fontSize = 12.sp, color = VeilMuted) },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(13.dp),
                colors = OutlinedTextFieldDefaults.colors(
                    focusedBorderColor = VeilViolet,
                    unfocusedBorderColor = VeilBorder,
                    focusedTextColor = VeilText,
                    unfocusedTextColor = VeilText,
                ),
            )
            LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.padding(top = 8.dp)) {
                items(listOf("All", "Photos", "Videos", "Files", "Voice")) { item ->
                    SearchChip(item, item == kind) { kind = item }
                }
            }
            LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.padding(top = 6.dp, bottom = 6.dp)) {
                items(listOf("All time", "Today", "7 days", "30 days")) { item ->
                    SearchChip(item, item == age) { age = item }
                }
            }
            if (results.isEmpty()) {
                Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) {
                    Text("No matching messages", color = VeilMuted, fontSize = 12.sp)
                }
            } else {
                LazyColumn(Modifier.weight(1f)) {
                    items(results, key = { it.id }) { message ->
                        val sender = members.firstOrNull { it.id == message.senderId }
                        val media = message.attachments.firstOrNull { it.isImage || it.isVideo }
                        Row(
                            Modifier.fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .clickable { onJump(message.id); onDismiss() }
                                .padding(vertical = 8.dp, horizontal = 6.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            if (media != null) {
                                AsyncImage(
                                    model = searchModel(media),
                                    contentDescription = null,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.size(42.dp).clip(RoundedCornerShape(8.dp)),
                                )
                            } else {
                                Box(
                                    Modifier.size(42.dp).clip(CircleShape).background(VeilElevated),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Text(
                                        (sender?.displayName ?: "?").take(1).uppercase(),
                                        color = VeilViolet,
                                        fontSize = 14.sp,
                                        fontWeight = FontWeight.Bold,
                                    )
                                }
                            }
                            Spacer(Modifier.width(10.dp))
                            Column(Modifier.weight(1f)) {
                                Row {
                                    Text(
                                        sender?.displayName ?: if (message.senderId == model.me) "You" else "Message",
                                        color = VeilViolet,
                                        fontSize = 10.sp,
                                        fontWeight = FontWeight.SemiBold,
                                    )
                                    Spacer(Modifier.width(6.dp))
                                    Text(VeilFormat.shortStamp(message.createdAt), color = VeilMuted, fontSize = 9.sp)
                                }
                                Text(
                                    preview(message),
                                    color = VeilText.copy(alpha = 0.9f),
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
    }
}

@Composable
private fun SearchChip(text: String, selected: Boolean, onClick: () -> Unit) {
    Text(
        text,
        color = if (selected) Color(0xFF100A1C) else VeilMuted,
        fontSize = 10.sp,
        fontWeight = FontWeight.Medium,
        modifier = Modifier
            .clip(RoundedCornerShape(20.dp))
            .background(if (selected) VeilViolet else VeilElevated)
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 6.dp),
    )
}

private fun preview(message: Message): String {
    message.body.text?.takeIf { it.isNotBlank() }?.let { return it }
    message.body.caption?.takeIf { it.isNotBlank() }?.let { return it }
    message.attachments.firstOrNull { it.isAudio }?.let { return it.filename }
    message.attachments.firstOrNull { !it.isImage && !it.isVideo }?.let { return it.filename }
    if (message.attachments.any { it.isVideo }) return "Video"
    if (message.attachments.any { it.isImage }) return "Photo"
    return "Message"
}

private fun searchModel(attachment: Attachment): Any {
    val url = attachment.url
    return when {
        url.startsWith("content://") || url.startsWith("http") -> url
        url.startsWith("file://") -> Uri.parse(url)
        else -> File(url)
    }
}
