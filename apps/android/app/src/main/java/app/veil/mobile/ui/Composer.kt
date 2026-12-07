package app.veil.mobile.ui

import android.Manifest
import android.content.pm.PackageManager
import android.provider.OpenableColumns
import android.media.MediaPlayer
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.core.content.FileProvider
import androidx.compose.ui.draw.rotate
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.aspectRatio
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
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.InsertDriveFile
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.Stop
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material3.CircularProgressIndicator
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
import androidx.compose.ui.text.font.FontWeight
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
    val haptics = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val keyboardController = LocalSoftwareKeyboardController.current
    val focusManager = LocalFocusManager.current
    val inputFocus = remember { FocusRequester() }
    var panelOpen by remember { mutableStateOf(false) }
    var cameraUri by remember { mutableStateOf<Uri?>(null) }
    val pending = remember { mutableStateListOf<OutgoingAttachment>() }
    val micPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) model.startVoiceRecording()
    }

    fun addPending(uri: Uri) {
        if (pending.size >= 10) {
            model.error = "You can attach up to 10 files per message."
            return
        }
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

    lateinit var capturePhoto: () -> Unit
    val takePicture = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { success ->
        if (success) cameraUri?.let(::addPending)
        cameraUri = null
    }
    val cameraPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) {
            capturePhoto()
        } else {
            model.error = "Camera permission is needed to take a photo."
        }
    }
    capturePhoto = {
        runCatching {
            val dir = File(context.cacheDir, "veil-camera").apply { mkdirs() }
            val file = File(dir, "photo-${System.currentTimeMillis()}.jpg")
            val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
            cameraUri = uri
            takePicture.launch(uri)
        }.onFailure {
            model.error = it.message ?: "The camera could not be opened."
        }
    }

    LaunchedEffect(panelOpen) {
        if (panelOpen) {
            // The panel takes the keyboard's place, exactly like Discord and
            // TikTok, instead of stacking on top of an open IME.
            keyboardController?.hide()
            focusManager.clearFocus(force = true)
        }
    }
    BackHandler(enabled = panelOpen) { panelOpen = false }

    fun submit() {
        if (model.editing != null) {
            haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            model.submitEdit(model.draft)
            return
        }
        if (pending.isNotEmpty() || model.draft.isNotBlank()) {
            haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
        }
        if (pending.isNotEmpty()) {
            // The bubble appears instantly; the upload runs behind it with its
            // own progress and an X to cancel.
            model.sendAttachments(pending.toList(), model.draft, model.replyingTo)
            pending.clear()
            model.draft = ""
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
        AnimatedVisibility(
            visible = model.replyingTo != null,
            enter = expandVertically(expandFrom = Alignment.Bottom) + fadeIn(),
            exit = shrinkVertically(shrinkTowards = Alignment.Bottom) + fadeOut(),
        ) {
            model.replyingTo?.let { target ->
                val targetAttachment = target.attachments.firstOrNull { it.id == model.replyingAttachmentId }
                    ?: target.attachments.firstOrNull { it.isImage || it.isVideo }
                ReplyBanner(
                    title = "Replying to",
                    name = target.senderId?.let { id -> model.selectedConversation?.members?.firstOrNull { it.id == id }?.displayName } ?: "message",
                    snippet = if (model.replyingAttachmentId != null) {
                        targetAttachment?.let { composerAttachmentLabel(it) } ?: "Attachment"
                    } else {
                        target.body.text ?: target.body.caption
                            ?: target.attachments.firstOrNull()?.let { composerAttachmentLabel(it) } ?: "Attachment"
                    },
                    attachment = targetAttachment,
                    onCancel = { model.cancelReply() },
                )
            }
        }
        AnimatedVisibility(
            visible = model.editing != null,
            enter = expandVertically(expandFrom = Alignment.Bottom) + fadeIn(),
            exit = shrinkVertically(shrinkTowards = Alignment.Bottom) + fadeOut(),
        ) {
            model.editing?.let { target ->
                ReplyBanner(
                    title = "Editing message",
                    name = "",
                    snippet = target.body.text.orEmpty(),
                    onCancel = { model.cancelEdit() },
                )
            }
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
                        } else if (selected.kind == "audio") {
                            PendingVoiceChip(selected.uri, selected.filename)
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
            IconButton(
                onClick = {
                    if (panelOpen) {
                        panelOpen = false
                        inputFocus.requestFocus()
                    } else {
                        panelOpen = true
                    }
                },
                enabled = !model.isUploading,
                modifier = Modifier.size(42.dp),
            ) {
                if (model.isUploading) {
                    CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp, color = VeilViolet)
                } else {
                    Icon(
                        Icons.Outlined.Add,
                        contentDescription = if (panelOpen) "Close attachments" else "Attach",
                        tint = if (panelOpen) VeilViolet else VeilMuted,
                        modifier = Modifier.size(22.dp).rotate(if (panelOpen) 45f else 0f),
                    )
                }
            }

            IconButton(
                onClick = {
                    if (model.isRecording) {
                        model.stopVoiceRecording(false)?.let { file ->
                            if (pending.size >= 10) {
                                model.error = "You can attach up to 10 files per message."
                                file.delete()
                            } else {
                                pending.add(
                                    OutgoingAttachment(
                                        Uri.fromFile(file),
                                        "audio",
                                        "Voice message",
                                        file.length(),
                                        localFile = file,
                                    ),
                                )
                            }
                        }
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
                modifier = Modifier
                    .weight(1f)
                    .focusRequester(inputFocus)
                    .onFocusChanged { state ->
                        // Tapping the input brings the keyboard back and
                        // dismisses the gallery panel, like Discord.
                        if (state.isFocused) panelOpen = false
                    },
                readOnly = model.isRecording,
                placeholder = {
                    Text(
                        when {
                            model.editing != null -> "Edit message"
                            pending.isNotEmpty() -> "Add a caption…"
                            model.replyingTo != null -> "Reply"
                            else -> model.selectedConversation?.peer(model.me)?.username?.let { "Message @$it" } ?: "Message"
                        },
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
                enabled = pending.isNotEmpty() || model.draft.isNotBlank(),
                modifier = Modifier.size(42.dp),
                colors = IconButtonDefaults.filledIconButtonColors(
                    containerColor = VeilViolet,
                    contentColor = Color(0xFF100A1C),
                    disabledContainerColor = VeilElevated,
                    disabledContentColor = VeilMuted,
                ),
            ) {
                Icon(
                    if (model.editing != null) Icons.Outlined.Check else Icons.Outlined.ArrowUpward,
                    contentDescription = "Send",
                    modifier = Modifier.size(19.dp),
                )
            }
        }

        AnimatedVisibility(
            visible = panelOpen,
            enter = expandVertically(expandFrom = Alignment.Bottom) + fadeIn(),
            exit = shrinkVertically(shrinkTowards = Alignment.Bottom) + fadeOut(),
        ) {
            AttachmentPanel(
                pending = pending,
                onAddMedia = ::addPending,
                onRemoveMedia = { uri -> pending.removeAll { it.uri == uri } },
                onOpenCamera = {
                    if (ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) ==
                        PackageManager.PERMISSION_GRANTED
                    ) {
                        capturePhoto()
                    } else {
                        cameraPermission.launch(Manifest.permission.CAMERA)
                    }
                },
                onOpenPhotos = {
                    mediaPicker.launch(
                        PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo),
                    )
                },
                onOpenFiles = { filePicker.launch("*/*") },
            )
        }
    }
}


private fun composerAttachmentLabel(attachment: app.veil.mobile.core.Attachment): String = when {
    attachment.isAudio -> "Voice message"
    attachment.isVideo -> "Video"
    attachment.isImage -> "Photo"
    else -> attachment.filename
}

private fun attachmentThumbModel(attachment: app.veil.mobile.core.Attachment): Any {
    val url = attachment.url
    return when {
        url.startsWith("content://") || url.startsWith("http") -> url
        url.startsWith("file://") -> Uri.parse(url)
        else -> File(url)
    }
}

@Composable
private fun ReplyBanner(
    title: String,
    name: String,
    snippet: String,
    attachment: app.veil.mobile.core.Attachment? = null,
    onCancel: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 6.dp, vertical = 4.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(VeilElevated.copy(alpha = 0.6f))
            .padding(start = 8.dp, end = 2.dp, top = 5.dp, bottom = 5.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .width(2.dp)
                .height(26.dp)
                .clip(RoundedCornerShape(2.dp))
                .background(VeilViolet),
        )
        Spacer(Modifier.width(8.dp))
        if (attachment != null && (attachment.isImage || attachment.isVideo)) {
            AsyncImage(
                model = attachmentThumbModel(attachment),
                contentDescription = null,
                contentScale = androidx.compose.ui.layout.ContentScale.Crop,
                modifier = Modifier.size(30.dp).clip(RoundedCornerShape(6.dp)),
            )
            Spacer(Modifier.width(8.dp))
        }
        Column(Modifier.weight(1f)) {
            Text(
                listOf(title, name).filter { it.isNotBlank() }.joinToString(" "),
                color = VeilViolet,
                fontSize = 10.sp,
                fontWeight = FontWeight.SemiBold,
            )
            Text(snippet, color = VeilMuted, fontSize = 10.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        IconButton(onClick = onCancel, modifier = Modifier.size(28.dp)) {
            Icon(Icons.Outlined.Close, contentDescription = "Cancel", tint = VeilMuted, modifier = Modifier.size(15.dp))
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
            delay(150)
        }
    }
    DisposableEffect(player) { onDispose { player.release() } }
    val bars = remember(file.path) { waveformBars(file.path) }
    val progress = (position.toFloat() / duration.coerceAtLeast(1).toFloat()).coerceIn(0f, 1f)

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 6.dp, vertical = 5.dp)
            .clip(RoundedCornerShape(14.dp))
            .background(VeilViolet.copy(alpha = 0.10f))
            .padding(start = 8.dp, end = 4.dp, top = 7.dp, bottom = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            modifier = Modifier
                .size(34.dp)
                .clip(RoundedCornerShape(50))
                .background(VeilViolet)
                .clickable {
                    if (playing) player.pause() else player.start()
                    playing = !playing
                },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                contentDescription = if (playing) "Pause preview" else "Play preview",
                tint = Color(0xFF100A1C),
                modifier = Modifier.size(18.dp),
            )
        }
        Spacer(Modifier.width(9.dp))
        Column(Modifier.weight(1f)) {
            Waveform(
                progress = progress,
                bars = bars,
                playedColor = VeilViolet,
                restColor = VeilMuted.copy(alpha = 0.4f),
                modifier = Modifier
                    .fillMaxWidth()
                    .height(24.dp)
                    .pointerInput(duration) {
                        detectTapGestures { offset ->
                            val target = (duration * (offset.x / size.width).coerceIn(0f, 1f)).toInt()
                            player.seekTo(target)
                            position = target
                        }
                    }
                    .pointerInput(duration) {
                        detectHorizontalDragGestures { change, _ ->
                            val target = (duration * (change.position.x / size.width).coerceIn(0f, 1f)).toInt()
                            player.seekTo(target)
                            position = target
                        }
                    },
            )
            Spacer(Modifier.height(2.dp))
            Text(
                "Voice message · ${VeilFormat.duration(position)} / ${VeilFormat.duration(duration)}",
                color = VeilMuted,
                fontSize = 9.sp,
            )
        }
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

@Composable
private fun PendingVoiceChip(uri: Uri, filename: String) {
    val context = LocalContext.current
    val player = remember(uri) {
        MediaPlayer().apply {
            runCatching {
                if (uri.scheme == "file") setDataSource(uri.path) else setDataSource(context, uri)
                prepare()
            }
            setOnCompletionListener { seekTo(0); pause() }
        }
    }
    var playing by remember { mutableStateOf(false) }
    var position by remember(uri) { mutableStateOf(0) }
    var duration by remember(uri) {
        mutableStateOf(
            runCatching { player.duration }.getOrDefault(0).takeIf { it > 0 }
                ?: runCatching {
                    val retriever = android.media.MediaMetadataRetriever()
                    try {
                        if (uri.scheme == "file") retriever.setDataSource(uri.path)
                        else retriever.setDataSource(context, uri)
                        retriever.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_DURATION)
                            ?.toInt() ?: 0
                    } finally {
                        runCatching { retriever.release() }
                    }
                }.getOrDefault(0),
        )
    }
    LaunchedEffect(player) {
        while (true) {
            duration = runCatching { player.duration.coerceAtLeast(0) }.getOrDefault(duration).takeIf { it > 0 } ?: duration
            position = runCatching { player.currentPosition }.getOrDefault(position)
            if (player.isPlaying) playing = true else if (position >= duration - 50 && duration > 0) playing = false
            delay(150)
        }
    }
    val bars = remember(uri.toString()) { waveformBars(uri.toString()) }
    DisposableEffect(player) { onDispose { player.release() } }
    Row(
        modifier = Modifier
            .width(210.dp)
            .height(64.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(VeilViolet.copy(alpha = 0.12f))
            .padding(horizontal = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            modifier = Modifier
                .size(32.dp)
                .clip(RoundedCornerShape(50))
                .background(VeilViolet)
                .clickable {
                    if (playing) {
                        player.pause()
                        playing = false
                    } else {
                        player.start()
                        playing = true
                    }
                },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                contentDescription = if (playing) "Pause voice message" else "Play voice message",
                tint = Color(0xFF100A1C),
                modifier = Modifier.size(18.dp),
            )
        }
        Spacer(Modifier.width(8.dp))
        Column(Modifier.weight(1f)) {
            Waveform(
                progress = if (duration > 0) position.toFloat() / duration else 0f,
                bars = bars,
                playedColor = VeilViolet,
                restColor = VeilMuted.copy(alpha = 0.4f),
                modifier = Modifier
                    .fillMaxWidth()
                    .height(24.dp)
                    .pointerInput(duration) {
                        detectTapGestures { offset ->
                            if (duration > 0) {
                                val target = (duration * (offset.x / size.width).coerceIn(0f, 1f)).toInt()
                                player.seekTo(target)
                                position = target
                            }
                        }
                    }
                    .pointerInput(duration) {
                        detectHorizontalDragGestures { change, _ ->
                            if (duration > 0) {
                                val target = (duration * (change.position.x / size.width).coerceIn(0f, 1f)).toInt()
                                player.seekTo(target)
                                position = target
                            }
                        }
                    },
            )
            Row(Modifier.fillMaxWidth()) {
                Text(VeilFormat.duration(position), color = VeilText.copy(alpha = 0.9f), fontSize = 9.sp)
                Spacer(Modifier.weight(1f))
                Text(VeilFormat.duration(duration), color = VeilMuted, fontSize = 9.sp)
            }
        }
    }
}
