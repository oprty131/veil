package app.veil.mobile.ui

import android.Manifest
import android.content.pm.PackageManager
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.ArrowUpward
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.InsertDriveFile
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.Stop
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.core.content.ContextCompat
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.veil.mobile.data.AppModel
import app.veil.mobile.ui.theme.VeilBorder
import app.veil.mobile.ui.theme.VeilElevated
import app.veil.mobile.ui.theme.VeilMuted
import app.veil.mobile.ui.theme.VeilPanel
import app.veil.mobile.ui.theme.VeilText
import app.veil.mobile.ui.theme.VeilViolet
import coil.compose.AsyncImage
import kotlinx.coroutines.launch

private data class PendingAttachment(val uri: Uri, val kind: String, val name: String)

@Composable
fun Composer(model: AppModel) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var menu by remember { mutableStateOf(false) }
    var pending by remember { mutableStateOf<PendingAttachment?>(null) }
    val micPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) model.startVoiceRecording()
    }

    val picker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri: Uri? ->
        if (uri != null) {
            val mime = context.contentResolver.getType(uri) ?: "application/octet-stream"
            val kind = when {
                mime.startsWith("image/") -> "image"
                mime.startsWith("video/") -> "video"
                mime.startsWith("audio/") -> "audio"
                else -> "file"
            }
            val name = uri.lastPathSegment?.substringAfterLast('/')?.takeIf { it.isNotBlank() } ?: "Attachment"
            // Stage, do not upload. The file is sent only when the user taps Send,
            // so a caption can be typed and the attachment can still be removed.
            pending = PendingAttachment(uri, kind, name)
        }
    }

    fun submit() {
        if (model.isUploading) return
        val selected = pending
        if (selected != null) {
            scope.launch {
                if (model.sendAttachment(selected.uri, selected.kind, model.draft)) {
                    model.draft = ""
                    pending = null
                }
            }
        } else if (model.draft.isNotBlank()) {
            model.sendDraft()
        }
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(VeilPanel.copy(alpha = 0.92f))
            .navigationBarsPadding()
            .padding(horizontal = 8.dp, vertical = 7.dp),
    ) {
        pending?.let { selected ->
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 6.dp, end = 2.dp, bottom = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(9.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(58.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .background(VeilElevated),
                    contentAlignment = Alignment.Center,
                ) {
                    if (selected.kind == "image") {
                        AsyncImage(
                            model = selected.uri,
                            contentDescription = selected.name,
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxWidth().height(58.dp),
                        )
                    } else {
                        Icon(
                            imageVector = if (selected.kind == "video") Icons.Outlined.Movie else Icons.Outlined.InsertDriveFile,
                            contentDescription = null,
                            tint = VeilViolet,
                            modifier = Modifier.size(24.dp),
                        )
                    }
                }
                Column(Modifier.weight(1f)) {
                    Text(
                        when (selected.kind) {
                            "image" -> "Photo"
                            "video" -> "Video"
                            "audio" -> "Voice message"
                            else -> "File"
                        },
                        color = VeilText,
                        fontSize = 12.sp,
                        maxLines = 1,
                    )
                    Text(
                        "${selected.kind.replaceFirstChar { it.uppercase() }} ready to send",
                        color = VeilMuted,
                        fontSize = 10.sp,
                    )
                }
                IconButton(onClick = { pending = null }, modifier = Modifier.size(34.dp)) {
                    Icon(Icons.Outlined.Close, contentDescription = "Remove attachment", tint = VeilMuted, modifier = Modifier.size(17.dp))
                }
            }
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.Bottom,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Box {
                IconButton(
                    onClick = { menu = true },
                    enabled = !model.isUploading,
                    modifier = Modifier.size(42.dp),
                ) {
                    if (model.isUploading) {
                        CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp, color = VeilViolet)
                    } else {
                        Icon(Icons.Outlined.Add, contentDescription = "Attach", tint = VeilMuted)
                    }
                }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DropdownMenuItem(
                        text = { Text("Photo or video", fontSize = 12.sp) },
                        onClick = { menu = false; picker.launch("*/*") },
                    )
                    DropdownMenuItem(
                        text = { Text("Photo", fontSize = 12.sp) },
                        onClick = { menu = false; picker.launch("image/*") },
                    )
                    DropdownMenuItem(
                        text = { Text("Video", fontSize = 12.sp) },
                        onClick = { menu = false; picker.launch("video/*") },
                    )
                    DropdownMenuItem(
                        text = { Text("Any file", fontSize = 12.sp) },
                        onClick = { menu = false; picker.launch("*/*") },
                    )
                }
            }

            IconButton(
                onClick = {
                    if (model.isRecording) {
                        model.stopVoiceRecording(true)
                    } else if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                        model.startVoiceRecording()
                    } else {
                        micPermission.launch(Manifest.permission.RECORD_AUDIO)
                    }
                },
                modifier = Modifier.size(42.dp),
            ) {
                Icon(
                    if (model.isRecording) Icons.Outlined.Stop else Icons.Outlined.Mic,
                    contentDescription = if (model.isRecording) "Send voice message" else "Record voice message",
                    tint = if (model.isRecording) app.veil.mobile.ui.theme.VeilDanger else VeilMuted,
                )
            }

            OutlinedTextField(
                value = if (model.isRecording) "Recording… ${model.recordingSeconds}s" else model.draft,
                onValueChange = {
                    if (!model.isRecording) {
                        model.draft = it
                        model.notifyTyping()
                    }
                },
                modifier = Modifier.weight(1f),
                readOnly = model.isRecording,
                placeholder = {
                    Text(
                        if (pending != null) "Add a caption…" else "Message",
                        color = VeilMuted,
                        fontSize = 13.sp,
                    )
                },
                maxLines = 5,
                shape = RoundedCornerShape(18.dp),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                keyboardActions = KeyboardActions(onSend = { submit() }),
                colors = OutlinedTextFieldDefaults.colors(
                    focusedContainerColor = VeilElevated.copy(alpha = 0.82f),
                    unfocusedContainerColor = VeilElevated.copy(alpha = 0.82f),
                    focusedBorderColor = VeilViolet.copy(alpha = 0.35f),
                    unfocusedBorderColor = VeilBorder,
                    focusedTextColor = VeilText,
                    unfocusedTextColor = VeilText,
                    cursorColor = VeilViolet,
                ),
            )

            FilledIconButton(
                onClick = { submit() },
                enabled = (pending != null || model.draft.isNotBlank()) && !model.isUploading,
                modifier = Modifier.size(42.dp),
                colors = IconButtonDefaults.filledIconButtonColors(
                    containerColor = VeilViolet,
                    contentColor = Color(0xFF100A1C),
                    disabledContainerColor = VeilElevated,
                    disabledContentColor = VeilMuted,
                ),
            ) {
                if (model.isSending || model.isUploading) {
                    CircularProgressIndicator(modifier = Modifier.size(17.dp), strokeWidth = 2.dp, color = Color(0xFF100A1C))
                } else {
                    Icon(Icons.Outlined.ArrowUpward, contentDescription = "Send", modifier = Modifier.size(19.dp))
                }
            }
        }
    }
}
