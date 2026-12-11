package app.veil.mobile.ui

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.graphics.SurfaceTexture
import android.media.AudioManager
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.view.TextureView
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.togetherWith
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.keyframes
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.animation.core.animateOffsetAsState
import androidx.compose.animation.core.snap
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.IntOffset
import kotlin.math.roundToInt
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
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
import androidx.compose.foundation.layout.imePadding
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
import androidx.compose.material.icons.filled.Call
import androidx.compose.material.icons.filled.CallEnd
import androidx.compose.material.icons.filled.Cameraswitch
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Headset
import androidx.compose.material.icons.filled.ChatBubble
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.Headphones
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowLeft
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.MicOff
import androidx.compose.material.icons.filled.People
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PersonAdd
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.ScreenShare
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.StopScreenShare
import androidx.compose.material.icons.filled.Videocam
import androidx.compose.material.icons.filled.VideocamOff
import androidx.compose.material.icons.filled.VolumeUp
import androidx.compose.material.icons.outlined.Call
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.BottomSheetScaffold
import androidx.compose.material3.CircularProgressIndicator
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
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import app.veil.mobile.data.AppModel
import app.veil.mobile.data.CallManager
import app.veil.mobile.core.VeilLog
import app.veil.mobile.ui.theme.VeilMint
import app.veil.mobile.ui.theme.VeilMuted
import app.veil.mobile.ui.theme.VeilPanel
import app.veil.mobile.ui.theme.VeilText
import app.veil.mobile.core.User
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import livekit.org.webrtc.EglBase
import livekit.org.webrtc.EglRenderer
import livekit.org.webrtc.GlRectDrawer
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
    var bubbleCenter by remember { mutableStateOf<androidx.compose.ui.geometry.Offset?>(null) }
    val openCall = model.activeCall
    LaunchedEffect(openCall?.id) {
        if (openCall == null) {
            model.callMinimized = false
            bubbleCenter = null
        }
    }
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
    if (call != null) {
        if (model.callMinimized) {
            OngoingCallBar(
                model = model,
                initialCenter = bubbleCenter,
                onCenterChanged = { bubbleCenter = it },
                onRestore = { model.callMinimized = false },
            )
        } else {
            BackHandler(enabled = call != null) { model.callMinimized = true }
            Box(Modifier.fillMaxSize().background(Color(0xFF07060B))) {
                CallStage(
                    model = model,
                    onProjection = {
                        val manager = context.getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                        projection.launch(manager.createScreenCaptureIntent())
                    },
                    onMinimize = { model.callMinimized = true },
                    onOpenChat = {
                        model.callMinimized = true
                        model.activeCall?.conversationId?.let { model.openConversation(it) }
                    },
                )
            }
        }
    }
    model.incomingCall?.let { incoming -> IncomingCallDialog(model, incoming) { acceptWithPermissions(incoming) } }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun CallStage(
    model: AppModel,
    onProjection: () -> Unit,
    onMinimize: () -> Unit,
    onOpenChat: () -> Unit,
) {
    val context = LocalContext.current
    val cameraPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) model.toggleCamera() else model.clearCallError()
    }
    val tracks = model.videoTracks()
    val revision = model.callRevision
    val call = model.activeCall
    var screenFullscreen by remember(call?.id) { mutableStateOf(false) }
    var appeared by remember(call?.id) { mutableStateOf(false) }
    LaunchedEffect(call?.id) { appeared = true }
    val entranceAlpha by animateFloatAsState(
        targetValue = if (appeared) 1f else 0f,
        animationSpec = tween(240),
        label = "call-entrance-alpha",
    )
    val entranceScale by animateFloatAsState(
        targetValue = if (appeared) 1f else 0.965f,
        animationSpec = spring(dampingRatio = 0.86f, stiffness = 380f),
        label = "call-entrance-scale",
    )
    val fullscreenTrack = tracks.firstOrNull { it.screen }
        ?.takeIf { model.isRemoteScreenSharing() }
    LaunchedEffect(fullscreenTrack) {
        if (fullscreenTrack == null) screenFullscreen = false
        else screenFullscreen = true
    }
    BackHandler(enabled = screenFullscreen) { screenFullscreen = false }
    // The user may have opened another DM after minimizing; the call UI must
    // keep using the room's own conversation.
    val conversation = model.conversations.firstOrNull { it.id == call?.conversationId }
        ?: model.selectedConversation
    val peer = conversation?.peer(model.me)
    val title = conversation?.displayTitle(model.me) ?: "Veil call"
    val connected = model.callStatus == "connected"
    var elapsed by remember(call?.id) { mutableStateOf(0L) }
    val myId = model.me
    val remote = call?.participants?.firstOrNull { it.userId != myId }
    // "Joined" means at least one other participant is actually present. The
    // server row is authoritative, but media already flowing is proof of life
    // when a call.state frame is late or was missed.
    val remoteServerJoined = call?.participants?.any { it.userId != myId && it.state == "joined" } == true
    val remoteMedia = tracks.isNotEmpty() || model.hasRemoteAudio()
    val remoteJoined = remoteServerJoined || remoteMedia
    val remoteMediaJoined = remoteJoined && remoteMedia
    val participantCount = call?.participants?.count { it.state == "joined" }
        ?.takeIf { it > 0 }
        ?: (conversation?.members?.size ?: 2)
    LaunchedEffect(call?.id, connected) {
        if (call != null && connected) {
            while (true) {
                model.refreshCallSummary()
                delay(4_000)
            }
        }
    }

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

    Box(
        Modifier
            .fillMaxSize()
            .alpha(entranceAlpha)
            .scale(entranceScale),
    ) {
    CallStageLayout(
        title = title,
        callStatus = model.callStatus,
        serverStatus = call?.status,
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
        onRetry = { model.retryCall() },
        onMinimize = onMinimize,
        onOpenChat = onOpenChat,
        remoteJoined = remoteJoined,
        remoteMediaJoined = remoteMediaJoined,
        remoteState = remote?.state,
        remoteScreenSharing = model.isRemoteScreenSharing(),
        participantCount = participantCount,
        onFullscreenScreen = { screenFullscreen = true },
    )
    }
    if (screenFullscreen && fullscreenTrack != null) {
        Dialog(
            onDismissRequest = { screenFullscreen = false },
            properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
        ) {
            Box(
                Modifier
                    .fillMaxSize()
                    .background(Color.Black)
                    .clickable { screenFullscreen = false },
            ) {
                CallVideo(
                    fullscreenTrack.track,
                    model.callEglContext,
                    model.callRevision,
                    Modifier.fillMaxSize(),
                )
                Row(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .statusBarsPadding()
                        .padding(16.dp)
                        .clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.55f))
                        .clickable { screenFullscreen = false }
                        .padding(10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(
                        androidx.compose.material.icons.Icons.Filled.Close,
                        contentDescription = "Exit fullscreen",
                        tint = Color.White,
                        modifier = Modifier.size(20.dp),
                    )
                }
            }
        }
    }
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
    serverStatus: String? = null,
    peer: User?,
    me: User?,
    elapsedSeconds: Long,
    micEnabled: Boolean,
    cameraEnabled: Boolean,
    screenSharing: Boolean,
    callError: String?,
    remoteTracks: List<CallManager.RemoteVideo>,
    localTrack: VideoTrack?,
    eglContext: EglBase.Context?,
    revision: Int,
    onToggleMic: () -> Unit,
    onToggleCamera: () -> Unit,
    onSwitchCamera: () -> Unit,
    onToggleScreenShare: () -> Unit,
    onEndCall: () -> Unit,
    onRetry: () -> Unit = {},
    onMinimize: () -> Unit = {},
    onOpenChat: () -> Unit = {},
    remoteJoined: Boolean = false,
    remoteMediaJoined: Boolean = remoteJoined,
    remoteState: String? = null,
    remoteScreenSharing: Boolean = false,
    participantCount: Int = 2,
    onFullscreenScreen: () -> Unit = {},
    initialExpanded: Boolean = false,
    initialVoicePage: Int = 0,
) {
    val context = LocalContext.current
    val audioManager = remember { context.getSystemService(AudioManager::class.java) }
    val audio = remember { CallAudioState(context.getSharedPreferences("veil-call", Context.MODE_PRIVATE)) }
    android.util.Log.d(
        "VeilCallStage",
        "local=" + localTrack?.id() + " cam=" + cameraEnabled +
            " egl=" + (eglContext != null) +
            " remote=" + remoteTracks.joinToString { it.track.id() + (if (it.screen) ":screen" else "") },
    )
    val scaffoldState = rememberBottomSheetScaffoldState(
        bottomSheetState = rememberStandardBottomSheetState(
            initialValue = if (initialExpanded) SheetValue.Expanded else SheetValue.PartiallyExpanded,
            skipHiddenState = true,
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
    var dockVisible by remember { mutableStateOf(true) }
    var invitedSince by remember { mutableStateOf<Long?>(null) }

    val sheetExpanded = scaffoldState.bottomSheetState.currentValue == SheetValue.Expanded
    LaunchedEffect(remoteState) {
        invitedSince = if (remoteState == "invited") System.currentTimeMillis() else null
    }
    // Measure the grace from when this invitation actually started, not from
    // the age of a long-running room that just re-invited the peer.
    val invitedSeconds = invitedSince?.let {
        ((System.currentTimeMillis() - it) / 1000).coerceAtLeast(0)
    } ?: elapsedSeconds
    // Discord keeps the caller greyed-out while they are still ringing. Once
    // the invite has sat unanswered for a few seconds the room becomes the
    // calmer "you're alone in this call" surface, but the call stays open so
    // the other person can still walk in.
    val waitingLong = connected && !remoteJoined && (
        remoteState == "left" || remoteState == "declined" || remoteState == "missed" ||
            (remoteState != null && invitedSeconds >= 12)
        )
    val navBottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding().coerceAtLeast(0.dp)
    // Never animate the scaffold peek to zero: Material3 can briefly produce
    // negative content padding while collapsing a bottom sheet, which crashed
    // with "Bottom padding must be non-negative". A 1 dp sliver is invisible.
    val targetPeek = if (dockVisible || sheetExpanded) 110.dp + navBottom else 1.dp
    val sheetColour by animateColorAsState(
        if (sheetExpanded) DiscordSheet else Color(0xFF17181C),
        animationSpec = tween(180),
        label = "call-sheet-colour",
    )
    val peek by animateDpAsState(
        targetValue = targetPeek,
        animationSpec = spring(dampingRatio = 0.86f, stiffness = 420f),
        label = "call-dock-height",
    )
    val stageInteraction = remember { MutableInteractionSource() }
    val stageAlpha by animateFloatAsState(
        targetValue = if (sheetExpanded) 0f else 1f,
        animationSpec = tween(180),
        label = "call-stage-alpha",
    )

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
            appendLine("remote joined: $remoteJoined")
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

    fun expandSheet() {
        dockVisible = true
        scope.launch { scaffoldState.bottomSheetState.expand() }
    }

    BottomSheetScaffold(
        scaffoldState = scaffoldState,
        sheetPeekHeight = peek.coerceAtLeast(0.dp),
        sheetShape = RoundedCornerShape(topStart = 26.dp, topEnd = 26.dp),
        sheetContainerColor = sheetColour,
        sheetContentColor = DiscordText,
        sheetDragHandle = {
            BottomSheetDefaults.DragHandle(
                modifier = Modifier.padding(vertical = 5.dp).testTag("call-drag-handle"),
                width = 34.dp,
                height = 4.dp,
                color = Color.White.copy(alpha = 0.38f),
            )
        },
        sheetContent = {
            Column(Modifier.fillMaxWidth().fillMaxHeight(0.92f)) {
                CallDock(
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
                Column(
                    Modifier
                        .fillMaxWidth()
                        .weight(1f)
                        .verticalScroll(rememberScrollState())
                        .navigationBarsPadding()
                        .padding(horizontal = 16.dp)
                        .padding(top = 6.dp, bottom = 26.dp),
                ) {
                    Spacer(Modifier.height(4.dp))
                    SheetGroup {
                        SheetActionRow(
                            label = "Activities",
                            icon = Icons.Filled.GridView,
                            onClick = { shareText(context, "Activities are not available in this build yet.") },
                        )
                        SheetDivider()
                        SheetActionRow(
                            label = "Show Chat",
                            icon = Icons.Filled.ChatBubble,
                            onClick = onOpenChat,
                        )
                    }
                    Spacer(Modifier.height(18.dp))

                    SettingsSectionLabel("Voice & Video Settings")
                    SheetGroup {
                        SheetToggleRow(
                            label = "Deafen",
                            description = "Disables all sound",
                            icon = Icons.Filled.Headphones,
                            checked = deafened,
                            onCheckedChange = { setDeafened(it) },
                        )
                        SheetDivider()
                        SheetActionRow(
                            label = "Change Audio Output",
                            icon = Icons.Filled.VolumeUp,
                            chevron = true,
                            onClick = { toggleSpeaker() },
                        )
                        SheetDivider()
                        SheetToggleRow(
                            label = "Only Show Videos",
                            description = "We won't show non-video participants",
                            icon = Icons.Filled.Videocam,
                            checked = !showMyCamera,
                            onCheckedChange = { showMyCamera = !it },
                        )
                        SheetDivider()
                        SheetToggleRow(
                            label = "Show My Own Camera",
                            icon = Icons.Filled.Person,
                            checked = showMyCamera,
                            onCheckedChange = {
                                showMyCamera = it
                                if (cameraEnabled != it) onToggleCamera()
                            },
                        )
                    }
                    Spacer(Modifier.height(18.dp))

                    SettingsSectionLabel("Noise Suppression")
                    SheetGroup {
                        NoiseModeRow("Krisp", "krisp", audio)
                        SheetDivider()
                        NoiseModeRow("Standard", "standard", audio)
                        SheetDivider()
                        NoiseModeRow("None", "none", audio)
                    }
                    Text(
                        "A non-standard iOS microphone mode is active. If you prefer to use one of Discord's noise suppression options, select the standard microphone mode in your system settings.",
                        color = DiscordMuted,
                        fontSize = 12.sp,
                        lineHeight = 16.sp,
                        modifier = Modifier.padding(top = 10.dp, bottom = 6.dp),
                    )
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            "krisp",
                            color = Color(0xFF8B5CF6),
                            fontSize = 30.sp,
                            fontWeight = FontWeight.Bold,
                            letterSpacing = (-1).sp,
                        )
                        Spacer(Modifier.weight(1f))
                        Text("Learn More", color = Color(0xFF00A8FC), fontSize = 13.sp)
                    }
                    Spacer(Modifier.height(16.dp))
                    SheetGroup {
                        SheetActionRow(
                            label = "Voice & Video Settings",
                            description = "Adjust your personal voice & video settings",
                            icon = Icons.Filled.Settings,
                            chevron = true,
                            modifier = Modifier.testTag("call-voice-settings"),
                            onClick = { showVoiceSettings = true },
                        )
                    }
                    Spacer(Modifier.height(18.dp))

                    SettingsSectionLabel("For Developers")
                    SheetGroup {
                        SheetActionRow(
                            label = "Leave Activity",
                            icon = Icons.Filled.Close,
                            onClick = onEndCall,
                        )
                        SheetDivider()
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
                    }
                    Spacer(Modifier.height(8.dp))
                }
            }
        },
    ) { _ ->
        Box(
            Modifier
                .fillMaxSize()
                .background(CallBackdrop)
                .clickable(
                    interactionSource = stageInteraction,
                    indication = null,
                ) {
                    if (!sheetExpanded) dockVisible = !dockVisible
                },
        ) {
            Canvas(Modifier.fillMaxSize()) {
                drawCircle(
                    color = Color(0x1A5B6C7A),
                    radius = size.minDimension * 0.7f,
                    center = androidx.compose.ui.geometry.Offset(size.width * 0.9f, size.height * 0.08f),
                )
            }
            Column(
                Modifier
                    .fillMaxSize()
                    .alpha(stageAlpha)
                    .padding(bottom = peek.coerceAtLeast(0.dp))
                    .statusBarsPadding(),
            ) {
                CallTopBar(
                    title = title,
                    peer = peer,
                    me = me,
                    status = callStatus,
                    connected = connected,
                    elapsedSeconds = elapsedSeconds,
                    participantCount = participantCount,
                    speakerOn = speakerOn,
                    onToggleSpeaker = { toggleSpeaker() },
                    onParticipants = { expandSheet() },
                    onChat = onOpenChat,
                    onMinimize = {
                        if (sheetExpanded) scope.launch { scaffoldState.bottomSheetState.partialExpand() }
                        else onMinimize()
                    },
                )
                if (callStatus == "connecting" || callStatus == "starting") {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(7.dp),
                    ) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(11.dp),
                            strokeWidth = 1.5.dp,
                            color = DiscordMuted,
                        )
                        Text(
                            if (serverStatus == "ringing") "Ringing…" else "Connecting…",
                            color = DiscordMuted,
                            fontSize = 10.sp,
                            fontWeight = FontWeight.Medium,
                        )
                    }
                }
                if (callStatus == "reconnecting") {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(7.dp),
                    ) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(11.dp),
                            strokeWidth = 1.5.dp,
                            color = DiscordMuted,
                        )
                        Text(
                            "Connecting…",
                            color = DiscordMuted,
                            fontSize = 10.sp,
                            fontWeight = FontWeight.Medium,
                        )
                    }
                }
                if (callStatus == "failed") {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 3.dp)
                            .clip(RoundedCornerShape(12.dp))
                            .background(Color(0xFFF23F43).copy(alpha = 0.14f))
                            .padding(horizontal = 10.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            callError ?: "The call could not connect.",
                            color = Color(0xFFFF9AA6),
                            fontSize = 10.sp,
                            maxLines = 2,
                            modifier = Modifier.weight(1f),
                        )
                        TextButton(onClick = onRetry) {
                            Text("Retry", color = Color(0xFFAAB4FF), fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                        }
                        TextButton(onClick = onEndCall) {
                            Text("Leave", color = Color(0xFFFF9AA6), fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
                AnimatedVisibility(visible = screenSharing) {
                    Box(
                        Modifier.fillMaxWidth().padding(bottom = 6.dp),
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
                Box(
                    Modifier
                        .weight(1f)
                        .fillMaxWidth()
                        .padding(horizontal = 10.dp),
                ) {
                    // A plain branch, not AnimatedContent: SurfaceViewRenderer
                    // cannot reliably acquire a surface inside the animated
                    // graphics layer, which left remote screen shares black.
                    if (waitingLong) {
                        AloneStage(
                            title = title,
                            peer = peer,
                            me = me,
                            micEnabled = micEnabled,
                            cameraEnabled = cameraEnabled,
                            localTrack = localTrack,
                            eglContext = eglContext,
                            revision = revision,
                            onTap = { if (!sheetExpanded) dockVisible = !dockVisible },
                        )
                    } else {
                        val screen = remoteTracks.firstOrNull { it.screen }?.takeIf { remoteScreenSharing }
                        val remoteCamera = remoteTracks.firstOrNull { !it.screen }
                        Column(Modifier.fillMaxSize()) {
                            Box(
                                Modifier
                                    .weight(if (screen != null) 1.35f else 1f)
                                    .fillMaxWidth(),
                            ) {
                                // Reuse the remote participant's tile/call-site.
                                // When sharing starts its videoTrack swaps from
                                // camera to screen on the already-attached
                                // renderer, instead of creating a new SurfaceView
                                // that never acquires a surface.
                                ParticipantTile(
                                    name = peer?.displayName ?: title,
                                    avatarUrl = peer?.avatarUrl,
                                    videoTrack = screen?.track ?: remoteCamera?.track,
                                    eglContext = eglContext,
                                    revision = revision,
                                    joined = remoteJoined,
                                    isSelf = false,
                                    micEnabled = true,
                                    onTap = {
                                        if (screen != null) onFullscreenScreen()
                                        else if (!sheetExpanded) dockVisible = !dockVisible
                                    },
                                    modifier = Modifier.fillMaxSize(),
                                )
                                if (screen != null) {
                                    Row(
                                        modifier = Modifier
                                            .align(Alignment.BottomCenter)
                                            .padding(bottom = 12.dp)
                                            .clip(RoundedCornerShape(50))
                                            .background(Color.Black.copy(alpha = 0.42f))
                                            .padding(horizontal = 11.dp, vertical = 5.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Icon(
                                            Icons.Filled.ScreenShare,
                                            contentDescription = null,
                                            tint = DiscordText,
                                            modifier = Modifier.size(13.dp),
                                        )
                                        Spacer(Modifier.width(6.dp))
                                        Text(
                                            "${peer?.displayName ?: title} is sharing",
                                            color = DiscordText,
                                            fontSize = 11.sp,
                                            fontWeight = FontWeight.Medium,
                                        )
                                    }
                                }
                            }
                            Spacer(Modifier.height(9.dp))
                            ParticipantTile(
                                name = me?.displayName ?: "You",
                                avatarUrl = me?.avatarUrl,
                                videoTrack = localTrack.takeIf { cameraEnabled && showMyCamera },
                                eglContext = eglContext,
                                revision = revision,
                                joined = true,
                                isSelf = true,
                                micEnabled = micEnabled,
                                onTap = { if (!sheetExpanded) dockVisible = !dockVisible },
                                modifier = Modifier
                                    .weight(if (screen != null) 0.65f else 1f)
                                    .fillMaxWidth(),
                            )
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
                if (callError != null && callStatus != "reconnecting" && callStatus != "failed") {
                    Text(
                        callError,
                        color = Color(0xFFFF9AA6),
                        fontSize = 10.sp,
                        textAlign = TextAlign.Center,
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 34.dp, vertical = 4.dp),
                    )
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

private val CallBackdrop = Color(0xFF0E0F12)

@Composable
private fun OngoingCallBar(
    model: AppModel,
    initialCenter: Offset?,
    onCenterChanged: (Offset) -> Unit,
    onRestore: () -> Unit,
) {
    val call = model.activeCall ?: return
    val density = LocalDensity.current
    LaunchedEffect(call.id) {
        while (true) {
            delay(4_000)
            model.refreshCallSummary()
        }
    }
    BoxWithConstraints(
        modifier = Modifier.fillMaxSize().imePadding().navigationBarsPadding(),
    ) {
        val clusterW = with(density) { 68.dp.toPx() }
        val clusterH = with(density) { 68.dp.toPx() }
        val maxW = with(density) { maxWidth.toPx() }
        val maxH = with(density) { maxHeight.toPx() }
        val marginX = with(density) { 14.dp.toPx() }
        val topLimit = with(density) { 74.dp.toPx() } + clusterH / 2
        val bottomLimit = maxH - with(density) { 176.dp.toPx() } - clusterH / 2
        val defaultCenter = Offset(
            x = maxW - marginX - clusterW / 2,
            y = bottomLimit.coerceAtLeast(topLimit),
        )
        fun clamp(value: Offset): Offset = Offset(
            x = value.x.coerceIn(marginX + clusterW / 2, (maxW - marginX - clusterW / 2).coerceAtLeast(marginX + clusterW / 2)),
            y = value.y.coerceIn(topLimit, bottomLimit.coerceAtLeast(topLimit)),
        )
        var center by remember(call.id) { mutableStateOf(clamp(initialCenter ?: defaultCenter)) }
        var dragging by remember { mutableStateOf(false) }
        var dragDistance by remember { mutableStateOf(0f) }
        LaunchedEffect(maxW, maxH) {
            center = clamp(center)
            onCenterChanged(center)
        }
        val rendered by animateOffsetAsState(
            targetValue = center,
            animationSpec = if (dragging) snap() else spring(dampingRatio = 0.82f, stiffness = 420f),
            label = "floating-call-position",
        )
        Box(
            modifier = Modifier
                .offset {
                    IntOffset(
                        (rendered.x - clusterW / 2).roundToInt(),
                        (rendered.y - clusterH / 2).roundToInt(),
                    )
                }
                .width(68.dp)
                .height(68.dp),
            contentAlignment = Alignment.Center,
        ) {
            Box(
                modifier = Modifier
                    .size(58.dp)
                    .clickable(onClick = onRestore)
                    .pointerInput(call.id) {
                        detectDragGestures(
                            onDragStart = {
                                dragging = true
                                dragDistance = 0f
                                center = clamp(center)
                            },
                            onDrag = { change, amount ->
                                change.consume()
                                dragDistance += amount.getDistance()
                                center = clamp(center + amount)
                            },
                            onDragEnd = {
                                dragging = false
                                val targetX = if (center.x < maxW / 2) {
                                    marginX + clusterW / 2
                                } else {
                                    maxW - marginX - clusterW / 2
                                }
                                center = clamp(Offset(targetX, center.y))
                                onCenterChanged(center)
                            },
                            onDragCancel = {
                                dragging = false
                            },
                        )
                    },
            ) {
                val pulseTransition = rememberInfiniteTransition(label = "floating-call-pulse")
                val pulse by pulseTransition.animateFloat(
                    initialValue = 0.98f,
                    targetValue = 1.10f,
                    animationSpec = infiniteRepeatable(
                        animation = tween(1600, easing = FastOutSlowInEasing),
                        repeatMode = RepeatMode.Reverse,
                    ),
                    label = "floating-call-pulse-scale",
                )
                val pulseAlpha by pulseTransition.animateFloat(
                    initialValue = 0.50f,
                    targetValue = 0.12f,
                    animationSpec = infiniteRepeatable(
                        animation = tween(1600, easing = FastOutSlowInEasing),
                        repeatMode = RepeatMode.Reverse,
                    ),
                    label = "floating-call-pulse-alpha",
                )
                Box(
                    modifier = Modifier
                        .align(Alignment.Center)
                        .size(58.dp)
                        .scale(pulse)
                        .border(2.dp, DiscordGreen.copy(alpha = pulseAlpha), CircleShape),
                )
                Avatar(
                    name = model.currentUser?.displayName ?: "You",
                    url = model.currentUser?.avatarUrl,
                    size = 54.dp,
                    modifier = Modifier
                        .align(Alignment.Center)
                        .border(2.5.dp, DiscordGreen, CircleShape),
                )
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .size(18.dp)
                        .clip(CircleShape)
                        .background(
                            if (model.callStatus == "reconnecting") Color(0xFFE0A340) else DiscordGreen,
                        )
                        .border(1.5.dp, Color(0xFF17181C), CircleShape),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        if (model.callStatus == "reconnecting") Icons.Filled.Refresh else Icons.Filled.Call,
                        contentDescription = null,
                        tint = Color.White,
                        modifier = Modifier.size(9.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun CallTopBar(
    title: String,
    peer: User?,
    me: User?,
    status: String,
    connected: Boolean,
    elapsedSeconds: Long,
    participantCount: Int,
    speakerOn: Boolean,
    onToggleSpeaker: () -> Unit,
    onParticipants: () -> Unit,
    onChat: () -> Unit,
    onMinimize: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        CallRoundButton(
            icon = Icons.Filled.KeyboardArrowDown,
            label = "Hide call controls",
            onClick = onMinimize,
        )
        Row(
            modifier = Modifier
                .clip(CircleShape)
                .background(Color.White.copy(alpha = 0.075f))
                .semantics { contentDescription = "Participants" }
                .clickable(onClick = onParticipants)
                .padding(horizontal = 6.dp, vertical = 5.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.width(38.dp), contentAlignment = Alignment.CenterStart) {
                Avatar(
                    peer?.displayName ?: title,
                    peer?.avatarUrl,
                    22.dp,
                    modifier = Modifier.border(1.5.dp, if (connected) DiscordGreen else Color.Transparent, CircleShape),
                )
                Avatar(
                    me?.displayName ?: "You",
                    me?.avatarUrl,
                    22.dp,
                    modifier = Modifier.offset(x = 11.dp).border(1.5.dp, DiscordGreen, CircleShape),
                )
            }
            Spacer(Modifier.width(6.dp))
            Text(
                if (participantCount > 1) "$participantCount" else title,
                color = DiscordText,
                fontSize = 14.sp,
                fontWeight = FontWeight.SemiBold,
            )
            Spacer(Modifier.width(3.dp))
            Icon(
                Icons.Filled.ChevronRight,
                contentDescription = null,
                tint = DiscordMuted,
                modifier = Modifier.size(15.dp),
            )
            if (connected && elapsedSeconds > 0) {
                Text(
                    "  ${formatCallDuration(elapsedSeconds)}",
                    color = DiscordMuted,
                    fontSize = 10.sp,
                )
            }
        }
        Spacer(Modifier.weight(1f))
        CallRoundButton(
            icon = Icons.Filled.VolumeUp,
            label = if (speakerOn) "Switch to earpiece" else "Switch to speaker",
            active = false,
            onClick = onToggleSpeaker,
        )
        CallRoundButton(
            icon = Icons.Outlined.ChatBubbleOutline,
            label = "Open call chat",
            onClick = onChat,
        )
    }
}

@Composable
private fun CallRoundButton(
    icon: ImageVector,
    label: String,
    active: Boolean = false,
    onClick: () -> Unit,
) {
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    val scale by animateFloatAsState(if (pressed) 0.9f else 1f, label = "call-header-press")
    val bg by animateColorAsState(
        if (active) Color.White else Color.White.copy(alpha = 0.075f),
        animationSpec = tween(150),
        label = "call-header-colour",
    )
    Box(
        modifier = Modifier
            .size(38.dp)
            .scale(scale)
            .clip(CircleShape)
            .background(bg)
            .clickable(interactionSource = source, indication = null, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            icon,
            contentDescription = label,
            tint = if (active) Color(0xFF0E0F12) else DiscordText,
            modifier = Modifier.size(21.dp),
        )
    }
}

@Composable
private fun ParticipantTile(
    name: String,
    avatarUrl: String?,
    videoTrack: VideoTrack?,
    eglContext: EglBase.Context?,
    revision: Int,
    joined: Boolean,
    isSelf: Boolean,
    micEnabled: Boolean,
    subtitle: String? = null,
    onTap: () -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val hue = VeilFormat.hue(name)
    val background = if (isSelf || joined) {
        Color.hsv(hue, 0.30f, 0.52f)
    } else {
        Color.hsv(hue, 0.10f, 0.30f)
    }
    val deep = if (isSelf || joined) Color.hsv(hue, 0.34f, 0.33f) else Color.hsv(hue, 0.08f, 0.20f)
    VeilLog.d(
        "tile.compose",
        "name" to name, "self" to isSelf, "track" to videoTrack?.id(),
        "egl" to (eglContext != null), "video" to (videoTrack != null),
    )
    Box(
        modifier = modifier
            .clip(RoundedCornerShape(18.dp))
            .background(Brush.verticalGradient(listOf(background, deep))),
    ) {
        if (videoTrack != null) {
            CallVideo(videoTrack, eglContext, revision, Modifier.fillMaxSize(), mirror = isSelf)
        } else {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                val avatarScale by animateFloatAsState(
                    targetValue = if (isSelf || joined) 1f else 0.94f,
                    animationSpec = spring(dampingRatio = 0.72f, stiffness = 360f),
                    label = "participant-avatar-scale",
                )
                if (!isSelf && !joined) {
                    PulsingRing(Modifier.size(128.dp))
                }
                Avatar(
                    name = name,
                    url = avatarUrl,
                    size = 104.dp,
                    grayscale = !isSelf && !joined,
                    modifier = Modifier.scale(avatarScale),
                )
            }
        }
        // Transparent tap target above video surfaces.
        Box(
            Modifier
                .matchParentSize()
                .clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                    onClick = onTap,
                ),
        )
        Row(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(bottom = 14.dp)
                .clip(RoundedCornerShape(50))
                .background(Color.Black.copy(alpha = 0.36f))
                .padding(horizontal = 12.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (!micEnabled) {
                Icon(
                    Icons.Filled.MicOff,
                    contentDescription = "Muted",
                    tint = Color(0xFFFF7A85),
                    modifier = Modifier.size(13.dp),
                )
                Spacer(Modifier.width(6.dp))
            }
            Text(
                name,
                color = Color(0xFFEDEEF0),
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (subtitle != null) {
                Spacer(Modifier.width(6.dp))
                Text(
                    subtitle,
                    color = DiscordMuted,
                    fontSize = 10.sp,
                    maxLines = 1,
                )
            }
        }
    }
}

@Composable
private fun PulsingRing(modifier: Modifier = Modifier) {
    val transition = rememberInfiniteTransition(label = "call-ring")
    val pulse by transition.animateFloat(
        initialValue = 0.90f,
        targetValue = 1.14f,
        animationSpec = infiniteRepeatable(
            animation = tween(1500, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse,
        ),
        label = "call-ring-pulse",
    )
    val alpha by transition.animateFloat(
        initialValue = 0.38f,
        targetValue = 0.05f,
        animationSpec = infiniteRepeatable(
            animation = tween(1500, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse,
        ),
        label = "call-ring-alpha",
    )
    val pulse2 by transition.animateFloat(
        initialValue = 0.72f,
        targetValue = 0.98f,
        animationSpec = infiniteRepeatable(
            animation = tween(1800, delayMillis = 420, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse,
        ),
        label = "call-ring-pulse-outer",
    )
    val alpha2 by transition.animateFloat(
        initialValue = 0.20f,
        targetValue = 0.02f,
        animationSpec = infiniteRepeatable(
            animation = tween(1800, delayMillis = 420, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse,
        ),
        label = "call-ring-alpha-outer",
    )
    Box(modifier, contentAlignment = Alignment.Center) {
        Box(
            Modifier
                .fillMaxSize()
                .scale(pulse2)
                .border(1.5.dp, DiscordGreen.copy(alpha = alpha2), CircleShape),
        )
        Box(
            Modifier
                .fillMaxSize()
                .scale(pulse)
                .border(2.dp, Color.White.copy(alpha = alpha), CircleShape),
        )
    }
}

@Composable
private fun AloneStage(
    title: String,
    peer: User?,
    me: User?,
    micEnabled: Boolean,
    cameraEnabled: Boolean,
    localTrack: VideoTrack?,
    eglContext: EglBase.Context?,
    revision: Int,
    onTap: () -> Unit,
) {
    Column(Modifier.fillMaxSize()) {
        ParticipantTile(
            name = me?.displayName ?: "You",
            avatarUrl = me?.avatarUrl,
            videoTrack = localTrack.takeIf { cameraEnabled },
            eglContext = eglContext,
            revision = revision,
            joined = true,
            isSelf = true,
            micEnabled = micEnabled,
            onTap = onTap,
            modifier = Modifier.fillMaxWidth().weight(1.34f),
        )
        Spacer(Modifier.weight(0.4f))
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.Center,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Avatar(me?.displayName ?: "You", me?.avatarUrl, 72.dp)
            Spacer(Modifier.width(22.dp))
            Avatar(peer?.displayName ?: title, peer?.avatarUrl, 72.dp, grayscale = true)
        }
        Spacer(Modifier.height(24.dp))
        Text(
            "You're alone in this call.",
            color = DiscordText,
            fontSize = 16.sp,
            fontWeight = FontWeight.SemiBold,
            modifier = Modifier.fillMaxWidth(),
            textAlign = TextAlign.Center,
        )
        Text(
            "${peer?.displayName ?: title} can still join anytime while you are here.",
            color = DiscordMuted,
            fontSize = 12.sp,
            modifier = Modifier.fillMaxWidth().padding(top = 5.dp),
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.weight(0.7f))
    }
}

@Composable
private fun CallDock(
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
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 9.dp, vertical = 9.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        DockButton(
            icon = if (cameraEnabled) Icons.Filled.Videocam else Icons.Filled.VideocamOff,
            label = if (cameraEnabled) "Turn camera off" else "Turn camera on",
            onClick = onToggleCamera,
        )
        DockButton(
            icon = if (micEnabled) Icons.Filled.Mic else Icons.Filled.MicOff,
            label = if (micEnabled) "Mute microphone" else "Unmute microphone",
            danger = !micEnabled,
            onClick = onToggleMic,
        )
        DockButton(
            icon = if (screenSharing) Icons.Filled.StopScreenShare else Icons.Filled.ScreenShare,
            label = if (screenSharing) "Stop sharing screen" else "Share your screen",
            active = screenSharing,
            onClick = onToggleScreenShare,
        )
        DockButton(
            icon = Icons.Filled.VolumeUp,
            label = if (speakerOn) "Switch to earpiece" else "Switch to speaker",
            active = deafened,
            onClick = onToggleSpeaker,
        )
        DockButton(
            icon = Icons.Filled.CallEnd,
            label = "End call",
            filled = true,
            onClick = onEndCall,
        )
    }
}

@Composable
private fun DockButton(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    active: Boolean = false,
    danger: Boolean = false,
    filled: Boolean = false,
) {
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    val scale by animateFloatAsState(if (pressed) 0.88f else 1f, label = "dock-press")
    val background by animateColorAsState(
        when {
            filled -> DiscordRed
            danger -> DiscordRed.copy(alpha = 0.18f)
            active -> DiscordBlurple.copy(alpha = 0.22f)
            else -> Color.Transparent
        },
        animationSpec = tween(140),
        label = "dock-background",
    )
    val tint = when {
        filled -> Color.White
        danger -> Color(0xFFFF6B75)
        active -> Color(0xFFAAB4FF)
        else -> DiscordText
    }
    Box(
        modifier = Modifier
            .size(52.dp)
            .scale(scale)
            .clip(RoundedCornerShape(16.dp))
            .background(background)
            .clickable(interactionSource = source, indication = null, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, contentDescription = label, tint = tint, modifier = Modifier.size(25.dp))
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
private fun SheetActionRow(
    label: String,
    icon: ImageVector,
    onClick: () -> Unit,
    description: String? = null,
    chevron: Boolean = false,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = if (description == null) 50.dp else 62.dp)
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, tint = DiscordText, modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f)) {
            Text(label, color = DiscordText, fontSize = 15.sp, fontWeight = FontWeight.Medium)
            if (description != null) {
                Text(
                    description,
                    color = DiscordMuted,
                    fontSize = 12.sp,
                    modifier = Modifier.padding(top = 1.dp),
                )
            }
        }
        if (chevron) {
            Icon(
                Icons.Filled.ChevronRight,
                contentDescription = null,
                tint = DiscordMuted,
                modifier = Modifier.size(20.dp),
            )
        }
    }
}

@Composable
private fun SheetToggleRow(
    label: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    icon: ImageVector? = null,
    description: String? = null,
    indented: Boolean = false,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = if (description == null) 50.dp else 64.dp)
            .clickable { onCheckedChange(!checked) }
            .padding(horizontal = 14.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            Icon(icon, contentDescription = null, tint = DiscordText, modifier = Modifier.size(20.dp))
        } else if (indented) {
            Spacer(Modifier.width(20.dp))
        }
        if (icon != null || indented) Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f)) {
            Text(label, color = DiscordText, fontSize = 15.sp, fontWeight = FontWeight.Medium)
            if (description != null) {
                Text(
                    description,
                    color = DiscordMuted,
                    fontSize = 12.sp,
                    modifier = Modifier.padding(top = 1.dp),
                )
            }
        }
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
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = Color(0xFF1E1F22),
        contentColor = DiscordText,
        dragHandle = {
            BottomSheetDefaults.DragHandle(
                modifier = Modifier.padding(vertical = 10.dp),
                width = 34.dp,
                height = 4.dp,
                color = Color.White.copy(alpha = 0.38f),
            )
        },
    ) {
        VoiceSettingsPage(
            audio = audio,
            scrollToProcessing = initialPage > 0,
            previewVolume = null,
        )
    }
}

@Composable
private fun VoiceSettingsPage(
    audio: CallAudioState,
    scrollToProcessing: Boolean = false,
    previewVolume: Float? = null,
) {
    val context = LocalContext.current
    val audioManager = remember { context.getSystemService(AudioManager::class.java) }
    val maxVolume = remember { audioManager?.getStreamMaxVolume(AudioManager.STREAM_VOICE_CALL)?.coerceAtLeast(1) ?: 1 }
    var volume by remember {
        mutableFloatStateOf(
            previewVolume ?: (((audioManager?.getStreamVolume(AudioManager.STREAM_VOICE_CALL) ?: 1).toFloat() / maxVolume).coerceIn(0f, 1f)),
        )
    }
    var autoSensitivity by remember { mutableStateOf(true) }
    val scroll = rememberScrollState()

    LaunchedEffect(Unit) {
        if (scrollToProcessing) {
            delay(80)
            scroll.animateScrollTo(scroll.maxValue)
        }
    }

    Column(
        Modifier
            .fillMaxWidth()
            .fillMaxHeight(0.93f)
            .verticalScroll(scroll)
            .navigationBarsPadding()
            .padding(horizontal = 16.dp)
            .padding(bottom = 30.dp),
    ) {
        SettingsSectionLabel("Input")
        SettingsCard {
            SettingsValueRow("Input Mode", "Voice Activity")
            SettingsDivider()
            SettingsToggleRow("Auto Sensitivity", autoSensitivity) { autoSensitivity = it }
            SettingsDivider()
            Column(Modifier.padding(horizontal = 14.dp, vertical = 10.dp)) {
                Text("Sensitivity", color = DiscordText, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Filled.Mic, contentDescription = null, tint = DiscordMuted, modifier = Modifier.size(19.dp))
                    Spacer(Modifier.width(12.dp))
                    Box(Modifier.weight(1f)) {
                        DiscordSlider(
                            value = audio.sensitivity,
                            onChange = { audio.sensitivity = it },
                            colors = listOf(DiscordBlurple, DiscordBlurple),
                        )
                    }
                }
                Text(
                    "Speak to test your mic sensitivity. If the meter is filled, Veil is transmitting your voice.",
                    color = DiscordMuted,
                    fontSize = 12.sp,
                    lineHeight = 16.sp,
                    modifier = Modifier.padding(top = 4.dp),
                )
            }
        }

        Spacer(Modifier.height(16.dp))
        SettingsSectionLabel("Output")
        SettingsCard {
            Column(Modifier.padding(horizontal = 14.dp, vertical = 10.dp)) {
                Text("Volume", color = DiscordText, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Filled.VolumeUp, contentDescription = "Quiet", tint = DiscordMuted, modifier = Modifier.size(19.dp))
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
                    Icon(Icons.Filled.VolumeUp, contentDescription = "Loud", tint = DiscordMuted, modifier = Modifier.size(19.dp))
                }
            }
        }
        Text(
            "Need help? Check out our troubleshooting guide.",
            color = DiscordMuted,
            fontSize = 12.sp,
            modifier = Modifier.padding(top = 10.dp, bottom = 6.dp),
        )

        SettingsSectionLabel("Soundboard")
        SettingsCard {
            Column(Modifier.padding(horizontal = 14.dp, vertical = 10.dp)) {
                Text("Soundboard Volume", color = DiscordText, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Filled.VolumeUp, contentDescription = "Quiet", tint = DiscordMuted, modifier = Modifier.size(19.dp))
                    Spacer(Modifier.width(12.dp))
                    Box(Modifier.weight(1f)) {
                        DiscordSlider(
                            value = audio.soundboardVolume,
                            onChange = { audio.soundboardVolume = it },
                            colors = listOf(DiscordBlurple, DiscordBlurple),
                        )
                    }
                    Spacer(Modifier.width(12.dp))
                    Icon(Icons.Filled.VolumeUp, contentDescription = "Loud", tint = DiscordMuted, modifier = Modifier.size(19.dp))
                }
                Text(
                    "Control how loud sounds are for you personally. Learn more about Soundboard volume.",
                    color = DiscordMuted,
                    fontSize = 12.sp,
                    lineHeight = 16.sp,
                    modifier = Modifier.padding(top = 4.dp),
                )
            }
        }

        SettingsSectionLabel("Voice Processing")
        SettingsCard {
            SettingsToggleRow("Echo Cancellation", audio.echoCancellation) { audio.echoCancellation = it }
        }

        SettingsSectionLabel("Noise Suppression")
        SettingsCard {
            NoiseModeRow("Krisp", "krisp", audio)
            SettingsDivider()
            NoiseModeRow("Standard", "standard", audio)
            SettingsDivider()
            NoiseModeRow("None", "none", audio)
        }
        Text(
            "A non-standard iOS microphone mode is active. If you prefer to use one of Discord's noise suppression options, select the standard microphone mode in your system settings.",
            color = DiscordMuted,
            fontSize = 11.sp,
            lineHeight = 15.sp,
            modifier = Modifier.padding(top = 8.dp),
        )
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(top = 6.dp, bottom = 4.dp)) {
            Text("krisp", color = Color(0xFF8B5CF6), fontSize = 30.sp, fontWeight = FontWeight.Bold, letterSpacing = (-1).sp)
            Spacer(Modifier.weight(1f))
            Text("Learn More", color = Color(0xFF00A8FC), fontSize = 13.sp)
        }

        SettingsCard {
            SettingsToggleRow(
                "Automatic Gain Control",
                audio.autoGain,
                description = "Automatically adjust microphone volume to keep it clear and consistent.",
            ) { audio.autoGain = it }
            SettingsDivider()
            SettingsToggleRow(
                "Advanced Voice Activity",
                audio.advancedVoiceActivity,
                description = "Turning this off may help if your voice is not being detected by the automatic input sensitivity.",
            ) { audio.advancedVoiceActivity = it }
        }
        Spacer(Modifier.height(10.dp))
    }
}

@Composable
private fun NoiseModeRow(label: String, value: String, audio: CallAudioState) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 50.dp)
            .clickable { audio.noiseMode = value }
            .padding(horizontal = 14.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, color = DiscordText, fontSize = 15.sp, modifier = Modifier.weight(1f))
        RadioCircle(selected = audio.noiseMode == value)
    }
}

@Composable
private fun RadioCircle(selected: Boolean) {
    val color by animateColorAsState(
        if (selected) DiscordBlurple else Color(0xFF5C5F66),
        animationSpec = tween(150),
        label = "radio-colour",
    )
    Box(
        Modifier
            .size(22.dp)
            .clip(CircleShape)
            .border(1.5.dp, color, CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        if (selected) {
            Box(Modifier.size(11.dp).clip(CircleShape).background(color))
        }
    }
}

@Composable
private fun SettingsCard(content: @Composable () -> Unit) {
    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(DiscordCard),
    ) { content() }
}

@Composable
private fun SettingsDivider() {
    HorizontalDivider(
        color = Color.White.copy(alpha = 0.045f),
        thickness = 1.dp,
        modifier = Modifier.padding(horizontal = 14.dp),
    )
}

@Composable
private fun SettingsSectionLabel(text: String) {
    Text(
        text,
        color = DiscordMuted,
        fontSize = 13.sp,
        fontWeight = FontWeight.Medium,
        modifier = Modifier.padding(top = 14.dp, bottom = 7.dp),
    )
}

@Composable
private fun SettingsValueRow(label: String, value: String) {
    Row(
        modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp).padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, color = DiscordText, fontSize = 15.sp, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1f))
        Text(value, color = DiscordMuted, fontSize = 15.sp)
    }
}

@Composable
private fun SettingsActionRow(label: String, icon: ImageVector, onClick: () -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp).clickable(onClick = onClick).padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, tint = DiscordText, modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(12.dp))
        Text(label, color = DiscordText, fontSize = 15.sp, modifier = Modifier.weight(1f))
        Icon(Icons.Filled.ChevronRight, contentDescription = null, tint = DiscordMuted, modifier = Modifier.size(20.dp))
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
            .heightIn(min = if (description == null) 50.dp else 66.dp)
            .clickable { onCheckedChange(!checked) }
            .padding(horizontal = 14.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(label, color = DiscordText, fontSize = 15.sp, fontWeight = FontWeight.Medium)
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
    Box(Modifier.fillMaxWidth().height(40.dp), contentAlignment = Alignment.Center) {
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
                        .size(24.dp)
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
fun CallDemoScreen(
    expanded: Boolean = false,
    voicePage: Int = 0,
    connected: Boolean = false,
    elapsedSeconds: Long = 2,
    remoteJoined: Boolean = false,
) {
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
        callStatus = if (connected) "connected" else "ringing",
        peer = peer,
        me = me,
        elapsedSeconds = elapsedSeconds,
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
        remoteJoined = remoteJoined,
        remoteState = if (connected && !remoteJoined) "invited" else null,
        participantCount = 2,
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
            .background(Color(0xFF1E1F22))
            .statusBarsPadding(),
    ) {
        Column(Modifier.fillMaxSize()) {
            BottomSheetDefaults.DragHandle(
                modifier = Modifier
                    .align(Alignment.CenterHorizontally)
                    .padding(vertical = 10.dp),
                width = 34.dp,
                height = 4.dp,
                color = Color.White.copy(alpha = 0.38f),
            )
            VoiceSettingsPage(
                audio = audio,
                scrollToProcessing = page == 2,
                previewVolume = 0.65f,
            )
        }
    }
}

/**
 * Inline TextureView renderer for call video.
 *
 * SurfaceViewRenderer is a separate window. Inside the Compose call sheet it
 * is clipped, scaled by the entrance animation and redrawn by the one-second
 * call timer; on several devices that combination freezes the preview after
 * the first frame and leaves a late screen-share track with "No surface".
 * TextureView is an ordinary view, so clipping and animation cannot detach its
 * surface. It also makes the late camera -> screen track swap safe.
 */
private class CallVideoRenderer(
    context: Context,
    private val eglContext: EglBase.Context,
    mirror: Boolean,
) : TextureView(context), TextureView.SurfaceTextureListener {
    private var renderer: EglRenderer? = null
    private var track: VideoTrack? = null
    private var surfaceReady = false
    private var mirrored = mirror

    init {
        surfaceTextureListener = this
    }

    fun setTrack(value: VideoTrack?) {
        if (track === value) return
        val sink = renderer
        if (sink != null) track?.let { runCatching { it.removeSink(sink) } }
        track = value
        if (surfaceReady && sink != null) {
            value?.let { runCatching { it.addSink(sink) } }
        }
    }

    fun setMirror(value: Boolean) {
        if (mirrored == value) return
        mirrored = value
        renderer?.let { runCatching { it.setMirror(value) } }
    }

    override fun onSurfaceTextureAvailable(surface: SurfaceTexture, width: Int, height: Int) {
        VeilLog.d("renderer.surface.available", "w" to width, "h" to height, "track" to track?.id())
        val created = EglRenderer("VeilCallVideo")
        runCatching {
            created.init(eglContext, EglBase.CONFIG_PLAIN, GlRectDrawer())
            created.setMirror(mirrored)
            created.setLayoutAspectRatio(width.toFloat() / height.coerceAtLeast(1))
            created.createEglSurface(surface)
        }.onFailure {
            runCatching { created.release() }
            return
        }
        renderer = created
        surfaceReady = true
        VeilLog.d("renderer.surface.ready", "track" to track?.id())
        track?.let { runCatching { it.addSink(created) } }
    }

    override fun onSurfaceTextureSizeChanged(surface: SurfaceTexture, width: Int, height: Int) {
        renderer?.let {
            runCatching { it.setLayoutAspectRatio(width.toFloat() / height.coerceAtLeast(1)) }
        }
    }

    override fun onSurfaceTextureDestroyed(surface: SurfaceTexture): Boolean {
        VeilLog.d("renderer.surface.destroyed", "track" to track?.id())
        val sink = renderer
        if (sink != null) track?.let { runCatching { it.removeSink(sink) } }
        surfaceReady = false
        renderer = null
        sink?.let { runCatching { it.release() } }
        return true
    }

    override fun onSurfaceTextureUpdated(surface: SurfaceTexture) = Unit

    fun release() {
        val sink = renderer
        if (sink != null) track?.let { runCatching { it.removeSink(sink) } }
        track = null
        surfaceReady = false
        renderer = null
        sink?.let { runCatching { it.release() } }
    }
}

@Composable
fun CallVideo(
    track: VideoTrack?,
    eglContext: EglBase.Context?,
    revision: Int,
    modifier: Modifier = Modifier,
    mirror: Boolean = false,
) {
    val context = LocalContext.current
    // EglBase.Context is a new Java wrapper object on every getter call, so
    // remember(eglContext) recreated the renderer on every timer tick. The
    // native pointer is stable for the lifetime of the EGL context.
    val eglKey = eglContext?.nativeEglContext ?: 0L
    val renderer = remember(eglKey) {
        eglContext?.let { ctx ->
            runCatching { CallVideoRenderer(context, ctx, mirror) }.getOrNull()?.also {
                VeilLog.d("renderer.create", "egl" to eglKey, "track" to track?.id())
            }
        }
    }
    if (renderer == null) {
        Box(modifier.background(VeilPanel))
        return
    }
    // The surface and the track have independent lifecycles. Never release
    // the renderer on a track change; only detach the old sink.
    SideEffect {
        renderer.setMirror(mirror)
        renderer.setTrack(track)
    }
    DisposableEffect(renderer) {
        onDispose { renderer.release() }
    }
    key(renderer) {
        AndroidView(factory = { renderer }, modifier = modifier)
    }
}


@Composable
private fun IncomingCallDialog(model: AppModel, call: app.veil.mobile.core.Call, onAccept: () -> Unit) {
    val peer = model.conversations.firstOrNull { it.id == call.conversationId }?.peer(model.me)
    var visible by remember(call.id) { mutableStateOf(false) }
    LaunchedEffect(call.id) { visible = true }
    BackHandler { model.declineCall() }
    AnimatedVisibility(
        visible = visible,
        enter = fadeIn(tween(220)) + scaleIn(initialScale = 0.94f),
        exit = fadeOut(tween(160)) + scaleOut(targetScale = 0.96f),
    ) {
        Box(
            Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.66f)),
            contentAlignment = Alignment.Center,
        ) {
            Column(
                modifier = Modifier
                    .width(340.dp)
                    .clip(RoundedCornerShape(26.dp))
                    .background(
                        Brush.linearGradient(
                            listOf(Color(0xFF2B2D31), Color(0xFF202225)),
                        ),
                    )
                    .border(1.dp, Color.White.copy(alpha = 0.08f), RoundedCornerShape(26.dp))
                    .padding(horizontal = 24.dp, vertical = 26.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Box(contentAlignment = Alignment.Center) {
                    IncomingPulse(Modifier.size(168.dp))
                    Avatar(
                        peer?.displayName ?: "Someone",
                        peer?.avatarUrl,
                        92.dp,
                        modifier = Modifier.border(1.dp, Color.White.copy(alpha = 0.16f), CircleShape),
                    )
                }
                Text(
                    "Incoming ${if (call.mode == "video") "video" else "voice"} call",
                    color = VeilText,
                    fontSize = 19.sp,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.padding(top = 16.dp),
                )
                Text(peer?.displayName ?: "A private caller", color = VeilMuted, fontSize = 13.sp)
                Text(
                    "Encrypted in transit. Nothing is recorded.",
                    color = VeilMuted.copy(alpha = 0.85f),
                    fontSize = 10.sp,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.padding(top = 4.dp),
                )
                Row(
                    modifier = Modifier.fillMaxWidth().padding(top = 24.dp),
                    horizontalArrangement = Arrangement.SpaceEvenly,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IncomingAction(
                        label = "Decline",
                        icon = Icons.Filled.CallEnd,
                        color = Color(0xFFFF5261),
                        onClick = { model.declineCall() },
                    )
                    IncomingAction(
                        label = "Answer",
                        icon = Icons.Outlined.Call,
                        color = VeilMint,
                        onClick = onAccept,
                    )
                }
            }
        }
    }
}

@Composable
private fun IncomingAction(
    label: String,
    icon: ImageVector,
    color: Color,
    onClick: () -> Unit,
) {
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    val scale by animateFloatAsState(if (pressed) 0.9f else 1f, spring(dampingRatio = 0.7f), label = "incoming-action")
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Box(
            modifier = Modifier
                .size(62.dp)
                .scale(scale)
                .clip(CircleShape)
                .background(color)
                .clickable(interactionSource = source, indication = null, onClick = onClick),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, contentDescription = label, tint = Color.White, modifier = Modifier.size(26.dp))
        }
        Text(label, color = VeilMuted, fontSize = 10.sp, fontWeight = FontWeight.Medium, modifier = Modifier.padding(top = 5.dp))
    }
}

@Composable
private fun IncomingPulse(modifier: Modifier = Modifier) {
    val transition = rememberInfiniteTransition(label = "incoming-pulse")
    val progress by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(1800, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Restart,
        ),
        label = "incoming-pulse-progress",
    )
    Box(modifier, contentAlignment = Alignment.Center) {
        Box(
            Modifier
                .fillMaxSize()
                .scale(0.58f + 0.5f * progress)
                .border(2.dp, VeilMint.copy(alpha = 0.30f * (1f - progress)), CircleShape),
        )
        Box(
            Modifier
                .fillMaxSize()
                .scale(0.58f + 0.5f * ((progress + 0.5f) % 1f))
                .border(1.5.dp, VeilMint.copy(alpha = 0.20f * (1f - progress)), CircleShape),
        )
    }
}
