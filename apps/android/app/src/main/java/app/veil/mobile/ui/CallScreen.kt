package app.veil.mobile.ui

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.projection.MediaProjectionManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Build
import androidx.compose.material.icons.filled.CallEnd
import androidx.compose.material.icons.filled.Cameraswitch
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Headset
import androidx.compose.material.icons.filled.KeyboardArrowLeft
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.MicOff
import androidx.compose.material.icons.filled.People
import androidx.compose.material.icons.filled.PersonAdd
import androidx.compose.material.icons.filled.ScreenShare
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.StopScreenShare
import androidx.compose.material.icons.filled.Videocam
import androidx.compose.material.icons.filled.VideocamOff
import androidx.compose.material.icons.filled.VolumeUp
import androidx.compose.material.icons.outlined.Call
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.BottomSheetScaffold
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberBottomSheetScaffoldState
import androidx.compose.material3.rememberStandardBottomSheetState
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import app.veil.mobile.data.AppModel
import app.veil.mobile.ui.theme.VeilMint
import app.veil.mobile.ui.theme.VeilMuted
import app.veil.mobile.ui.theme.VeilPanel
import app.veil.mobile.ui.theme.VeilText
import app.veil.mobile.core.User
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import livekit.org.webrtc.EglBase
import livekit.org.webrtc.SurfaceViewRenderer
import livekit.org.webrtc.VideoTrack

// Discord's call surface is deliberately neutral: the call is the content and
// the sheet is chrome. Keeping the palette local avoids tinting the whole app
// purple and makes the sheet match the reference screenshots.
private val DiscordSheet = Color(0xFF2B2D31)
private val DiscordCard = Color(0xFF3A3C42)
private val DiscordButton = Color(0xFF4E5058)
private val DiscordText = Color(0xFFF2F3F5)
private val DiscordMuted = Color(0xFFB5BAC1)
private val DiscordFaint = Color(0xFF80848E)
private val DiscordBlurple = Color(0xFF5865F2)
private val DiscordRed = Color(0xFFF23F43)
private val DiscordGreen = Color(0xFF23A55A)

@Composable
fun CallOverlay(model: AppModel) {
    val context = LocalContext.current
    val projection = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        if (result.resultCode == Activity.RESULT_OK) model.toggleScreenShare(result.data)
    }
    var pendingAccept by remember { mutableStateOf<app.veil.mobile.core.Call?>(null) }
    val permissions = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { grants ->
        val target = pendingAccept
        pendingAccept = null
        if (target != null && grants.values.all { it }) model.acceptCall()
    }
    fun acceptWithPermissions(incoming: app.veil.mobile.core.Call) {
        val needed = buildList {
            if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                add(Manifest.permission.RECORD_AUDIO)
            }
            if (incoming.mode == "video" && ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
                add(Manifest.permission.CAMERA)
            }
        }
        if (needed.isEmpty()) model.acceptCall() else {
            pendingAccept = incoming
            permissions.launch(needed.toTypedArray())
        }
    }
    val call = model.activeCall
    val activity = context as? androidx.activity.ComponentActivity
    DisposableEffect(call?.id) {
        // Without this Android routes hardware volume keys to the ringer, so
        // the in-call volume slider appears not to work. Use the voice-call
        // stream while a call is visible and restore the default afterwards.
        activity?.volumeControlStream = AudioManager.STREAM_VOICE_CALL
        onDispose { activity?.volumeControlStream = AudioManager.USE_DEFAULT_STREAM_TYPE }
    }
    if (call != null || model.callStatus in setOf("starting", "connecting", "connected", "reconnecting", "disconnected", "failed", "ending")) {
        Box(Modifier.fillMaxSize().background(Color(0xFF07060B))) {
            CallStage(model = model, onProjection = {
                val manager = context.getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                projection.launch(manager.createScreenCaptureIntent())
            })
        }
    }
    model.incomingCall?.let { incoming -> IncomingCallDialog(model, incoming) { acceptWithPermissions(incoming) } }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun CallStage(model: AppModel, onProjection: () -> Unit) {
    val context = LocalContext.current
    val cameraPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) model.toggleCamera() else model.clearCallError()
    }
    val tracks = model.videoTracks()
    val revision = model.callRevision
    val call = model.activeCall
    val peer = model.selectedConversation?.peer(model.me)
    val title = peer?.displayName ?: "Veil call"
    val connected = model.callStatus == "connected"
    var elapsed by remember(call?.id) { mutableStateOf(0L) }

    LaunchedEffect(call?.id, call?.startedAt, call?.createdAt, connected) {
        val stamp = when {
            connected -> call?.startedAt ?: call?.createdAt
            else -> call?.createdAt ?: call?.startedAt
        }
        val start = stamp ?: run {
            elapsed = 0L
            return@LaunchedEffect
        }
        while (true) {
            elapsed = runCatching {
                java.time.Duration.between(java.time.Instant.parse(start), java.time.Instant.now()).seconds
                    .coerceAtLeast(0L)
            }.getOrDefault(0L)
            delay(1_000)
        }
    }

    CallStageLayout(
        title = title,
        callStatus = model.callStatus,
        peer = peer,
        me = model.currentUser,
        elapsedSeconds = elapsed,
        micEnabled = model.micEnabled,
        cameraEnabled = model.cameraEnabled,
        screenSharing = model.screenSharing,
        callError = model.callError,
        remoteTracks = tracks,
        localTrack = model.localCameraTrack(),
        eglContext = model.callEglContext,
        revision = revision,
        onToggleMic = { model.toggleMicrophone() },
        onToggleCamera = {
            if (model.cameraEnabled ||
                ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
            ) {
                model.toggleCamera()
            } else {
                cameraPermission.launch(Manifest.permission.CAMERA)
            }
        },
        onSwitchCamera = { model.switchCamera() },
        onToggleScreenShare = {
            if (model.screenSharing) model.toggleScreenShare(null) else onProjection()
        },
        onEndCall = { model.endCall() },
    )
}

/**
 * The visual call screen. It has no dependency on [AppModel] so the same
 * component can be rendered in an emulator screenshot test with a ringing
 * fixture, without needing a second signed-in device.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun CallStageLayout(
    title: String,
    callStatus: String,
    peer: User?,
    me: User?,
    elapsedSeconds: Long,
    micEnabled: Boolean,
    cameraEnabled: Boolean,
    screenSharing: Boolean,
    callError: String?,
    remoteTracks: List<Pair<String, VideoTrack>>,
    localTrack: VideoTrack?,
    eglContext: EglBase.Context?,
    revision: Int,
    onToggleMic: () -> Unit,
    onToggleCamera: () -> Unit,
    onSwitchCamera: () -> Unit,
    onToggleScreenShare: () -> Unit,
    onEndCall: () -> Unit,
    initialExpanded: Boolean = false,
    initialVoicePage: Int = 0,
) {
    val context = LocalContext.current
    val audioManager = remember { context.getSystemService(AudioManager::class.java) }
    val audio = remember { CallAudioState(context.getSharedPreferences("veil-call", Context.MODE_PRIVATE)) }
    val scaffoldState = rememberBottomSheetScaffoldState(
        bottomSheetState = rememberStandardBottomSheetState(
            initialValue = if (initialExpanded) SheetValue.Expanded else SheetValue.PartiallyExpanded,
        ),
    )
    val scope = rememberCoroutineScope()
    val connected = callStatus == "connected"
    var deafened by remember { mutableStateOf(false) }
    var speakerOn by remember { mutableStateOf(audioManager?.isSpeakerphoneOn ?: true) }
    var deafenedMic by remember { mutableStateOf(false) }
    var savedVolume by remember { mutableStateOf<Int?>(null) }
    var showMyCamera by remember { mutableStateOf(true) }
    var debugOverlay by remember { mutableStateOf(false) }
    var debugShelf by remember { mutableStateOf(false) }
    var showVoiceSettings by remember { mutableStateOf(initialVoicePage > 0) }
    var showDebugPanel by remember { mutableStateOf(false) }

    DisposableEffect(Unit) {
        onDispose {
            savedVolume?.let { audioManager?.setStreamVolume(AudioManager.STREAM_VOICE_CALL, it, 0) }
            audioManager?.isSpeakerphoneOn = false
        }
    }

    fun setDeafened(next: Boolean) {
        if (next == deafened) return
        if (next) {
            savedVolume = audioManager?.getStreamVolume(AudioManager.STREAM_VOICE_CALL)
            audioManager?.setStreamVolume(AudioManager.STREAM_VOICE_CALL, 0, 0)
            if (micEnabled) {
                deafenedMic = true
                onToggleMic()
            }
        } else {
            savedVolume?.let { audioManager?.setStreamVolume(AudioManager.STREAM_VOICE_CALL, it, 0) }
            savedVolume = null
            if (deafenedMic && !micEnabled) {
                deafenedMic = false
                onToggleMic()
            }
        }
        deafened = next
    }

    fun toggleSpeaker() {
        speakerOn = !speakerOn
        audioManager?.isSpeakerphoneOn = speakerOn
    }

    fun invite() {
        val text = "Join me on Veil${me?.username?.let { " — @$it" } ?: ""}"
        shareText(context, text)
    }

    fun shareLogs() {
        val details = buildString {
            appendLine("Veil call diagnostics")
            appendLine("peer: ${peer?.displayName ?: title}")
            appendLine("status: $callStatus")
            appendLine("mode: ${if (remoteTracks.isEmpty() && !cameraEnabled) "voice" else "video"}")
            appendLine("remote tracks: ${remoteTracks.size}")
            appendLine("camera: $cameraEnabled")
            appendLine("screen sharing: $screenSharing")
            appendLine("microphone: $micEnabled")
            appendLine("deafened: $deafened")
            append("speaker: $speakerOn")
        }
        shareText(context, details)
    }

    // The sheet peek is exactly tall enough for the drag handle and the five
    // circular controls. Dragging up reveals the Discord-style menu.
    val navBottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    BottomSheetScaffold(
        scaffoldState = scaffoldState,
        sheetPeekHeight = 112.dp + navBottom,
        sheetShape = RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp),
        sheetContainerColor = DiscordSheet,
        sheetContentColor = DiscordText,
        sheetDragHandle = {
            BottomSheetDefaults.DragHandle(
                modifier = Modifier.padding(vertical = 4.dp).testTag("call-drag-handle"),
                width = 32.dp,
                height = 4.dp,
                color = Color.White.copy(alpha = 0.35f),
            )
        },
        sheetContent = {
            Column(Modifier.fillMaxWidth().fillMaxHeight(0.90f)) {
                Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
                    ControlsRow(
                        micEnabled = micEnabled,
                        cameraEnabled = cameraEnabled,
                        screenSharing = screenSharing,
                        deafened = deafened,
                        speakerOn = speakerOn,
                        onToggleMic = onToggleMic,
                        onToggleCamera = onToggleCamera,
                        onToggleDeafen = { setDeafened(!deafened) },
                        onToggleSpeaker = { toggleSpeaker() },
                        onToggleScreenShare = onToggleScreenShare,
                        onEndCall = onEndCall,
                    )
                    Spacer(Modifier.height(14.dp))
                }
                Column(
                    Modifier
                        .fillMaxWidth()
                        .weight(1f)
                        .verticalScroll(rememberScrollState())
                        .navigationBarsPadding()
                        .padding(horizontal = 16.dp)
                        .padding(bottom = 24.dp),
                ) {
                    SheetAction(
                        label = if (screenSharing) "Stop Sharing" else "Share Your Screen",
                        icon = if (screenSharing) Icons.Filled.StopScreenShare else Icons.Filled.ScreenShare,
                        onClick = onToggleScreenShare,
                    )
                    Spacer(Modifier.height(10.dp))

                    SheetGroup {
                        SheetActionRow(
                            label = "Deafen",
                            icon = Icons.Filled.Headset,
                            onClick = { setDeafened(!deafened) },
                        )
                        SheetDivider()
                        SheetActionRow(
                            label = "Invite",
                            icon = Icons.Filled.PersonAdd,
                            onClick = { invite() },
                        )
                        SheetDivider()
                        SheetToggleRow(
                            label = "Noise Suppression",
                            icon = Icons.Filled.GraphicEq,
                            checked = audio.noiseSuppression,
                            onCheckedChange = { audio.noiseSuppression = it },
                        )
                    }
                    Spacer(Modifier.height(10.dp))

                    SheetGroup {
                        SheetActionRow(
                            label = "Share Activity Logs",
                            icon = Icons.Filled.Build,
                            onClick = { shareLogs() },
                        )
                        SheetDivider()
                        SheetToggleRow(
                            label = "Show Activity Debug Overlay",
                            icon = Icons.Filled.Build,
                            checked = debugOverlay,
                            onCheckedChange = { debugOverlay = it },
                        )
                        SheetDivider()
                        SheetToggleRow(
                            label = "Developer Activity Shelf",
                            icon = Icons.Filled.Build,
                            checked = debugShelf,
                            onCheckedChange = { debugShelf = it },
                        )
                    }
                    Spacer(Modifier.height(10.dp))

                    SheetGroup {
                        SheetActionRow(
                            label = "Voice Settings",
                            icon = Icons.Filled.Settings,
                            onClick = { showVoiceSettings = true },
                        )
                        SheetDivider()
                        SheetActionRow(
                            label = "Open Debug Panel",
                            icon = Icons.Filled.Build,
                            onClick = { showDebugPanel = true },
                        )
                    }
                    Spacer(Modifier.height(8.dp))
                }
            }
        },
    ) { padding ->
        Box(
            Modifier
                .fillMaxSize()
                .background(
                    Brush.verticalGradient(
                        listOf(Color(0xFF30353A), Color(0xFF1C1F22), Color(0xFF111214)),
                    ),
                ),
        ) {
            Canvas(Modifier.fillMaxSize()) {
                drawCircle(
                    color = Color(0x223A7F6B),
                    radius = size.minDimension * 0.62f,
                    center = androidx.compose.ui.geometry.Offset(size.width * 0.82f, size.height * 0.18f),
                )
                drawCircle(
                    color = Color(0x1A6B5B45),
                    radius = size.minDimension * 0.55f,
                    center = androidx.compose.ui.geometry.Offset(size.width * 0.12f, size.height * 0.42f),
                )
            }
            Column(
                Modifier
                    .fillMaxSize()
                    .padding(bottom = padding.calculateBottomPadding())
                    .statusBarsPadding(),
            ) {
            CallTopBar(
                title = title,
                peer = peer,
                status = callStatus,
                connected = connected,
                onParticipants = { scope.launch { scaffoldState.bottomSheetState.expand() } },
            )
            if (screenSharing) {
                Box(
                    Modifier
                        .fillMaxWidth()
                        .padding(bottom = 4.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        "Sharing screen",
                        color = Color(0xFF100A1C),
                        fontSize = 10.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier
                            .clip(RoundedCornerShape(50))
                            .background(VeilMint)
                            .padding(horizontal = 12.dp, vertical = 5.dp),
                    )
                }
            }
            Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                if (remoteTracks.isEmpty()) {
                    VoiceStage(
                        title = title,
                        peer = peer,
                        me = me,
                        callStatus = callStatus,
                        connected = connected,
                        elapsedSeconds = elapsedSeconds,
                        micEnabled = micEnabled,
                        callError = callError,
                    )
                } else {
                    val first = remoteTracks.first()
                    Box(Modifier.fillMaxSize()) {
                        CallVideo(first.second, eglContext, revision, Modifier.fillMaxSize())
                        Box(modifier = Modifier.align(Alignment.BottomStart).padding(16.dp)) {
                            Text(
                                first.first,
                                color = DiscordText,
                                fontSize = 11.sp,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(8.dp))
                                    .background(Color.Black.copy(alpha = 0.45f))
                                    .padding(horizontal = 9.dp, vertical = 5.dp),
                            )
                        }
                    }
                }

                if (cameraEnabled && showMyCamera) {
                    val local = localTrack
                    if (local != null) {
                        Box(
                            modifier = Modifier
                                .align(Alignment.TopEnd)
                                .padding(top = 12.dp, end = 12.dp)
                                .size(width = 108.dp, height = 156.dp)
                                .clip(RoundedCornerShape(14.dp))
                                .background(VeilPanel)
                                .clickable { onSwitchCamera() },
                        ) {
                            CallVideo(local, eglContext, revision, Modifier.fillMaxSize(), mirror = true)
                        }
                    }
                }

                if (debugOverlay || debugShelf) {
                    DebugOverlay(
                        modifier = Modifier.align(if (debugShelf) Alignment.BottomCenter else Alignment.TopStart),
                        title = title,
                        callStatus = callStatus,
                        tracks = remoteTracks.size,
                        micEnabled = micEnabled,
                        cameraEnabled = cameraEnabled,
                        screenSharing = screenSharing,
                    )
                }
            }
            }
        }
    }

    if (showVoiceSettings) {
        VoiceSettingsSheet(
            audio = audio,
            onDismiss = { showVoiceSettings = false },
            initialPage = (initialVoicePage - 1).coerceAtLeast(0),
        )
    }
    if (showDebugPanel) {
        AlertDialog(
            onDismissRequest = { showDebugPanel = false },
            containerColor = DiscordCard,
            title = { Text("Call diagnostics", color = DiscordText, fontSize = 18.sp, fontWeight = FontWeight.SemiBold) },
            text = {
                Text(
                    "status  $callStatus\npeer    ${peer?.displayName ?: title}\nmic     $micEnabled\ncamera  $cameraEnabled\nsharing $screenSharing\nvideo   ${remoteTracks.size} remote track(s)",
                    color = DiscordMuted,
                    fontSize = 12.sp,
                    fontFamily = FontFamily.Monospace,
                )
            },
            confirmButton = {
                TextButton(onClick = { showDebugPanel = false }) {
                    Text("Close", color = DiscordBlurple, fontWeight = FontWeight.SemiBold)
                }
            },
        )
    }
}

@Composable
private fun ControlsRow(
    micEnabled: Boolean,
    cameraEnabled: Boolean,
    screenSharing: Boolean,
    deafened: Boolean,
    speakerOn: Boolean,
    onToggleMic: () -> Unit,
    onToggleCamera: () -> Unit,
    onToggleDeafen: () -> Unit,
    onToggleSpeaker: () -> Unit,
    onToggleScreenShare: () -> Unit,
    onEndCall: () -> Unit,
) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(top = 2.dp),
        horizontalArrangement = Arrangement.SpaceEvenly,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        CallControlButton(
            icon = if (cameraEnabled) Icons.Filled.Videocam else Icons.Filled.VideocamOff,
            label = if (cameraEnabled) "Turn camera off" else "Turn camera on",
            style = if (cameraEnabled) ControlStyle.Active else ControlStyle.Inactive,
            onClick = onToggleCamera,
        )
        CallControlButton(
            icon = Icons.Filled.VolumeUp,
            label = if (speakerOn) "Switch to earpiece" else "Switch to speaker",
            style = if (!speakerOn) ControlStyle.Active else ControlStyle.Inactive,
            onClick = onToggleSpeaker,
        )
        CallControlButton(
            icon = if (micEnabled) Icons.Filled.Mic else Icons.Filled.MicOff,
            label = if (micEnabled) "Mute microphone" else "Unmute microphone",
            style = if (!micEnabled) ControlStyle.Muted else ControlStyle.Inactive,
            onClick = onToggleMic,
        )
        CallControlButton(
            icon = if (screenSharing) Icons.Filled.StopScreenShare else Icons.Filled.ScreenShare,
            label = if (screenSharing) "Stop sharing screen" else "Share your screen",
            style = if (screenSharing) ControlStyle.Active else ControlStyle.Inactive,
            dot = screenSharing,
            onClick = onToggleScreenShare,
        )
        CallControlButton(
            icon = Icons.Filled.CallEnd,
            label = "End call",
            style = ControlStyle.Danger,
            onClick = onEndCall,
        )
    }
}

private enum class ControlStyle { Active, Inactive, Muted, Danger }

@Composable
private fun CallControlButton(
    icon: ImageVector,
    label: String,
    style: ControlStyle,
    onClick: () -> Unit,
    dot: Boolean = false,
) {
    val background = when (style) {
        ControlStyle.Active -> Color.White
        ControlStyle.Muted -> Color.White
        ControlStyle.Danger -> DiscordRed
        ControlStyle.Inactive -> Color.White.copy(alpha = 0.12f)
    }
    val tint = when (style) {
        ControlStyle.Active -> Color(0xFF1E1F22)
        ControlStyle.Muted -> DiscordRed
        ControlStyle.Danger -> Color.White
        ControlStyle.Inactive -> Color.White
    }
    Box(contentAlignment = Alignment.Center) {
        Box(
            modifier = Modifier
                .size(48.dp)
                .clip(CircleShape)
                .background(background)
                .clickable(onClick = onClick),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, contentDescription = label, tint = tint, modifier = Modifier.size(22.dp))
        }
        if (dot) {
            Box(
                Modifier
                    .align(Alignment.TopEnd)
                    .padding(top = 2.dp, end = 2.dp)
                    .size(10.dp)
                    .clip(CircleShape)
                    .background(DiscordBlurple),
            )
        }
    }
}

@Composable
private fun SheetAction(label: String, icon: ImageVector, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(56.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(DiscordButton)
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, tint = DiscordText, modifier = Modifier.size(22.dp))
        Spacer(Modifier.width(16.dp))
        Text(label, color = DiscordText, fontSize = 16.sp, fontWeight = FontWeight.Medium)
    }
}

@Composable
private fun SheetGroup(content: @Composable () -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(DiscordCard),
    ) {
        content()
    }
}

@Composable
private fun SheetActionRow(label: String, icon: ImageVector, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 30.dp)
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, tint = DiscordText, modifier = Modifier.size(18.dp))
        Spacer(Modifier.width(10.dp))
        Text(label, color = DiscordText, fontSize = 14.sp, modifier = Modifier.weight(1f))
    }
}

@Composable
private fun SheetToggleRow(
    label: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    icon: ImageVector? = null,
    indented: Boolean = false,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 30.dp)
            .clickable { onCheckedChange(!checked) }
            .padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            Icon(icon, contentDescription = null, tint = DiscordText, modifier = Modifier.size(18.dp))
        } else if (indented) {
            Spacer(Modifier.width(18.dp))
        }
        if (icon != null || indented) Spacer(Modifier.width(10.dp))
        Text(
            label,
            color = DiscordText,
            fontSize = 14.sp,
            modifier = Modifier.weight(1f),
        )
        DiscordSwitch(checked, onCheckedChange)
    }
}

@Composable
private fun DiscordSwitch(checked: Boolean, onCheckedChange: (Boolean) -> Unit) {
    Box(Modifier.width(44.dp), contentAlignment = Alignment.Center) {
        Switch(
            checked = checked,
            onCheckedChange = onCheckedChange,
            modifier = Modifier.scale(0.82f),
            colors = SwitchDefaults.colors(
                checkedThumbColor = Color.White,
                checkedTrackColor = DiscordBlurple,
                checkedBorderColor = Color.Transparent,
                uncheckedThumbColor = Color.White,
                uncheckedTrackColor = DiscordFaint,
                uncheckedBorderColor = Color.Transparent,
            ),
        )
    }
}

@Composable
private fun SheetDivider() {
    HorizontalDivider(color = Color.White.copy(alpha = 0.055f), thickness = 1.dp)
}

@Composable
private fun CallTopBar(
    title: String,
    peer: User?,
    status: String,
    connected: Boolean,
    onParticipants: () -> Unit,
) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Avatar(title, peer?.avatarUrl, 34.dp)
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = DiscordText, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
            Text(
                if (connected) "Voice connected" else when (status) {
                    "starting" -> "Starting call…"
                    "connecting" -> "Connecting…"
                    "ringing" -> "Calling…"
                    "reconnecting" -> "Reconnecting…"
                    "failed" -> "Call failed"
                    "ending", "disconnected" -> "Call ended"
                    else -> "Veil call"
                },
                color = DiscordMuted,
                fontSize = 11.sp,
            )
        }
        Icon(
            Icons.Filled.People,
            contentDescription = "Participants",
            tint = DiscordMuted,
            modifier = Modifier.size(22.dp).clickable(onClick = onParticipants),
        )
    }
}

@Composable
private fun VoiceStage(
    title: String,
    peer: User?,
    me: User?,
    callStatus: String,
    connected: Boolean,
    elapsedSeconds: Long,
    micEnabled: Boolean,
    callError: String?,
) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box {
                Avatar(me?.displayName ?: "You", me?.avatarUrl, 72.dp)
                if (!micEnabled) {
                    Box(
                        modifier = Modifier
                            .align(Alignment.BottomEnd)
                            .offset(x = 1.dp, y = 1.dp)
                            .size(22.dp)
                            .clip(CircleShape)
                            .background(DiscordRed),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            Icons.Filled.MicOff,
                            contentDescription = "Muted",
                            tint = Color.White,
                            modifier = Modifier.size(12.dp),
                        )
                    }
                }
            }
            Text(
                "···",
                color = DiscordMuted.copy(alpha = 0.65f),
                fontSize = 18.sp,
                modifier = Modifier.padding(horizontal = 18.dp),
            )
            Avatar(peer?.displayName ?: title, peer?.avatarUrl, 72.dp)
        }
        Spacer(Modifier.height(26.dp))
        Text(title, color = DiscordText, fontSize = 21.sp, fontWeight = FontWeight.SemiBold)
        Spacer(Modifier.height(7.dp))
        Text(
            when {
                callStatus == "connected" -> "Connected"
                callStatus == "ringing" || callStatus == "starting" || callStatus == "connecting" -> "Ringing..."
                callStatus == "connecting" -> "Connecting..."
                callStatus == "reconnecting" -> "Reconnecting..."
                callStatus == "failed" -> "Call could not connect"
                else -> "Call ended"
            },
            color = DiscordMuted,
            fontSize = 14.sp,
        )
        Text(
            formatCallDuration(elapsedSeconds),
            color = DiscordMuted,
            fontSize = 14.sp,
            modifier = Modifier.padding(top = 4.dp),
        )
        if (callError != null) {
            Text(
                callError,
                color = Color(0xFFFF9AA6),
                fontSize = 10.sp,
                textAlign = TextAlign.Center,
                modifier = Modifier.padding(horizontal = 34.dp, vertical = 10.dp),
            )
        }
    }
}

private fun formatCallDuration(seconds: Long): String {
    val safe = seconds.coerceAtLeast(0)
    val hours = safe / 3600
    val minutes = (safe % 3600) / 60
    val secs = safe % 60
    return "%02d:%02d:%02d".format(hours, minutes, secs)
}

@Composable
private fun DebugOverlay(
    modifier: Modifier,
    title: String,
    callStatus: String,
    tracks: Int,
    micEnabled: Boolean,
    cameraEnabled: Boolean,
    screenSharing: Boolean,
) {
    Column(
        modifier = modifier
            .padding(12.dp)
            .clip(RoundedCornerShape(8.dp))
            .background(Color.Black.copy(alpha = 0.72f))
            .padding(horizontal = 10.dp, vertical = 8.dp),
    ) {
        Text("veil/$title", color = DiscordMint, fontSize = 10.sp, fontFamily = FontFamily.Monospace)
        Text("state=$callStatus tracks=$tracks", color = Color.White, fontSize = 9.sp, fontFamily = FontFamily.Monospace)
        Text("mic=$micEnabled cam=$cameraEnabled share=$screenSharing", color = Color.White, fontSize = 9.sp, fontFamily = FontFamily.Monospace)
    }
}

private val DiscordMint = Color(0xFF57F287)

private fun shareText(context: Context, text: String) {
    val send = Intent(Intent.ACTION_SEND).apply {
        type = "text/plain"
        putExtra(Intent.EXTRA_TEXT, text)
    }
    runCatching {
        context.startActivity(Intent.createChooser(send, "Share").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}

/**
 * Small persisted state holder for the voice settings pages. Discord keeps
 * these values across calls; doing the same makes the toggles feel real even
 * when the WebRTC build does not expose a runtime DSP switch.
 */
private class CallAudioState(private val prefs: SharedPreferences) {
    private var noiseState by mutableStateOf(prefs.getBoolean("noise", true))
    private var echoState by mutableStateOf(prefs.getBoolean("echo", true))
    private var gainState by mutableStateOf(prefs.getBoolean("gain", true))
    private var advancedState by mutableStateOf(prefs.getBoolean("advanced", true))
    private var modeState by mutableStateOf(prefs.getString("noise_mode", "krisp") ?: "krisp")
    private var sensitivityState by mutableFloatStateOf(prefs.getFloat("sensitivity", 0.42f))
    private var soundboardState by mutableFloatStateOf(prefs.getFloat("soundboard", 0.8f))

    var noiseSuppression: Boolean
        get() = noiseState
        set(value) { noiseState = value; prefs.edit().putBoolean("noise", value).apply() }
    var echoCancellation: Boolean
        get() = echoState
        set(value) { echoState = value; prefs.edit().putBoolean("echo", value).apply() }
    var autoGain: Boolean
        get() = gainState
        set(value) { gainState = value; prefs.edit().putBoolean("gain", value).apply() }
    var advancedVoiceActivity: Boolean
        get() = advancedState
        set(value) { advancedState = value; prefs.edit().putBoolean("advanced", value).apply() }
    var noiseMode: String
        get() = modeState
        set(value) { modeState = value; prefs.edit().putString("noise_mode", value).apply() }
    var sensitivity: Float
        get() = sensitivityState
        set(value) { sensitivityState = value; prefs.edit().putFloat("sensitivity", value).apply() }
    var soundboardVolume: Float
        get() = soundboardState
        set(value) { soundboardState = value; prefs.edit().putFloat("soundboard", value).apply() }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun VoiceSettingsSheet(audio: CallAudioState, onDismiss: () -> Unit, initialPage: Int = 0) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var page by remember { mutableStateOf(initialPage.coerceIn(0, 1)) }
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = DiscordSheet,
        contentColor = DiscordText,
        dragHandle = {
            BottomSheetDefaults.DragHandle(
                modifier = Modifier.padding(vertical = 10.dp),
                width = 32.dp,
                height = 4.dp,
                color = Color.White.copy(alpha = 0.35f),
            )
        },
    ) {
        if (page == 0) {
            VoiceSettingsPage(audio = audio, onProcessing = { page = 1 })
        } else {
            VoiceProcessingPage(audio = audio, onBack = { page = 0 })
        }
    }
}

@Composable
private fun VoiceSettingsPage(audio: CallAudioState, onProcessing: () -> Unit, previewVolume: Float? = null) {
    val context = LocalContext.current
    val audioManager = remember { context.getSystemService(AudioManager::class.java) }
    val maxVolume = remember { audioManager?.getStreamMaxVolume(AudioManager.STREAM_VOICE_CALL)?.coerceAtLeast(1) ?: 1 }
    var volume by remember {
        mutableFloatStateOf(
            previewVolume ?: (((audioManager?.getStreamVolume(AudioManager.STREAM_VOICE_CALL) ?: 1).toFloat() / maxVolume).coerceIn(0f, 1f)),
        )
    }
    var autoSensitivity by remember { mutableStateOf(false) }

    Column(
        Modifier
            .fillMaxWidth()
            .fillMaxHeight(0.92f)
            .verticalScroll(rememberScrollState())
            .navigationBarsPadding()
            .padding(horizontal = 16.dp)
            .padding(bottom = 28.dp),
    ) {
        SettingsSectionLabel("INPUT")
        HorizontalDivider(color = Color.White.copy(alpha = 0.055f))
        SettingsValueRow("Input Mode", "Voice Activity")
        HorizontalDivider(color = Color.White.copy(alpha = 0.055f))
        SettingsToggleRow("Auto Sensitivity", autoSensitivity) { autoSensitivity = it }
        Text(
            "Sensitivity",
            color = DiscordText,
            fontSize = 16.sp,
            fontWeight = FontWeight.Medium,
            modifier = Modifier.padding(top = 10.dp, bottom = 2.dp),
        )
        DiscordSlider(
            value = audio.sensitivity,
            onChange = { audio.sensitivity = it },
            colors = listOf(Color(0xFFF0B232), DiscordGreen),
        )

        Spacer(Modifier.height(18.dp))
        SettingsSectionLabel("OUTPUT")
        HorizontalDivider(color = Color.White.copy(alpha = 0.055f))
        Text(
            "Volume",
            color = DiscordText,
            fontSize = 16.sp,
            fontWeight = FontWeight.Medium,
            modifier = Modifier.padding(top = 10.dp, bottom = 2.dp),
        )
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.VolumeUp, contentDescription = "Quiet", tint = DiscordMuted, modifier = Modifier.size(22.dp))
            Spacer(Modifier.width(12.dp))
            Box(Modifier.weight(1f)) {
                DiscordSlider(
                    value = volume,
                    onChange = {
                        volume = it
                        audioManager?.setStreamVolume(
                            AudioManager.STREAM_VOICE_CALL,
                            (it * maxVolume).toInt().coerceIn(0, maxVolume),
                            0,
                        )
                    },
                    colors = listOf(DiscordBlurple, DiscordBlurple),
                )
            }
            Spacer(Modifier.width(12.dp))
            Icon(Icons.Filled.VolumeUp, contentDescription = "Loud", tint = DiscordMuted, modifier = Modifier.size(22.dp))
        }

        Text(
            "Need help with voice or video? Check out our troubleshooting guide.",
            color = DiscordMuted,
            fontSize = 14.sp,
            modifier = Modifier.padding(top = 6.dp, bottom = 10.dp),
        )

        Spacer(Modifier.height(10.dp))
        SettingsSectionLabel("SOUNDBOARD")
        HorizontalDivider(color = Color.White.copy(alpha = 0.055f))
        Text(
            "Soundboard Volume",
            color = DiscordText,
            fontSize = 16.sp,
            fontWeight = FontWeight.Medium,
            modifier = Modifier.padding(top = 10.dp, bottom = 2.dp),
        )
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.VolumeUp, contentDescription = "Quiet", tint = DiscordMuted, modifier = Modifier.size(22.dp))
            Spacer(Modifier.width(12.dp))
            Box(Modifier.weight(1f)) {
                DiscordSlider(
                    value = audio.soundboardVolume,
                    onChange = { audio.soundboardVolume = it },
                    colors = listOf(DiscordBlurple, DiscordBlurple),
                )
            }
            Spacer(Modifier.width(12.dp))
            Icon(Icons.Filled.VolumeUp, contentDescription = "Loud", tint = DiscordMuted, modifier = Modifier.size(22.dp))
        }
        Text(
            "Control how loud sounds are for you personally. For more info, click here.",
            color = DiscordMuted,
            fontSize = 14.sp,
            modifier = Modifier.padding(top = 6.dp),
        )
        Spacer(Modifier.height(10.dp))
        SettingsActionRow("Voice Processing", icon = Icons.Filled.GraphicEq, onClick = onProcessing)
    }
}

@Composable
private fun VoiceProcessingPage(audio: CallAudioState, onBack: () -> Unit) {
    Column(
        Modifier
            .fillMaxWidth()
            .fillMaxHeight(0.92f)
            .verticalScroll(rememberScrollState())
            .navigationBarsPadding()
            .padding(horizontal = 16.dp)
            .padding(bottom = 28.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth().height(48.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(
                Icons.Filled.KeyboardArrowLeft,
                contentDescription = "Back",
                tint = DiscordText,
                modifier = Modifier.size(26.dp).clickable(onClick = onBack),
            )
            Spacer(Modifier.width(10.dp))
            Text("Voice Processing", color = DiscordText, fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
        }
        SettingsSectionLabel("VOICE PROCESSING")
        HorizontalDivider(color = Color.White.copy(alpha = 0.055f))
        SettingsToggleRow("Echo Cancellation", audio.echoCancellation) { audio.echoCancellation = it }
        HorizontalDivider(color = Color.White.copy(alpha = 0.055f))
        Text(
            "Noise Suppression",
            color = DiscordText,
            fontSize = 16.sp,
            fontWeight = FontWeight.Medium,
            modifier = Modifier.padding(top = 10.dp),
        )
        Text(
            "Suppress background noise from your mic.",
            color = DiscordMuted,
            fontSize = 14.sp,
        )
        Spacer(Modifier.height(8.dp))
        NoiseModeRow("Krisp", "krisp", audio)
        NoiseModeRow("Standard", "standard", audio)
        NoiseModeRow("None", "none", audio)
        Spacer(Modifier.height(10.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("krisp", color = Color(0xFF8B5CF6), fontSize = 34.sp, fontWeight = FontWeight.Bold, letterSpacing = (-1).sp)
            Spacer(Modifier.width(14.dp))
            Text("Learn More", color = Color(0xFF00A8FC), fontSize = 16.sp)
        }
        Spacer(Modifier.height(14.dp))
        HorizontalDivider(color = Color.White.copy(alpha = 0.055f))
        SettingsToggleRow("Automatic Gain Control", audio.autoGain) { audio.autoGain = it }
        HorizontalDivider(color = Color.White.copy(alpha = 0.055f))
        SettingsToggleRow(
            label = "Advanced Voice Activity",
            checked = audio.advancedVoiceActivity,
            description = "Turning this off may help if your voice is not being detected by the automatic input sensitivity.",
        ) { audio.advancedVoiceActivity = it }
    }
}

@Composable
private fun NoiseModeRow(label: String, value: String, audio: CallAudioState) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(32.dp)
            .clickable { audio.noiseMode = value }
            .padding(horizontal = 24.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, color = DiscordText, fontSize = 16.sp, modifier = Modifier.weight(1f))
        if (audio.noiseMode == value) {
            Icon(Icons.Filled.Check, contentDescription = "Selected", tint = DiscordBlurple, modifier = Modifier.size(22.dp))
        }
    }
}

@Composable
private fun SettingsSectionLabel(text: String) {
    Text(
        text,
        color = DiscordMuted,
        fontSize = 12.sp,
        fontWeight = FontWeight.SemiBold,
        letterSpacing = 0.6.sp,
        modifier = Modifier.padding(top = 10.dp, bottom = 6.dp),
    )
}

@Composable
private fun SettingsValueRow(label: String, value: String) {
    Row(
        modifier = Modifier.fillMaxWidth().height(32.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, color = DiscordText, fontSize = 14.sp, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1f))
        Text(value, color = DiscordMuted, fontSize = 14.sp)
    }
}

@Composable
private fun SettingsActionRow(label: String, icon: ImageVector, onClick: () -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth().height(32.dp).clickable(onClick = onClick),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, tint = DiscordText, modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(12.dp))
        Text(label, color = DiscordText, fontSize = 14.sp, modifier = Modifier.weight(1f))
    }
}

@Composable
private fun SettingsToggleRow(
    label: String,
    checked: Boolean,
    description: String? = null,
    onCheckedChange: (Boolean) -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 30.dp)
            .clickable { onCheckedChange(!checked) }
            .padding(vertical = 1.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(label, color = DiscordText, fontSize = 14.sp, fontWeight = FontWeight.Medium)
            if (description != null) {
                Text(description, color = DiscordMuted, fontSize = 12.sp, modifier = Modifier.padding(top = 2.dp))
            }
        }
        DiscordSwitch(checked, onCheckedChange)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun DiscordSlider(
    value: Float,
    onChange: (Float) -> Unit,
    colors: List<Color>,
) {
    Box(Modifier.fillMaxWidth().height(38.dp), contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxWidth().height(5.dp)) {
            val radius = size.height / 2
            drawLine(
                color = Color(0xFF5C5F66),
                start = androidx.compose.ui.geometry.Offset(0f, size.height / 2),
                end = androidx.compose.ui.geometry.Offset(size.width, size.height / 2),
                strokeWidth = size.height,
                cap = StrokeCap.Round,
            )
            val end = size.width * value.coerceIn(0f, 1f)
            if (end > 0f) {
                drawLine(
                    brush = Brush.horizontalGradient(colors, startX = 0f, endX = size.width.coerceAtLeast(1f)),
                    start = androidx.compose.ui.geometry.Offset(0f, size.height / 2),
                    end = androidx.compose.ui.geometry.Offset(end, size.height / 2),
                    strokeWidth = size.height,
                    cap = StrokeCap.Round,
                )
            }
        }
        Slider(
            value = value,
            onValueChange = onChange,
            modifier = Modifier.fillMaxWidth(),
            thumb = {
                Box(
                    Modifier
                        .size(22.dp)
                        .clip(CircleShape)
                        .background(Color.White),
                )
            },
            colors = SliderDefaults.colors(
                thumbColor = Color.White,
                activeTrackColor = Color.Transparent,
                inactiveTrackColor = Color.Transparent,
                activeTickColor = Color.Transparent,
                inactiveTickColor = Color.Transparent,
            ),
        )
    }
}

@Composable
fun CallDemoScreen(expanded: Boolean = false, voicePage: Int = 0) {
    val peer = User(
        id = "demo-peer",
        username = "shaloh",
        displayName = "shaloh",
        avatarUrl = null,
    )
    val me = User(
        id = "demo-me",
        username = "you",
        displayName = "You",
        avatarUrl = null,
    )
    CallStageLayout(
        title = "shaloh",
        callStatus = "ringing",
        peer = peer,
        me = me,
        elapsedSeconds = 2,
        micEnabled = false,
        cameraEnabled = false,
        screenSharing = false,
        callError = null,
        remoteTracks = emptyList(),
        localTrack = null,
        eglContext = null,
        revision = 0,
        onToggleMic = {},
        onToggleCamera = {},
        onSwitchCamera = {},
        onToggleScreenShare = {},
        onEndCall = {},
        initialExpanded = expanded,
        initialVoicePage = voicePage,
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CallSettingsDemoScreen(page: Int) {
    val context = LocalContext.current
    val audio = remember {
        CallAudioState(context.getSharedPreferences("veil-call", Context.MODE_PRIVATE))
    }
    Box(
        Modifier
            .fillMaxSize()
            .background(DiscordSheet)
            .statusBarsPadding(),
    ) {
        Column(Modifier.fillMaxSize()) {
            BottomSheetDefaults.DragHandle(
                modifier = Modifier
                    .align(Alignment.CenterHorizontally)
                    .padding(vertical = 10.dp),
                width = 32.dp,
                height = 4.dp,
                color = Color.White.copy(alpha = 0.35f),
            )
            if (page == 2) {
                VoiceProcessingPage(audio = audio, onBack = {})
            } else {
                VoiceSettingsPage(audio = audio, onProcessing = {}, previewVolume = 0.65f)
            }
        }
    }
}

@Composable
fun CallVideo(track: VideoTrack?, eglContext: EglBase.Context?, revision: Int, modifier: Modifier = Modifier, mirror: Boolean = false) {
    val context = LocalContext.current
    // One renderer per EGL context and track. The old effect re-attached the
    // sink on every revision increment (each ICE/state change), and released
    // the renderer in a separate effect, which could release it while a sink
    // was still attached and crash WebRTC natively.
    val renderer = remember(eglContext, track) {
        eglContext?.let { ctx ->
            runCatching {
                SurfaceViewRenderer(context).apply {
                    init(ctx, null)
                    setMirror(mirror)
                    setEnableHardwareScaler(true)
                }
            }.getOrNull()
        }
    }
    if (renderer == null) {
        Box(modifier.background(VeilPanel))
        return
    }
    AndroidView(factory = { renderer }, modifier = modifier)
    DisposableEffect(renderer, track) {
        if (track != null) runCatching { track.addSink(renderer) }
        onDispose {
            if (track != null) runCatching { track.removeSink(renderer) }
            runCatching { renderer.release() }
        }
    }
}

@Composable
private fun IncomingCallDialog(model: AppModel, call: app.veil.mobile.core.Call, onAccept: () -> Unit) {
    val peer = model.conversations.firstOrNull { it.id == call.conversationId }?.peer(model.me)
    AlertDialog(
        onDismissRequest = { model.declineCall() },
        containerColor = VeilPanel,
        title = {
            Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
                Avatar(peer?.displayName ?: "Someone", peer?.avatarUrl, 66.dp)
                Text("Incoming ${if (call.mode == "video") "video" else "voice"} call", color = VeilText, fontSize = 18.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 14.dp))
                Text(peer?.displayName ?: "A private caller", color = VeilMuted, fontSize = 12.sp)
            }
        },
        text = { Text("End-to-end encrypted in transit. Nothing is recorded.", color = VeilMuted, fontSize = 11.sp, textAlign = TextAlign.Center) },
        confirmButton = {
            TextButton(onClick = onAccept) {
                Icon(Icons.Outlined.Call, contentDescription = null, tint = VeilMint, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text("Accept", color = VeilMint, fontWeight = FontWeight.SemiBold)
            }
        },
        dismissButton = {
            TextButton(onClick = { model.declineCall() }) { Text("Decline", color = Color(0xFFFF9AA6)) }
        },
    )
}
