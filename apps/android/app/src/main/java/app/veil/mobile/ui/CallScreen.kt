package app.veil.mobile.ui

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.projection.MediaProjectionManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CallEnd
import androidx.compose.material.icons.filled.Cameraswitch
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.MicOff
import androidx.compose.material.icons.filled.VolumeOff
import androidx.compose.material.icons.filled.VolumeUp
import androidx.compose.material.icons.filled.ScreenShare
import androidx.compose.material.icons.filled.StopScreenShare
import androidx.compose.material.icons.filled.Videocam
import androidx.compose.material.icons.filled.VideocamOff
import androidx.compose.material.icons.outlined.Call
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Icon
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import app.veil.mobile.data.AppModel
import app.veil.mobile.ui.theme.VeilBackdrop
import app.veil.mobile.ui.theme.VeilBorder
import app.veil.mobile.ui.theme.VeilMint
import app.veil.mobile.ui.theme.VeilMuted
import app.veil.mobile.ui.theme.VeilPanel
import app.veil.mobile.ui.theme.VeilText
import app.veil.mobile.ui.theme.VeilViolet
import livekit.org.webrtc.EglBase
import livekit.org.webrtc.SurfaceViewRenderer
import livekit.org.webrtc.VideoTrack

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
    var deafened by remember { mutableStateOf(false) }
    var noiseSuppression by remember { mutableStateOf(true) }
    var showNonVideo by remember { mutableStateOf(true) }
    var showMyCamera by remember { mutableStateOf(true) }
    var showCallMenu by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding()) {
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            VeilLogo(30.dp)
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(title, color = VeilText, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                Text(
                    when (model.callStatus) {
                        "starting" -> "Starting secure call…"
                        "connecting" -> "Connecting…"
                        "reconnecting" -> "Reconnecting…"
                        "disconnected" -> "Call ended"
                        "failed" -> "Call could not connect"
                        "ending" -> "Ending…"
                        "connected" -> if (call?.mode == "video") "Video call · Veil" else "Voice call · Veil"
                        else -> "Secure call"
                    },
                    color = if (connected) VeilMint else VeilMuted,
                    fontSize = 10.sp,
                )
            }
            Row(
                modifier = Modifier.clip(CircleShape).background(VeilPanel).padding(horizontal = 9.dp, vertical = 5.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(Modifier.size(6.dp).clip(CircleShape).background(if (connected) VeilMint else VeilMuted))
                Spacer(Modifier.width(5.dp))
                Text(if (connected) "LIVE" else "WAIT", color = VeilMuted, fontSize = 8.sp, fontWeight = FontWeight.SemiBold)
            }
        }

        Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
            if (tracks.isEmpty()) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Avatar(title, peer?.avatarUrl, 92.dp)
                    Spacer(Modifier.height(18.dp))
                    Text(if (connected) "Connected" else "Joining the room", color = VeilText, fontSize = 22.sp, fontWeight = FontWeight.SemiBold)
                    Text(
                        if (call?.mode == "video") "Camera is off or waiting for video" else "Voice is encrypted in transit",
                        color = VeilMuted, fontSize = 11.sp, modifier = Modifier.padding(top = 6.dp),
                    )
                    if (model.callError != null) {
                        Text(model.callError!!, color = Color(0xFFFF9AA6), fontSize = 10.sp, textAlign = TextAlign.Center, modifier = Modifier.padding(horizontal = 34.dp, vertical = 10.dp))
                    }
                }
            } else {
                val first = tracks.first()
                Box(Modifier.fillMaxSize()) {
                    CallVideo(first.second, model.callEglContext, revision, Modifier.fillMaxSize())
                    Box(
                        modifier = Modifier.align(Alignment.BottomStart).padding(16.dp)
                    ) {
                        Text(first.first, color = VeilText, fontSize = 11.sp, modifier = Modifier.clip(RoundedCornerShape(8.dp)).background(Color.Black.copy(alpha = 0.45f)).padding(horizontal = 9.dp, vertical = 5.dp))
                    }
                }
            }

            if (model.cameraEnabled && showMyCamera) {
                val local = model.localCameraTrack()
                if (local != null) {
                    Box(
                        modifier = Modifier.align(Alignment.TopEnd)
                            .padding(top = 12.dp, end = 12.dp)
                            .size(width = 108.dp, height = 156.dp)
                            .clip(RoundedCornerShape(14.dp))
                            .background(VeilPanel),
                    ) {
                        CallVideo(local, model.callEglContext, revision, Modifier.fillMaxSize(), mirror = true)
                    }
                }
            }
        }

        Column(
            Modifier.fillMaxWidth().background(Color(0xFF2C2327)),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(top = 14.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                CallControl(if (model.micEnabled) Icons.Filled.Mic else Icons.Filled.MicOff, if (model.micEnabled) "Mute" else "Unmute", active = model.micEnabled) { model.toggleMicrophone() }
                CallControl(if (deafened) Icons.Filled.VolumeOff else Icons.Filled.VolumeUp, "Deafen", active = !deafened) { deafened = !deafened }
                CallControl(
                    if (model.cameraEnabled) Icons.Filled.Videocam else Icons.Filled.VideocamOff,
                    if (model.cameraEnabled) "Camera" else "Camera off",
                    active = model.cameraEnabled,
                ) {
                    if (model.cameraEnabled ||
                        ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
                    ) {
                        model.toggleCamera()
                    } else {
                        cameraPermission.launch(Manifest.permission.CAMERA)
                    }
                }
                CallControl(
                    if (model.screenSharing) Icons.Filled.StopScreenShare else Icons.Filled.ScreenShare,
                    "Share",
                    active = model.screenSharing,
                ) {
                    if (model.screenSharing) model.toggleScreenShare(null) else onProjection()
                }
                Spacer(Modifier.weight(1f))
                Box(
                    modifier = Modifier.size(52.dp).clip(CircleShape).background(Color(0xFFFF5E6C)),
                    contentAlignment = Alignment.Center,
                ) {
                    TextButton(onClick = { model.endCall() }) {
                        Icon(Icons.Filled.CallEnd, contentDescription = "End call", tint = Color.White, modifier = Modifier.size(23.dp))
                    }
                }
            }
            Row(
                Modifier.padding(horizontal = 12.dp)
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(Color.White.copy(alpha = 0.06f))
                    .clickable { showCallMenu = true }
                    .padding(horizontal = 14.dp, vertical = 11.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("Call menu", color = VeilText, fontSize = 13.sp, modifier = Modifier.weight(1f))
                Text("‹", color = VeilMuted, fontSize = 18.sp)
            }
            Spacer(Modifier.height(12.dp))
        }
    }
    if (showCallMenu) {
        ModalBottomSheet(
            onDismissRequest = { showCallMenu = false },
            containerColor = Color(0xFF2C2327),
            contentColor = VeilText,
        ) {
            Column(
                Modifier
                    .fillMaxHeight(0.6f)
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp)
                    .padding(bottom = 22.dp),
            ) {
                CallMenuToggle("Deafen", deafened) { deafened = it }
                CallMenuToggle("Noise Suppression", noiseSuppression) { noiseSuppression = it }
                CallMenuToggle("Show Non-Video Participants", showNonVideo) { showNonVideo = it }
                CallMenuToggle("Show My Camera", showMyCamera) { showMyCamera = it }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun CallMenuToggle(title: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, color = VeilText, fontSize = 13.sp, modifier = Modifier.weight(1f))
        Switch(checked = checked, onCheckedChange = onChange,
            colors = SwitchDefaults.colors(checkedTrackColor = VeilViolet))
    }
}

@Composable
private fun CallControl(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, active: Boolean, onClick: () -> Unit) {
    Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.width(52.dp)) {
        Box(
            modifier = Modifier.size(46.dp).clip(CircleShape)
                .background(if (active) VeilPanel else Color(0xFF2A2233))
                .clickable(onClick = onClick),
            contentAlignment = Alignment.Center,
        ) { Icon(icon, contentDescription = label, tint = if (active) VeilText else VeilMuted, modifier = Modifier.size(21.dp)) }
        Text(label, color = VeilMuted, fontSize = 8.sp, modifier = Modifier.padding(top = 5.dp))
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
