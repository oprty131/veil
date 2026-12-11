package app.veil.mobile.data

import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.projection.MediaProjection
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import livekit.org.webrtc.AudioSource
import livekit.org.webrtc.AudioTrack
import livekit.org.webrtc.Camera1Enumerator
import livekit.org.webrtc.Camera2Enumerator
import livekit.org.webrtc.CameraEnumerator
import livekit.org.webrtc.CameraVideoCapturer
import livekit.org.webrtc.DataChannel
import livekit.org.webrtc.DefaultVideoDecoderFactory
import livekit.org.webrtc.DefaultVideoEncoderFactory
import livekit.org.webrtc.EglBase
import livekit.org.webrtc.IceCandidate
import livekit.org.webrtc.MediaConstraints
import livekit.org.webrtc.MediaStream
import livekit.org.webrtc.PeerConnection
import livekit.org.webrtc.PeerConnectionFactory
import livekit.org.webrtc.RtpReceiver
import livekit.org.webrtc.RtpSender
import livekit.org.webrtc.RtpTransceiver
import livekit.org.webrtc.ScreenCapturerAndroid
import livekit.org.webrtc.SdpObserver
import livekit.org.webrtc.SessionDescription
import livekit.org.webrtc.SurfaceTextureHelper
import livekit.org.webrtc.VideoSource
import livekit.org.webrtc.VideoTrack
import livekit.org.webrtc.audio.JavaAudioDeviceModule
import org.json.JSONObject
import app.veil.mobile.core.VeilLog
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.android.asCoroutineDispatcher
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * A deliberately small Pion-compatible WebRTC client.
 *
 * The server uses two peer connections per participant:
 *   pub: client offers, server answers
 *   sub: server offers, client answers
 *
 * All signaling travels over the existing Instabox WebSocket through the Rust
 * core. Media travels directly to the Oracle SFU.
 */
class CallManager(
    private val context: Context,
    private val scope: CoroutineScope,
    private val sendFrame: (JSONObject) -> Unit,
    private val onStatus: (String, String?) -> Unit,
    private val onTracksChanged: () -> Unit,
    private val onScreenShareStopped: () -> Unit = {},
) {
    data class RemoteVideo(val name: String, val track: VideoTrack, val screen: Boolean = false)

    // WebRTC's Camera1/Camera2 sessions create a Handler without an explicit
    // Looper. Running the factory/capturer setup on Dispatchers.Default (which
    // has no Looper) made those constructors throw and crashed calls. All
    // signaling/media setup now lives on this dedicated Looper thread.
    private val webRTCThread = HandlerThread("VeilWebRTC").apply { start() }
    private val webRTCHandler = Handler(webRTCThread.looper)
    val dispatcher: CoroutineDispatcher = webRTCHandler.asCoroutineDispatcher()

    /**
     * Load and initialize the native WebRTC library on the main thread.
     *
     * This used to happen in the constructor. Because the application owns the
     * model and creates the call manager during `Application.onCreate`, every
     * launch paid for WebRTC before the first frame and a broken JNI load could
     * abort the process at startup. It now runs only when a call actually
     * begins.
     */
    suspend fun prepare() {
        withContext(Dispatchers.Main.immediate) { ensurePeerFactoryInitialized() }
    }

    private var callId: String? = null
    private var sessionId: String? = null
    @Volatile private var epoch = 0
    private var factory: PeerConnectionFactory? = null
    private var audioModule: JavaAudioDeviceModule? = null
    private var audioFocus: AudioFocusRequest? = null
    private var eglBase: EglBase? = null
    private var audioSource: AudioSource? = null
    private var audioTrack: AudioTrack? = null
    private var videoSource: VideoSource? = null
    private var videoTrack: VideoTrack? = null
    private var videoSender: RtpSender? = null
    private var capturer: CameraVideoCapturer? = null
    private var cameraWidth = 0
    private var cameraHeight = 0
    private var cameraFps = 0
    private var textureHelper: SurfaceTextureHelper? = null
    private var screenCapturer: ScreenCapturerAndroid? = null
    private var screenHelper: SurfaceTextureHelper? = null
    private var screenSource: VideoSource? = null
    private var screenTrack: VideoTrack? = null
    private var screenSender: RtpSender? = null
    private var screenPublished = false
    /** Set by media-state so a track with a rewritten id is still a screen. */
    private var expectScreenTrack = false
    private var pub: PeerConnection? = null
    private var sub: PeerConnection? = null
    private var joined = false
    @Volatile private var connected = false
    @Volatile private var pubEverConnected = false
    @Volatile private var subConnected = false
    @Volatile private var subEverConnected = false
    private var joinTimeout: Job? = null
    private var connectTimeout: Job? = null
    private var statsJob: Job? = null
    private var pubGraceJob: Job? = null
    private var subGraceJob: Job? = null
    private var videoMode = false
    private var p2p = false
    private var peerId: String? = null
    private var p2pOfferJob: Job? = null
    private var lastP2pOfferAt = 0L
    private var iceServers: List<PeerConnection.IceServer> = emptyList()
    @Volatile private var pubRemoteSet = false
    @Volatile private var subRemoteSet = false
    private val pendingCandidates = mutableMapOf<String, MutableList<IceCandidate>>()

    @Volatile var localVideo: VideoTrack? = null
        private set
    @Volatile var remoteVideos: List<RemoteVideo> = emptyList()
        private set
    @Volatile var hasRemoteAudio = false
        private set
    @Volatile var remoteScreenSharing = false
        private set
    val eglContext: EglBase.Context? get() = eglBase?.eglBaseContext
    val currentCallId: String? get() = callId
    /** True while the publisher's ICE connection is healthy. */
    val mediaConnected: Boolean get() = connected

    fun connect(
        id: String,
        video: Boolean,
        iceServers: List<PeerConnection.IceServer> = emptyList(),
        notifyServer: Boolean = true,
        p2p: Boolean = false,
        peerId: String? = null,
    ) {
        // Reconnects must not race a `leave` against the new `join`; the SFU
        // replaces an existing peer on join.
        disconnect(notifyServer)
        callId = id
        sessionId = java.util.UUID.randomUUID().toString()
        VeilLog.d(
            "call.connect",
            "call" to id,
            "video" to video,
            "servers" to iceServers.size,
            "notify" to notifyServer,
            "manager" to System.identityHashCode(this),
        )
        videoMode = video
        this.p2p = p2p
        this.peerId = peerId
        this.iceServers = iceServers
        joined = false
        connected = false
        pubEverConnected = false
        subConnected = false
        subEverConnected = false
        pubRemoteSet = false
        subRemoteSet = false
        synchronized(pendingCandidates) { pendingCandidates.clear() }
        try {
            initialize(video)
            status("connecting", null)
            startStats(id)
            if (p2p) {
                // Both peers create a send-only publisher and a receive-only
                // subscriber. The two offers never collide because each offer
                // is applied to the other side's subscriber connection.
                joined = true
                startConnectTimeout(id)
                scheduleP2pOffer(id)
            } else {
                send(JSONObject().put("type", "join"))
                joinTimeout = scope.launch {
                    // Mobile networks and TURN/TLS setup can take longer than
                    // the old 12 seconds; failing early made calls look broken.
                    delay(20_000)
                    if (!joined && callId == id) {
                        status("failed", "The media server did not answer.")
                        disconnect(notifyServer = false)
                    }
                }
            }
        } catch (error: Throwable) {
            status("failed", error.message ?: "WebRTC could not start.")
            disconnect(notifyServer = false)
        }
    }

    fun onSignal(id: String, data: JSONObject) {
        if (Looper.myLooper() != webRTCHandler.looper) {
            webRTCHandler.post { onSignal(id, data) }
            return
        }
        if (id != callId) return
        val incomingSession = data.optString("session")
        if (!p2p && incomingSession.isNotBlank() && sessionId != null && incomingSession != sessionId) {
            VeilLog.w("call.signal.stale", "call" to id, "type" to data.optString("type"))
            return
        }
        VeilLog.d("call.signal", "type" to data.optString("type"), "pc" to data.optString("pc"))
        when (data.optString("type")) {
            "joined" -> {
                if (joined) return
                joined = true
                joinTimeout?.cancel()
                joinTimeout = null
                VeilLog.d("call.joined", "call" to id)
                startConnectTimeout(id)
                publish()
            }
            "offer" -> {
                val pc = data.optString("pc")
                if (pc == "sub" || (p2p && pc == "pub")) answerSubscriber(data.optString("sdp"))
            }
            "answer" -> {
                val answerPc = data.optString("pc")
                if (answerPc == "pub" || (p2p && answerPc == "sub")) {
                    val sdp = data.optString("sdp")
                    val pc = pub
                    val expectedEpoch = epoch
                    if (sdp.isNotBlank() && pc != null) {
                        pc.setRemoteDescription(object : SdpObserver {
                            override fun onSetSuccess() {
                                if (epoch != expectedEpoch || pub !== pc) return
                                pubRemoteSet = true
                                flushCandidates("pub")
                            }
                            override fun onCreateSuccess(sdp: SessionDescription?) = Unit
                            override fun onCreateFailure(error: String?) {
                                if (epoch != expectedEpoch || pub !== pc) return
                                fail("SDP error: $error")
                            }
                            override fun onSetFailure(error: String?) {
                                if (epoch != expectedEpoch || pub !== pc) return
                                fail("SDP error: $error")
                            }
                        }, SessionDescription(SessionDescription.Type.ANSWER, sdp))
                    }
                }
            }
            "media-state" -> {
                val sharing = data.optBoolean("screen", false)
                remoteScreenSharing = sharing
                if (sharing && remoteVideos.none { it.screen }) {
                    // Late joiners can receive the already-published screen
                    // track before media-state. With a camera track present
                    // there are two video tracks; the newest one is the share.
                    // Only relabel an existing track when there are at least
                    // two non-screen video tracks (remote camera + new share).
                    // A single remote camera in an audio-mode call must not be
                    // mistaken for a screen share.
                    val clueCount = remoteVideos.count { !it.screen }
                    val canIdentify = clueCount >= 2
                    val candidate = remoteVideos.lastOrNull { !it.screen }
                    if (canIdentify && candidate != null) {
                        remoteVideos = remoteVideos.map { entry ->
                            if (entry.track == candidate.track) {
                                RemoteVideo("Screen share", entry.track, true)
                            } else entry
                        }
                        expectScreenTrack = false
                        onTracksChanged()
                    } else {
                        expectScreenTrack = true
                    }
                } else {
                    expectScreenTrack = sharing && remoteVideos.none { it.screen }
                }
                if (!sharing) {
                    remoteVideos = remoteVideos.filterNot { it.screen }
                    onTracksChanged()
                }
            }
            "candidate" -> {
                val candidate = data.optJSONObject("candidate") ?: return
                val wirePc = data.optString("pc")
                val kind = if (p2p) {
                    if (wirePc == "sub") "pub" else "sub"
                } else if (wirePc == "sub") "sub" else "pub"
                val value = IceCandidate(
                    candidate.optString("sdpMid"),
                    candidate.optInt("sdpMLineIndex"),
                    candidate.optString("candidate"),
                )
                // The SFU posts candidates and its offer over separate HTTP
                // callbacks, so an ICE candidate can arrive before the remote
                // description. Android drops those unless they are queued.
                if (!remoteDescriptionSet(kind)) {
                    synchronized(pendingCandidates) {
                        pendingCandidates.getOrPut(kind) { mutableListOf() }.add(value)
                    }
                } else {
                    addCandidate(kind, value)
                }
            }
        }
    }

    fun handleSignalFrame(frame: JSONObject) {
        val from = frame.optString("from")
        if (from != "sfu" && (peerId == null || from != peerId)) return
        val id = frame.optString("callId")
        val data = frame.optJSONObject("data") ?: return
        onSignal(id, data)
    }

    /**
     * `joined` only proves the SFU accepted the signaling session. If ICE never
     * connects, the screen used to sit on "Connecting" forever. Fail into the
     * normal reconnect path after a bounded media setup window.
     */
    private fun startConnectTimeout(id: String) {
        if (connected) return
        val expected = epoch
        connectTimeout?.cancel()
        connectTimeout = scope.launch {
            delay(15_000)
            if (epoch == expected && callId == id && !connected) {
                status("failed", "The media connection could not be established.")
                disconnect(notifyServer = false)
            }
        }
    }

    private fun scheduleP2pOffer(id: String) {
        p2pOfferJob?.cancel()
        p2pOfferJob = scope.launch {
            delay(700)
            if (callId != id || !p2p) return@launch
            startP2POffer()
        }
    }

    /**
     * Called when the other participant actually joins. The first publisher
     * offer is sent while the peer may still be ringing, so it is lost; this
     * sends it again once the remote subscriber exists.
     */
    fun startP2POffer() {
        if (Looper.myLooper() != webRTCHandler.looper) {
            webRTCHandler.post { startP2POffer() }
            return
        }
        if (!p2p || pubRemoteSet) return
        val now = android.os.SystemClock.elapsedRealtime()
        if (now - lastP2pOfferAt < 2_000) return
        lastP2pOfferAt = now
        publish()
    }

    fun setMicrophone(enabled: Boolean) {
        audioTrack?.setEnabled(enabled)
    }

    fun setCamera(enabled: Boolean) {
        VeilLog.d("camera.set", "enabled" to enabled, "track" to videoTrack?.id())
        if (enabled && videoTrack == null) {
            val created = factory ?: throw IllegalStateException("The call is not ready yet.")
            val egl = eglBase ?: throw IllegalStateException("The call is not ready yet.")
            startCamera(created, egl)
            // A track added after the initial offer needs a new offer before
            // the other side can see it.
            if (joined) publish()
        }
        val track = videoTrack ?: throw IllegalStateException("This device has no usable camera.")
        track.setEnabled(enabled)
    }

    /**
     * Android revokes camera capture while an app is backgrounded on some
     * OEM builds (and the MediaProjection permission sheet backgrounds the
     * activity). The track object survives but stops producing frames, which
     * looks like a frozen preview. Re-open the capture session when the app
     * comes back to the foreground.
     */
    fun refreshVideoCapture() {
        if (Looper.myLooper() != webRTCHandler.looper) {
            webRTCHandler.post { refreshVideoCapture() }
            return
        }
        val camera = capturer ?: return
        val track = videoTrack ?: return
        if (!track.enabled() || cameraWidth <= 0) return
        runCatching { camera.stopCapture() }
        runCatching { camera.startCapture(cameraWidth, cameraHeight, cameraFps) }
    }

    fun switchCamera() {
        if (Looper.myLooper() != webRTCHandler.looper) {
            webRTCHandler.post { switchCamera() }
            return
        }
        val current = capturer ?: return
        current.switchCamera(object : CameraVideoCapturer.CameraSwitchHandler {
            override fun onCameraSwitchDone(isFrontFacing: Boolean) = Unit
            override fun onCameraSwitchError(errorDescription: String?) = Unit
        })
    }

    fun setScreenShare(enabled: Boolean, permissionData: Intent? = null): Boolean {
        VeilLog.d("screen.set", "enabled" to enabled, "permission" to (permissionData != null))
        if (Looper.myLooper() != webRTCHandler.looper) return false
        if (!enabled) {
            stopScreenShareInternal()
            return true
        }
        val egl = eglBase ?: return false
        val created = factory ?: return false
        val pc = pub ?: return false
        // Renegotiating before the publisher has joined leaves the SFU with a
        // screen track it cannot route. Wait for the media session.
        if (!joined) return false
        val permission = permissionData ?: return false
        val profile = performanceProfile()
        if (screenTrack == null) {
            val helper = SurfaceTextureHelper.create("VeilScreen", egl.eglBaseContext)
            val source = created.createVideoSource(true)
            val track = created.createVideoTrack("veil-screen", source)
            screenHelper = helper
            screenSource = source
            screenTrack = track
            screenPublished = false
        }
        val helper = screenHelper ?: return false
        val source = screenSource ?: return false
        val callback = object : MediaProjection.Callback() {
            override fun onStop() {
                webRTCHandler.post { stopScreenShareInternal() }
            }
        }
        val capturer = ScreenCapturerAndroid(permission, callback)
        capturer.initialize(helper, context, source.capturerObserver)
        // Start frames before negotiating; the SFU expects a live source when
        // the new video track is offered.
        capturer.startCapture(profile.screenWidth, profile.screenHeight, profile.screenFps)
        VeilLog.d(
            "screen.capture.started",
            "w" to profile.screenWidth, "h" to profile.screenHeight, "fps" to profile.screenFps,
        )
        screenCapturer = capturer
        screenTrack?.setEnabled(true)
        val track = screenTrack
        if (!screenPublished && track != null) {
            val sender = pc.addTrack(track)
            if (sender == null) {
                stopScreenShareInternal()
                return false
            }
            screenSender = sender
            applyEncoding(sender, profile.screenBitrate, profile.screenFps)
            screenPublished = true
            send(JSONObject().put("type", "media-state").put("screen", true))
            publish()
        }
        return true
    }

    /** Releases screen tracks and tells the peer before the next offer. */
    private fun stopScreenShareInternal() {
        if (Looper.myLooper() != webRTCHandler.looper) {
            webRTCHandler.post { stopScreenShareInternal() }
            return
        }
        runCatching { screenCapturer?.stopCapture() }
        runCatching { screenCapturer?.dispose() }
        screenCapturer = null
        runCatching { screenSender?.let { pub?.removeTrack(it) } }
        screenSender = null
        runCatching { screenTrack?.dispose() }
        screenTrack = null
        runCatching { screenSource?.dispose() }
        screenSource = null
        runCatching { screenHelper?.dispose() }
        screenHelper = null
        screenPublished = false
        VeilLog.d("screen.capture.stopped")
        send(JSONObject().put("type", "media-state").put("screen", false))
        if (joined) publish()
        onScreenShareStopped()
    }

    fun disconnect(notifyServer: Boolean = true) {
        if (Looper.myLooper() != webRTCHandler.looper) {
            webRTCHandler.post { disconnect(notifyServer) }
            return
        }
        joinTimeout?.cancel()
        joinTimeout = null
        connectTimeout?.cancel()
        connectTimeout = null
        statsJob?.cancel()
        statsJob = null
        p2pOfferJob?.cancel()
        p2pOfferJob = null
        pubGraceJob?.cancel()
        pubGraceJob = null
        subGraceJob?.cancel()
        subGraceJob = null
        epoch += 1
        val id = callId
        VeilLog.d("call.disconnect", "call" to id, "notify" to notifyServer, "epoch" to epoch)
        if (id != null && notifyServer) {
            val session = sessionId
            runCatching {
                val data = JSONObject().put("type", "leave")
                if (!session.isNullOrBlank()) data.put("session", session)
                sendFrame(
                    JSONObject()
                        .put("t", "call.signal")
                        .put("callId", id)
                        .put("to", "sfu")
                        .put("data", data),
                )
            }
        }
        callId = null
        sessionId = null
        p2p = false
        peerId = null
        lastP2pOfferAt = 0L
        joined = false
        connected = false
        pubEverConnected = false
        subConnected = false
        subEverConnected = false
        pubRemoteSet = false
        subRemoteSet = false
        val hadScreenShare = screenTrack != null || screenPublished
        synchronized(pendingCandidates) { pendingCandidates.clear() }
        runCatching { capturer?.stopCapture() }
        runCatching { capturer?.dispose() }
        capturer = null
        cameraWidth = 0
        cameraHeight = 0
        cameraFps = 0
        runCatching { screenCapturer?.stopCapture() }
        runCatching { screenCapturer?.dispose() }
        screenCapturer = null
        runCatching { screenHelper?.dispose() }
        screenHelper = null
        screenSource = null
        screenTrack = null
        screenSender = null
        screenPublished = false
        runCatching { textureHelper?.dispose() }
        textureHelper = null
        videoSender = null
        runCatching { videoTrack?.dispose() }
        videoTrack = null
        localVideo = null
        runCatching { videoSource?.dispose() }
        videoSource = null
        runCatching { audioTrack?.dispose() }
        audioTrack = null
        runCatching { audioSource?.dispose() }
        audioSource = null
        runCatching { pub?.close() }
        runCatching { pub?.dispose() }
        pub = null
        runCatching { sub?.close() }
        runCatching { sub?.dispose() }
        sub = null
        remoteVideos = emptyList()
        remoteScreenSharing = false
        expectScreenTrack = false
        VeilLog.d("call.disconnected", "manager" to System.identityHashCode(this))
        hasRemoteAudio = false
        runCatching { audioModule?.release() }
        audioModule = null
        runCatching { factory?.dispose() }
        factory = null
        runCatching { eglBase?.release() }
        eglBase = null
        (context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager)?.let {
            it.isSpeakerphoneOn = false
            it.mode = AudioManager.MODE_NORMAL
            audioFocus?.let { focus -> runCatching { it.abandonAudioFocusRequest(focus) } }
        }
        audioFocus = null
        onTracksChanged()
        if (hadScreenShare) onScreenShareStopped()
    }

    private fun ensurePeerFactoryInitialized() {
        synchronized(initLock) {
            if (!initialized) {
                PeerConnectionFactory.initialize(
                    PeerConnectionFactory.InitializationOptions.builder(context)
                        .setEnableInternalTracer(false)
                        .createInitializationOptions(),
                )
                initialized = true
            }
        }
    }

    private fun initialize(video: Boolean) {
        // A revoked microphone grant makes the native audio module abort the
        // process instead of throwing. Fail with a readable status instead.
        if (androidx.core.content.ContextCompat.checkSelfPermission(
                context,
                android.Manifest.permission.RECORD_AUDIO,
            ) != android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            throw IllegalStateException("Microphone access is needed for calls.")
        }
        ensurePeerFactoryInitialized()
        val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        audioManager?.mode = AudioManager.MODE_IN_COMMUNICATION
        audioManager?.isSpeakerphoneOn = true
        // Without audio focus another app (music, a system sound) can grab the
        // output device mid-call, which sounded like the call had crashed.
        val attributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
            .build()
        val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
            .setAudioAttributes(attributes)
            .setAcceptsDelayedFocusGain(false)
            .build()
        runCatching { audioManager?.requestAudioFocus(focus) }
        audioFocus = focus
        val egl = EglBase.create()
        eglBase = egl
        // Forcing the hardware AEC/NS path crashes natively on several Samsung
        // devices (including the Galaxy A12 on Android 13). WebRTC's software
        // echo canceller is used instead, which is stable on those phones.
        val adm = JavaAudioDeviceModule.builder(context)
            .setUseHardwareAcousticEchoCanceler(false)
            .setUseHardwareNoiseSuppressor(false)
            .createAudioDeviceModule()
        audioModule = adm
        val created = PeerConnectionFactory.builder()
            .setAudioDeviceModule(adm)
            .setVideoEncoderFactory(DefaultVideoEncoderFactory(egl.eglBaseContext, true, true))
            .setVideoDecoderFactory(DefaultVideoDecoderFactory(egl.eglBaseContext))
            .createPeerConnectionFactory()
        factory = created
        audioSource = created.createAudioSource(MediaConstraints())
        audioTrack = created.createAudioTrack("veil-audio", audioSource)
        pub = newPeerConnection("pub")
        sub = newPeerConnection("sub")
        audioTrack?.let { pub?.addTrack(it) }
        VeilLog.d("call.initialize", "video" to video, "egl" to System.identityHashCode(egl))
        if (video) startCamera(created, egl)
    }

    private fun newPeerConnection(kind: String): PeerConnection {
        val servers = iceServers.ifEmpty {
            listOf(PeerConnection.IceServer.builder("stun:stun.l.google.com:19302").createIceServer())
        }
        val config = PeerConnection.RTCConfiguration(servers).apply {
            sdpSemantics = PeerConnection.SdpSemantics.UNIFIED_PLAN
            bundlePolicy = PeerConnection.BundlePolicy.MAXBUNDLE
        }
        return factory?.createPeerConnection(config, Observer(kind, epoch))
            ?: throw IllegalStateException("WebRTC factory is not ready.")
    }

    private fun startCamera(created: PeerConnectionFactory, egl: EglBase) {
        // Never let Camera1/Camera2 touch the device without the runtime grant;
        // some OEM camera HALs abort the process instead of throwing.
        if (androidx.core.content.ContextCompat.checkSelfPermission(
                context,
                android.Manifest.permission.CAMERA,
            ) != android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            status("connecting", "Camera permission is needed to turn on video.")
            return
        }
        // Camera2's HAL aborts the process on several Samsung Exynos phones
        // (including the Galaxy A12 on Android 13). Prefer the legacy Camera1
        // path there, and keep Camera2 as a fallback for other devices.
        val samsung = Build.MANUFACTURER.equals("samsung", ignoreCase = true)
        val enumerators = buildList {
            if (samsung) {
                add(Camera1Enumerator(false))
                if (runCatching { Camera2Enumerator.isSupported(context) }.getOrDefault(false)) {
                    runCatching { Camera2Enumerator(context) }.getOrNull()?.let { add(it) }
                }
            } else {
                if (runCatching { Camera2Enumerator.isSupported(context) }.getOrDefault(false)) {
                    runCatching { Camera2Enumerator(context) }.getOrNull()?.let { add(it) }
                }
                // Camera2 is unavailable or broken on some devices and in some
                // emulators. Camera1 is the only capture path left there, so keep
                // it as a real fallback instead of silently continuing with voice.
                add(Camera1Enumerator(false))
            }
        }
        var failure: Throwable? = null
        for (enumerator in enumerators) {
            try {
                if (startCamera(enumerator, created, egl)) return
            } catch (error: Throwable) {
                failure = error
            }
        }
        status("connecting", failure?.message ?: "The camera could not start; continuing with voice.")
    }

    private fun startCamera(
        enumerator: CameraEnumerator,
        created: PeerConnectionFactory,
        egl: EglBase,
    ): Boolean {
        val names = enumerator.deviceNames?.toList().orEmpty()
        val name = names.firstOrNull { enumerator.isFrontFacing(it) }
            ?: names.firstOrNull()
            ?: return false
        val camera = enumerator.createCapturer(name, null) ?: return false
        val profile = performanceProfile()
        val formats = runCatching { enumerator.getSupportedFormats(name) }.getOrNull() ?: emptyList()
        val preferred = formats
            .filter { it.width <= profile.width && it.height <= profile.height }
            .maxByOrNull { it.width * it.height }
            ?: formats.minByOrNull { it.width * it.height }
        val width = preferred?.width ?: 640
        val height = preferred?.height ?: 480
        val fps = preferred?.framerate?.max?.coerceIn(15, profile.fps) ?: profile.fps

        val source = created.createVideoSource(false)
        val helper = SurfaceTextureHelper.create("VeilCapture", egl.eglBaseContext)
        try {
            camera.initialize(helper, context, source.capturerObserver)
            try {
                camera.startCapture(width, height, fps)
            } catch (first: Throwable) {
                // Some devices reject a negotiated size even though it is listed.
                // Retry conservatively before giving up on this enumerator.
                runCatching { camera.stopCapture() }
                camera.startCapture(640, 480, 24)
            }
            val track = created.createVideoTrack("veil-video", source)
            try {
                videoSender = pub?.addTrack(track)
                applyEncoding(videoSender, profile.bitrate, profile.fps)
            } catch (error: Throwable) {
                runCatching { track.dispose() }
                throw error
            }
            capturer = camera
            cameraWidth = width
            cameraHeight = height
            cameraFps = fps
            textureHelper = helper
            videoSource = source
            videoTrack = track
            localVideo = track
            VeilLog.d(
                "camera.started",
                "manager" to System.identityHashCode(this),
                "track" to track.id(),
                "enabled" to track.enabled(),
                "local" to localVideo?.id(),
            )
            onTracksChanged()
            return true
        } catch (error: Throwable) {
            runCatching { camera.stopCapture() }
            runCatching { camera.dispose() }
            runCatching { helper.dispose() }
            runCatching { source.dispose() }
            throw error
        }
    }

    private fun publish() {
        val pc = pub ?: return
        val expectedEpoch = epoch
        val constraints = MediaConstraints()
        pc.createOffer(object : SdpObserver {
            override fun onCreateSuccess(sdp: SessionDescription) {
                if (epoch != expectedEpoch || pub !== pc) return
                pc.setLocalDescription(object : SdpObserver {
                    override fun onSetSuccess() {
                        if (epoch != expectedEpoch || pub !== pc) return
                        send(JSONObject().put("type", "offer").put("pc", "pub").put("sdp", sdp.description))
                    }
                    override fun onCreateSuccess(sdp: SessionDescription?) = Unit
                    override fun onCreateFailure(error: String?) = fail("Could not create the call offer: $error")
                    override fun onSetFailure(error: String?) = fail("Could not apply the call offer: $error")
                }, sdp)
            }
            override fun onCreateFailure(error: String?) {
                if (epoch != expectedEpoch || pub !== pc) return
                fail("Could not create the call offer: $error")
            }
            override fun onSetSuccess() = Unit
            override fun onSetFailure(error: String?) {
                if (epoch != expectedEpoch || pub !== pc) return
                fail("Could not apply the call offer: $error")
            }
        }, constraints)
    }

    private fun answerSubscriber(sdp: String) {
        if (sdp.isBlank()) return
        val pc = sub ?: return
        val expectedEpoch = epoch
        pc.setRemoteDescription(object : SdpObserver {
            override fun onSetSuccess() {
                if (epoch != expectedEpoch || sub !== pc) return
                subRemoteSet = true
                flushCandidates("sub")
                pc.createAnswer(object : SdpObserver {
                    override fun onCreateSuccess(answer: SessionDescription) {
                        if (epoch != expectedEpoch || sub !== pc) return
                        pc.setLocalDescription(object : SdpObserver {
                            override fun onSetSuccess() {
                                if (epoch != expectedEpoch || sub !== pc) return
                                send(JSONObject().put("type", "answer").put("pc", "sub").put("sdp", answer.description))
                            }
                            override fun onCreateSuccess(sdp: SessionDescription?) = Unit
                            override fun onCreateFailure(error: String?) = fail("Could not create the call answer: $error")
                            override fun onSetFailure(error: String?) = fail("Could not apply the call answer: $error")
                        }, answer)
                    }
                    override fun onCreateFailure(error: String?) = fail("Could not create the call answer: $error")
                    override fun onSetSuccess() = Unit
                    override fun onSetFailure(error: String?) = fail("Could not apply the call answer: $error")
                }, MediaConstraints())
            }
            override fun onCreateSuccess(sdp: SessionDescription?) = Unit
            override fun onCreateFailure(error: String?) = fail("Could not read the server offer: $error")
            override fun onSetFailure(error: String?) = fail("Could not read the server offer: $error")
        }, SessionDescription(SessionDescription.Type.OFFER, sdp))
    }

    private fun send(data: JSONObject) {
        val id = callId ?: return
        val target = if (p2p) peerId ?: return else "sfu"
        if (!p2p) sessionId?.takeIf { it.isNotBlank() }?.let { data.put("session", it) }
        val frame = JSONObject()
            .put("t", "call.signal")
            .put("callId", id)
            .put("to", target)
            .put("data", data)
        sendFrame(frame)
    }

    private fun status(value: String, message: String?) {
        scope.launch { onStatus(value, message) }
    }

    private fun scheduleConnectionGrace(kind: String, delayMs: Long) {
        // The initial connect is supervised by `startConnectTimeout`; only an
        // established call needs the flap-resistant grace path.
        val expected = epoch
        if (kind == "pub") {
            if (!pubEverConnected) return
            if (pubGraceJob?.isActive == true) return
            pubGraceJob = scope.launch {
                delay(delayMs)
                if (expected != epoch || callId == null) return@launch
                // Recovered while waiting?
                if (connected) return@launch
                fail("The media connection dropped.")
            }
        } else {
            if (!connected || !subEverConnected) return
            if (subGraceJob?.isActive == true) return
            subGraceJob = scope.launch {
                delay(delayMs)
                if (expected != epoch || callId == null) return@launch
                if (subConnected) return@launch
                // The remote side may simply have left; there is no media left
                // to recover, and rebuilding would tear down a healthy call.
                if (remoteVideos.isEmpty() && !hasRemoteAudio) return@launch
                hasRemoteAudio = false
                fail("The media connection dropped.")
            }
        }
    }

    private fun fail(message: String) {
        connected = false
        status("failed", message)
    }

    private fun remoteDescriptionSet(kind: String): Boolean =
        if (kind == "sub") subRemoteSet else pubRemoteSet

    private fun addCandidate(kind: String, candidate: IceCandidate) {
        val pc = (if (kind == "sub") sub else pub) ?: return
        runCatching { pc.addIceCandidate(candidate) }
    }

    private fun flushCandidates(kind: String) {
        val queued = synchronized(pendingCandidates) {
            pendingCandidates.remove(kind)?.toList().orEmpty()
        }
        for (candidate in queued) addCandidate(kind, candidate)
    }

    private fun simpleSdp(): SdpObserver = object : SdpObserver {
        override fun onCreateSuccess(sdp: SessionDescription?) = Unit
        override fun onSetSuccess() = Unit
        override fun onCreateFailure(error: String?) = fail("SDP error: $error")
        override fun onSetFailure(error: String?) = fail("SDP error: $error")
    }

    private inner class Observer(private val kind: String, private val observerEpoch: Int) : PeerConnection.Observer {
        private fun current(): Boolean = observerEpoch == epoch && callId != null
        override fun onSignalingChange(state: PeerConnection.SignalingState?) = Unit
        override fun onIceConnectionChange(state: PeerConnection.IceConnectionState?) = Unit
        override fun onIceConnectionReceivingChange(receiving: Boolean) = Unit
        override fun onIceGatheringChange(state: PeerConnection.IceGatheringState?) = Unit
        override fun onIceCandidate(candidate: IceCandidate?) {
            if (!current()) return
            val value = candidate ?: return
            send(
                JSONObject()
                    .put("type", "candidate")
                    .put("pc", kind)
                    .put(
                        "candidate",
                        JSONObject()
                            .put("candidate", value.sdp)
                            .put("sdpMid", value.sdpMid)
                            .put("sdpMLineIndex", value.sdpMLineIndex),
                    ),
            )
        }
        override fun onIceCandidatesRemoved(candidates: Array<out IceCandidate>?) = Unit
        override fun onAddStream(stream: MediaStream?) {
            if (!current()) return
            collect(stream)
        }
        override fun onRemoveStream(stream: MediaStream?) {
            if (!current()) return
            if (stream?.audioTracks?.isNotEmpty() == true) hasRemoteAudio = false
            stream?.videoTracks?.forEach { removeRemote(it.id()) }
            onTracksChanged()
        }
        override fun onDataChannel(channel: DataChannel?) = Unit
        override fun onRenegotiationNeeded() = Unit
        override fun onAddTrack(receiver: RtpReceiver?, streams: Array<out MediaStream>?) {
            if (!current()) return
            streams?.forEach { stream ->
                collect(stream)
                if (stream.audioTracks.isNotEmpty()) {
                    hasRemoteAudio = true
                    onTracksChanged()
                }
            }
        }
        override fun onTrack(transceiver: RtpTransceiver?) {
            if (!current()) return
            when (val track = transceiver?.receiver?.track()) {
                is VideoTrack -> {
                    VeilLog.d("track.remote.onTrack", "id" to track.id(), "kind" to kind)
                    addRemote(track)
                }
                null -> Unit
                else -> {
                    hasRemoteAudio = true
                    onTracksChanged()
                }
            }
        }

        override fun onRemoveTrack(receiver: RtpReceiver?) {
            if (!current()) return
            val id = receiver?.track()?.id()
            VeilLog.d("track.remote.remove", "id" to id, "kind" to kind)
            receiver?.track()?.let { removeRemote(it.id()) }
        }
        override fun onConnectionChange(state: PeerConnection.PeerConnectionState?) {
            if (!current()) return
            when (state) {
                PeerConnection.PeerConnectionState.CONNECTED -> {
                    VeilLog.d("peer.connected", "kind" to kind)
                    when (kind) {
                        "pub" -> {
                            connected = true
                            pubEverConnected = true
                            connectTimeout?.cancel()
                            connectTimeout = null
                            pubGraceJob?.cancel()
                            pubGraceJob = null
                            status("connected", null)
                        }
                        else -> {
                            subConnected = true
                            subEverConnected = true
                            subGraceJob?.cancel()
                            subGraceJob = null
                        }
                    }
                }
                PeerConnection.PeerConnectionState.DISCONNECTED -> {
                    VeilLog.w("peer.disconnected", "kind" to kind)
                    // A subscriber or publisher can report `disconnected`
                    // transiently while ICE restarts. Wait for the grace
                    // window before surfacing a reconnect; the old code emitted
                    // "reconnecting" on every flap and the UI blinked once a
                    // second.
                    when (kind) {
                        "pub" -> {
                            // The grace timer decides whether this is a
                            // transient flap or a real failure. Clear the
                            // healthy flag now so the expiry does not see a
                            // stale `true` and silently do nothing.
                            connected = false
                            if (pubEverConnected) scheduleConnectionGrace("pub", 6_000)
                        }
                        else -> {
                            val wasConnected = subEverConnected && subConnected
                            subConnected = false
                            // A subscriber that has never carried remote media
                            // may legitimately stay unconnected (the peer has
                            // no tracks). Never rebuild the healthy publisher
                            // just because there was nothing to subscribe to.
                            if (wasConnected) scheduleConnectionGrace("sub", 8_000)
                        }
                    }
                }
                PeerConnection.PeerConnectionState.FAILED -> {
                    VeilLog.w("peer.failed", "kind" to kind)
                    when (kind) {
                        "pub" -> {
                            connected = false
                            if (pubEverConnected) {
                                scheduleConnectionGrace("pub", 1_200)
                            } else {
                                fail("The media connection failed.")
                            }
                        }
                        else -> {
                            val wasConnected = subEverConnected && subConnected
                            subConnected = false
                            if (wasConnected) scheduleConnectionGrace("sub", 6_000)
                        }
                    }
                }
                else -> Unit
            }
        }
    }

    private fun collect(stream: MediaStream?) {
        stream?.videoTracks?.forEach { addRemote(it) }
    }

    private fun addRemote(track: VideoTrack) {
        if (remoteVideos.any { it.track == track }) return
        val byId = runCatching { track.id().contains("screen", ignoreCase = true) }.getOrDefault(false)
        // Pion rewrites forwarded track ids, so media-state is the fallback
        // signal for the first new video track after sharing starts.
        val screen = byId || (expectScreenTrack && remoteVideos.none { it.screen })
        if (screen) {
            expectScreenTrack = false
            remoteScreenSharing = true
        }
        remoteVideos = remoteVideos + RemoteVideo(if (screen) "Screen share" else "Guest", track, screen)
        VeilLog.d(
            "track.remote.added",
            "id" to track.id(), "screen" to screen,
            "count" to remoteVideos.size, "sharing" to remoteScreenSharing,
        )
        onTracksChanged()
    }

    private fun removeRemote(trackId: String) {
        val removed = remoteVideos.filter { it.track.id() == trackId }
        if (removed.isEmpty()) return
        remoteVideos = remoteVideos - removed.toSet()
        if (removed.any { it.screen } && remoteVideos.none { it.screen }) {
            remoteScreenSharing = false
            expectScreenTrack = false
        }
        VeilLog.d("track.remote.removed", "id" to trackId, "left" to remoteVideos.size)
        onTracksChanged()
    }

    private data class PerfProfile(
        val width: Int,
        val height: Int,
        val fps: Int,
        val bitrate: Int,
        val screenWidth: Int,
        val screenHeight: Int,
        val screenFps: Int,
        val screenBitrate: Int,
    )

    private fun performanceProfile(): PerfProfile {
        val prefs = context.getSharedPreferences("veil-settings", Context.MODE_PRIVATE)
        val callQuality = prefs.getString("veil.perf.callQuality", "automatic") ?: "automatic"
        val screenQuality = prefs.getString("veil.perf.screenQuality", "automatic") ?: "automatic"
        val mode = prefs.getString("veil.perf.mode", "balanced") ?: "balanced"
        var width = 1280; var height = 720; var fps = 30; var bitrate = 1_500_000
        when (callQuality) {
            "standard" -> { width = 640; height = 360; fps = 24; bitrate = 600_000 }
            "maximum" -> { width = 1280; height = 720; fps = 30; bitrate = 2_200_000 }
            else -> { width = 1280; height = 720; fps = 30; bitrate = 1_500_000 }
        }
        // Screen capture keeps the display's real aspect ratio. Forcing a
        // 1920x1080 virtual display onto a 1080x2400 phone produced letterboxed,
        // blurred and sometimes black shares; scaling the longest edge keeps
        // text crisp and the whole screen visible.
        var screenMaxDimension = 1920
        var screenFps = 24
        var screenBitrate = 1_200_000
        when (screenQuality) {
            "standard" -> { screenMaxDimension = 1280; screenFps = 20; screenBitrate = 700_000 }
            "maximum" -> { screenMaxDimension = 2560; screenFps = 30; screenBitrate = 2_500_000 }
            else -> { screenMaxDimension = 1920; screenFps = 24; screenBitrate = 1_200_000 }
        }
        when (mode) {
            "performance" -> {
                width = maxOf(320, width * 3 / 4); height = maxOf(180, height * 3 / 4)
                fps = minOf(fps, 24); bitrate = bitrate * 2 / 3
                screenMaxDimension = minOf(screenMaxDimension, 1600)
                screenFps = minOf(screenFps, 24)
                screenBitrate = screenBitrate * 2 / 3
            }
            "quality" -> {
                bitrate = bitrate * 5 / 4; screenBitrate = screenBitrate * 5 / 4
            }
        }
        val (screenWidth, screenHeight) = screenCaptureSize(screenMaxDimension)
        return PerfProfile(width, height, fps, bitrate, screenWidth, screenHeight, screenFps, screenBitrate)
    }

    /** Longest-edge downscale without changing the screen's orientation. */
    private fun screenCaptureSize(maxDimension: Int): Pair<Int, Int> {
        val bounds = if (Build.VERSION.SDK_INT >= 30) {
            context.getSystemService(android.view.WindowManager::class.java)?.maximumWindowMetrics?.bounds
        } else {
            null
        }
        val displayWidth = bounds?.width() ?: context.resources.displayMetrics.widthPixels
        val displayHeight = bounds?.height() ?: context.resources.displayMetrics.heightPixels
        val rawWidth = displayWidth.coerceAtLeast(2)
        val rawHeight = displayHeight.coerceAtLeast(2)
        val longest = maxOf(rawWidth, rawHeight)
        val scale = minOf(1f, maxDimension.toFloat() / longest.toFloat())
        val width = ((rawWidth * scale).toInt().coerceAtLeast(2) / 2) * 2
        val height = ((rawHeight * scale).toInt().coerceAtLeast(2) / 2) * 2
        return width to height
    }

    private fun applyEncoding(sender: RtpSender?, bitrate: Int, fps: Int) {
        val current = sender?.parameters ?: return
        current.encodings.forEach { encoding ->
            encoding.maxBitrateBps = bitrate
            encoding.maxFramerate = fps
        }
        runCatching { sender.parameters = current }
    }

    /** Apply changed Settings without rebuilding the call. */
    fun applyPerformanceSettings() {
        if (Looper.myLooper() != webRTCHandler.looper) {
            webRTCHandler.post { applyPerformanceSettings() }
            return
        }
        val profile = performanceProfile()
        applyEncoding(videoSender, profile.bitrate, profile.fps)
        applyEncoding(screenSender, profile.screenBitrate, profile.screenFps)
    }

    /**
     * Compact RTP/ICE stats every five seconds. This is the difference between
     * "the call says connected" and "frames are actually being encoded and
     * decoded", which is what the black-screen reports need.
     */
    private fun startStats(id: String) {
        val expected = epoch
        statsJob?.cancel()
        statsJob = scope.launch {
            while (isActive) {
                delay(5_000)
                if (epoch != expected || callId != id) return@launch
                withContext(dispatcher) {
                    logStats("pub", pub)
                    logStats("sub", sub)
                }
            }
        }
    }

    private fun logStats(kind: String, pc: PeerConnection?) {
        val connection = pc ?: return
        connection.getStats { report ->
            val parts = mutableListOf<String>()
            for (stat in report.statsMap.values) {
                val members = stat.members
                when (stat.type) {
                    "inbound-rtp" -> {
                        val media = members["kind"] ?: members["mediaType"] ?: "?"
                        if (media == "video") {
                            parts += "in.${members["trackIdentifier"] ?: members["ssrc"]}:" +
                                "b=${members["bytesReceived"]} f=${members["framesDecoded"]} " +
                                "d=${members["frameWidth"]}x${members["frameHeight"]}"
                        }
                    }
                    "outbound-rtp" -> {
                        val media = members["kind"] ?: members["mediaType"] ?: "?"
                        if (media == "video") {
                            parts += "out.${members["trackIdentifier"] ?: members["ssrc"]}:" +
                                "b=${members["bytesSent"]} f=${members["framesEncoded"]} " +
                                "d=${members["frameWidth"]}x${members["frameHeight"]}"
                        }
                    }
                    "candidate-pair" -> {
                        if (members["state"] == "succeeded") {
                            parts += "pair=${members["currentRoundTripTime"]}ms"
                        }
                    }
                    "transport" -> {
                        parts += "ice=${members["iceState"]} dtls=${members["dtlsState"]}"
                    }
                }
            }
            if (parts.isNotEmpty()) VeilLog.d("media.stats.$kind", "data" to parts.joinToString(" | "))
        }
    }

    companion object {
        private val initLock = Any()
        @Volatile private var initialized = false
    }
}
