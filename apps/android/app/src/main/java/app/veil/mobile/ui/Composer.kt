package app.veil.mobile.ui

import android.Manifest
import android.content.pm.PackageManager
import android.provider.OpenableColumns
import android.media.MediaPlayer
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.ArrowUpward
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.InsertDriveFile
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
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
import androidx.compose.material3.Slider
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.mutableStateListOf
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
import app.veil.mobile.data.OutgoingAttachment
import app.veil.mobile.ui.theme.VeilBorder
import app.veil.mobile.ui.theme.VeilElevated
import app.veil.mobile.ui.theme.VeilMuted
import app.veil.mobile.ui.theme.VeilPanel
import app.veil.mobile.ui.theme.VeilText
import app.veil.mobile.ui.theme.VeilViolet
import coil.compose.AsyncImage
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.io.File

@Composable
fun Composer(model: AppModel) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var menu by remember { mutableStateOf(false) }
    val pending = remember { mutableStateListOf<OutgoingAttachment>() }
    var voiceFile by remember { mutableStateOf<File?>(null) }
    val micPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) model.startVoiceRecording()
    }

    fun addPending(uri: Uri) {
        val resolver = context.contentResolver
        val mime = resolver.getType(uri) ?: "application/octet-stream"
        val kind = when {
            mime.startsWith("image/") -> "image"
            mime.startsWith("video/") -> "video"
            mime.startsWith("audio/") -> "audio"
            else -> "file"
        }
        val name = runCatching {
            resolver.query(uri, null, null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (index >= 0) cursor.getString(index) else null
                } else null
            }
        }.getOrNull() ?: uri.lastPathSegment?.substringAfterLast('/')?.takeIf { it.isNotBlank() } ?: "Attachment"
        val size = runCatching {
            resolver.query(uri, null, null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val index = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (index >= 0 && !cursor.isNull(index)) cursor.getLong(index) else null
                } else null
            }
        }.getOrNull()
        pending.add(OutgoingAttachment(uri, kind, name, size))
    }

    val mediaPicker = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(10)) { uris ->
        uris.forEach(::addPending)
    }
    val filePicker = rememberLauncherForActivityResult(ActivityResultContracts.GetMultipleContents()) { uris ->
        uris.forEach(::addPending)
    }

    fun submit() {
        if (model.isUploading) return
        if (pending.isNotEmpty()) {
            val items = pending.toList()
            val caption = model.draft
            scope.launch {
                if (model.sendAttachments(items, caption)) {
                    pending.clear()
                    model.draft = ""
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
        voiceFile?.let { file ->
            VoicePreviewRow(
                file = file,
                onSend = {
                    model.sendVoiceFile(file)
                    voiceFile = null
                },
                onCancel = {
                    file.delete()
                    voiceFile = null
                },
            )
        }

        if (pending.isNotEmpty()) {
            LazyRow(
                modifier = Modifier.fillMaxWidth().padding(start = 4.dp, end = 4.dp, bottom = 7.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                itemsIndexed(pending) { index, selected ->
                    Box(modifier = Modifier.height(64.dp)) {
                        if (selected.kind == "image") {
                            Box(
                                modifier = Modifier
                                    .size(64.dp)
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(VeilElevated),
                                contentAlignment = Alignment.Center,
                            ) {
                                AsyncImage(
                                    model = selected.uri,
                                    contentDescription = null,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.fillMaxSize(),
                                )
                            }
                        } else {
                            Row(
                                modifier = Modifier
                                    .width(190.dp)
                                    .height(64.dp)
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(VeilElevated.copy(alpha = 0.65f))
                                    .padding(horizontal = 9.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Icon(
                                    imageVector = if (selected.kind == "video") Icons.Outlined.Movie else Icons.Outlined.InsertDriveFile,
                                    contentDescription = null,
                                    tint = VeilViolet,
                                    modifier = Modifier.size(20.dp),
                                )
                                Spacer(Modifier.width(8.dp))
                                Column {
                                    Text(
                                        selected.filename,
                                        color = VeilText,
                                        fontSize = 11.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Text(
                                        selected.size?.let { VeilFormat.bytes(context, it) } ?: selected.kind.replaceFirstChar { it.uppercase() },
                                        color = VeilMuted,
                                        fontSize = 9.sp,
                                    )
                                }
                            }
                        }
                        IconButton(
                            onClick = { pending.removeAt(index) },
                            modifier = Modifier.align(Alignment.TopEnd).size(22.dp),
                        ) {
                            Icon(Icons.Outlined.Close, contentDescription = "Remove attachment", tint = Color.White, modifier = Modifier.size(13.dp))
                        }
                    }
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
                        onClick = { menu = false; mediaPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo)) },
                    )
                    DropdownMenuItem(
                        text = { Text("Photo", fontSize = 12.sp) },
                        onClick = { menu = false; mediaPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) },
                    )
                    DropdownMenuItem(
                        text = { Text("Video", fontSize = 12.sp) },
                        onClick = { menu = false; mediaPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.VideoOnly)) },
                    )
                    DropdownMenuItem(
                        text = { Text("Any file", fontSize = 12.sp) },
                        onClick = { menu = false; filePicker.launch("*/*") },
                    )
                }
            }

            IconButton(
                onClick = {
                    if (model.isRecording) {
                        voiceFile = model.stopVoiceRecording(false)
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
                        if (pending.isNotEmpty()) "Add a caption…" else "Message",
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
                enabled = (pending.isNotEmpty() || model.draft.isNotBlank()) && !model.isUploading,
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


@Composable
private fun VoicePreviewRow(file: File, onSend: () -> Unit, onCancel: () -> Unit) {
    val player = remember(file) {
        MediaPlayer().apply {
            setDataSource(file.absolutePath)
            prepare()
            setOnCompletionListener { seekTo(0); pause() }
        }
    }
    var playing by remember { mutableStateOf(false) }
    var position by remember { mutableStateOf(0) }
    var duration by remember { mutableStateOf(player.duration.coerceAtLeast(1)) }
    LaunchedEffect(player) {
        while (true) {
            position = runCatching { player.currentPosition }.getOrDefault(0)
            duration = runCatching { player.duration.coerceAtLeast(1) }.getOrDefault(duration)
            delay(200)
        }
    }
    DisposableEffect(player) { onDispose { player.release() } }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 6.dp, vertical = 5.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(VeilElevated.copy(alpha = 0.55f))
            .padding(horizontal = 8.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        IconButton(onClick = {
            if (playing) player.pause() else player.start()
            playing = !playing
        }, modifier = Modifier.size(32.dp)) {
            Icon(
                if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                contentDescription = if (playing) "Pause preview" else "Play preview",
                tint = VeilViolet,
            )
        }
        Slider(
            value = position.toFloat().coerceIn(0f, duration.toFloat()),
            onValueChange = {
                player.seekTo(it.toInt())
                position = it.toInt()
            },
            valueRange = 0f..duration.toFloat(),
            modifier = Modifier.weight(1f),
        )
        Text("${position / 1000}s", color = VeilMuted, fontSize = 9.sp)
        IconButton(onClick = onCancel, modifier = Modifier.size(30.dp)) {
            Icon(Icons.Outlined.Close, contentDescription = "Discard voice message", tint = VeilMuted, modifier = Modifier.size(16.dp))
        }
        FilledIconButton(
            onClick = onSend,
            modifier = Modifier.size(34.dp),
            colors = IconButtonDefaults.filledIconButtonColors(containerColor = VeilViolet, contentColor = Color(0xFF100A1C)),
        ) {
            Icon(Icons.Outlined.ArrowUpward, contentDescription = "Send voice message", modifier = Modifier.size(17.dp))
        }
    }
}
