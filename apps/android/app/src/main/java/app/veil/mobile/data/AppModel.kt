package app.veil.mobile.data

import android.Manifest
import android.app.Application
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import app.veil.mobile.core.ArchiveStatus
import app.veil.mobile.core.Attachment
import app.veil.mobile.core.AuthResult
import app.veil.mobile.core.Call
import app.veil.mobile.core.CallFrame
import app.veil.mobile.core.CallPresence
import app.veil.mobile.core.CallToken
import app.veil.mobile.core.Conversation
import app.veil.mobile.core.MediaPath
import app.veil.mobile.core.Message
import app.veil.mobile.core.MessageBody
import app.veil.mobile.core.MessageFrame
import app.veil.mobile.core.MessagePage
import app.veil.mobile.core.OpenResult
import app.veil.mobile.core.ProfileFrame
import app.veil.mobile.core.SearchHit
import app.veil.mobile.core.ServerSession
import app.veil.mobile.core.User
import app.veil.mobile.R
import app.veil.mobile.core.VeilCore
import app.veil.mobile.core.VeilLog
import app.veil.mobile.notifications.ReplyReceiver
import app.veil.mobile.services.CallService
import app.veil.mobile.services.RealtimeService
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import coil.imageLoader
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import livekit.org.webrtc.EglBase
import livekit.org.webrtc.PeerConnection
import livekit.org.webrtc.VideoTrack
import org.json.JSONArray
import org.json.JSONObject
import com.google.firebase.messaging.FirebaseMessaging
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.time.Instant
import java.util.UUID

data class EmbedInfo(val url: String, val title: String)

sealed class Phase {
    data object Loading : Phase()
    data object SignedOut : Phase()
    data object Ready : Phase()
    data class Failed(val message: String) : Phase()
}

private const val MAX_ATTACHMENTS = 10

data class InAppBanner(
    val conversationId: String,
    val senderName: String,
    val avatarUrl: String?,
    val body: String,
    val replyTo: String? = null,
)

class AppModel(application: Application) : AndroidViewModel(application) {
    private val store = SessionStore(application)
    private val serial = Json { ignoreUnknownKeys = true; encodeDefaults = true; explicitNulls = false }
    private var core: VeilCore? = null
    private val typingJobs = mutableMapOf<String, Job>()
    private val mediaCache = mutableMapOf<String, String>()
    private val embedCache = mutableMapOf<String, EmbedInfo?>()
    private var lastTypingSent: Long = 0L
    private val ignoredCallIds = mutableSetOf<String>()
    private val callVersions = mutableMapOf<String, Long>()
    private val callLifecycle = Mutex()
    private var searchJob: Job? = null
    private var pendingConversationId: String? = null
    private var callManager: CallManager? = null
    private var presenceJob: Job? = null
    private var presenceState: String? = null
    @Volatile private var appForeground = false
    private var voiceRecorder: VoiceRecorder? = null
    private var recordingTimer: Job? = null
    private val settings = application.getSharedPreferences("veil-settings", android.content.Context.MODE_PRIVATE)

    var phase by mutableStateOf<Phase>(Phase.Loading)
        private set
    var session by mutableStateOf<ServerSession?>(null)
        private set
    var avatarUploading by mutableStateOf(false)
        private set
    var conversations by mutableStateOf<List<Conversation>>(emptyList())
        private set
    var selectedId by mutableStateOf<String?>(null)
        private set
    var messages by mutableStateOf<Map<String, List<Message>>>(emptyMap())
        private set
    var hasMore by mutableStateOf<Map<String, Boolean>>(emptyMap())
        private set
    var loadingConversation by mutableStateOf<String?>(null)
        private set
    var sendingCount by mutableStateOf(0)
        private set
    var isRecording by mutableStateOf(false)
        private set
    var recordingSeconds by mutableStateOf(0)
        private set
    val isSending: Boolean get() = sendingCount > 0
    var isUploading by mutableStateOf(false)
        private set
    /** Live uploads keyed by the client id of the optimistic message. */
    var uploads by mutableStateOf<Map<String, UploadState>>(emptyMap())
        private set
    // Message notifications are the expected default. Users who explicitly
    // turned them off still have `false` stored; older installs that never
    // touched the toggle now start receiving banners after the update.
    var notifyMessages by mutableStateOf(settings.getBoolean("notify.messages", true))
        private set
    var notifyCalls by mutableStateOf(settings.getBoolean("notify.calls", false))
        private set
    var notifySound by mutableStateOf(settings.getBoolean("notify.sound", false))
        private set
    var phoneCalls by mutableStateOf(settings.getBoolean("phone.calls", true))
        private set
    var callQuality by mutableStateOf(settings.getString("veil.perf.callQuality", "automatic") ?: "automatic")
        private set
    var screenQuality by mutableStateOf(settings.getString("veil.perf.screenQuality", "automatic") ?: "automatic")
        private set
    var performanceMode by mutableStateOf(settings.getString("veil.perf.mode", "balanced") ?: "balanced")
        private set
    /** Optional ntfy/Bark URL that works even when Android kills the process. */
    var pushRelay by mutableStateOf(settings.getString("push.relay", "").orEmpty())
        private set
    /** Human-readable FCM registration state for Settings diagnostics. */
    var pushStatus by mutableStateOf(settings.getString("push.status", "").orEmpty())
        private set
    var replyingTo by mutableStateOf<Message?>(null)
        private set
    var replyingAttachmentId by mutableStateOf<String?>(null)
        private set
    var editing by mutableStateOf<Message?>(null)
        private set
    var realtimeConnected by mutableStateOf(false)
        private set
    var onlineUserIds by mutableStateOf<Set<String>>(emptySet())
        private set
    var typingIds by mutableStateOf<Set<String>>(emptySet())
        private set
    var searchUsers by mutableStateOf<List<User>>(emptyList())
        private set
    var searchHits by mutableStateOf<List<SearchHit>>(emptyList())
        private set
    var isSearching by mutableStateOf(false)
        private set
    var archiveStatus by mutableStateOf<ArchiveStatus?>(null)
        private set
    var draft by mutableStateOf("")
    private val drafts = mutableMapOf<String, String>()
    var serverUrl by mutableStateOf(store.serverUrl)
    var error by mutableStateOf<String?>(null)

    var activeCall by mutableStateOf<Call?>(null)
        private set
    /**
     * Server-authoritative live rooms by conversation. A call is shown here
     * even when this device is not the one carrying the media session, so a
     * second device can join the existing room instead of starting a new call.
     */
    var ongoingCalls by mutableStateOf<Map<String, Call>>(emptyMap())
        private set
    /**
     * Server-authoritative in-call state for each DM peer. This follows the
     * person across conversations, so a peer in another DM's call still shows
     * as being in a call here.
     */
    var peerCalls by mutableStateOf<Map<String, CallPresence>>(emptyMap())
        private set
    var incomingCall by mutableStateOf<Call?>(null)
        private set
    var callStatus by mutableStateOf("idle")
        private set
    var callError by mutableStateOf<String?>(null)
        private set
    var micEnabled by mutableStateOf(true)
        private set
    var cameraEnabled by mutableStateOf(false)
        private set
    var screenSharing by mutableStateOf(false)
        private set
    var callRevision by mutableStateOf(0)
        private set
    var callMinimized by mutableStateOf(false)
    var inAppBanner by mutableStateOf<InAppBanner?>(null)
        private set
    private var bannerJob: Job? = null
    private var incomingTimeoutJob: Job? = null
    private var callReconnectJob: Job? = null
    private var pendingCallEnd: Job? = null
    private var callReconnectAttempts = 0
    private var reconnectInFlight = false
    private var coldStartCallReconciled = false
    private var soundCallId: String? = null
    private var knownJoinedCallUsers: Set<String> = emptySet()
    val callEglContext: EglBase.Context? get() = callManager?.eglContext

    val currentUser: User? get() = session?.user
    val me: String? get() = session?.user?.id
    val selectedConversation: Conversation? get() = conversations.firstOrNull { it.id == selectedId }
    val selectedMessages: List<Message> get() = selectedId?.let { messages[it] } ?: emptyList()

    init {
        // Create the high-importance channels before Android/FCM needs them,
        // otherwise FCM falls back to a low-importance channel and the first
        // message never produces a heads-up banner.
        runCatching { SoundEffects.preload(getApplication<Application>()) }
        runCatching {
            ensureChannel("messages-v2", "Messages", true)
            ensureChannel("messages-v2-silent", "Messages", false)
            ensureChannel("calls-v2", "Calls", true)
            ensureChannel("calls-v2-silent", "Calls", false)
        }
        try {
            val dir = File(application.filesDir, "veil").apply { mkdirs() }
            core = VeilCore.create(dir.absolutePath) { event ->
                viewModelScope.launch { handleEvent(event) }
            }
        } catch (failure: Throwable) {
            phase = Phase.Failed(failure.message ?: "The native core could not start")
        }
        if (core != null) viewModelScope.launch { bootstrap() }
    }

    /**
     * Build WebRTC only when a call starts.
     *
     * Creating the call manager used to initialize the native WebRTC library
     * during `Application.onCreate`. A bad JNI load then aborted every launch
     * before the first screen. Deferring it keeps startup independent from
     * WebRTC and still creates it on the main thread for the first call.
     */
    private fun ensureCallManager(): CallManager {
        callManager?.let { return it }
        val application = getApplication<Application>()
        return CallManager(
            application,
            viewModelScope,
            sendFrame = { frame ->
                viewModelScope.launch(Dispatchers.IO) {
                    runCatching { requireCore().raw("realtime.send", mapOf("frame" to frame)) }
                }
            },
            onStatus = { status, message ->
                if (activeCall != null) {
                    when (status) {
                        "connected" -> {
                            callReconnectJob?.cancel()
                            callReconnectJob = null
                            callReconnectAttempts = 0
                            callError = null
                            callStatus = "connected"
                        }
                        "reconnecting", "disconnected", "failed" -> {
                            callStatus = "reconnecting"
                            if (message != null) callError = message
                            scheduleCallReconnect()
                        }
                        else -> {
                            callStatus = status
                            if (message != null) callError = message
                        }
                    }
                    callRevision++
                }
            },
            // WebRTC calls this from its signaling thread; Compose state
            // must be written on the main thread.
            onTracksChanged = {
                VeilLog.d("call.tracks", "manager" to System.identityHashCode(callManager))
                viewModelScope.launch {
                    callRevision++
                    VeilLog.d("call.revision", "value" to callRevision)
                }
            },
            onScreenShareStopped = {
                viewModelScope.launch {
                    screenSharing = false
                    if (activeCall != null) {
                        CallService.start(
                            getApplication(),
                            "Veil call",
                            activeCall?.mode == "video",
                            screen = false,
                        )
                    } else {
                        CallService.stop(getApplication())
                    }
                    callRevision++
                }
            },
        ).also { callManager = it }
    }

    private fun requireCore(): VeilCore = core ?: throw IllegalStateException("Veil core is not running")

    private suspend inline fun <reified T> call(command: String, args: Map<String, Any?> = emptyMap()): T {
        return withContext(Dispatchers.IO) { requireCore().send<T>(command, args) }
    }

    private suspend fun iceServersFor(id: String): List<PeerConnection.IceServer> {
        val token = call<CallToken>("call.token", mapOf("id" to id))
        return token.iceServers.flatMap { server ->
            server.urls.map { url ->
                // STUN entries have no username/credential. Passing nulls to the
                // three-argument constructor makes WebRTC throw "username == null"
                // (seen as "Call could not connect" on Android). Build the server
                // conditionally so STUN stays unauthenticated and TURN keeps creds.
                val builder = PeerConnection.IceServer.builder(url)
                server.username?.takeIf { it.isNotBlank() }?.let(builder::setUsername)
                server.credential?.takeIf { it.isNotBlank() }?.let(builder::setPassword)
                builder.createIceServer()
            }
        }
    }

    private suspend inline fun <reified T> callJson(command: String, args: JSONObject): T {
        return withContext(Dispatchers.IO) { requireCore().sendJson<T>(command, args) }
    }

    private suspend fun bootstrap() {
        var saved = store.loadSession()
        if (saved == null) {
            phase = Phase.SignedOut
            RealtimeService.stop(getApplication())
            return
        }
        if (saved.baseURL.contains("localhost") || saved.baseURL.contains("10.0.2.2")) {
            saved = saved.copy(baseURL = SessionStore.DEFAULT_SERVER)
            store.saveSession(saved)
        } else if (saved.baseURL.contains("instabox.tech") || saved.baseURL.contains("media.peeky.cc/api")) {
            // Older sessions point at the AWS host or the Worker proxy; move
            // them to the stable tunnel hostname.
            saved = saved.copy(baseURL = SessionStore.DEFAULT_SERVER)
            store.saveSession(saved)
        }
        runCatching {
            call<AuthResult>("auth.restore", mapOf("session" to JSONObject(serial.encodeToString(saved))))
        }.onSuccess { applyAuth(it) }.onFailure {
            store.clearSession()
            session = null
            phase = Phase.SignedOut
            RealtimeService.stop(getApplication())
        }
    }

    fun login(username: String, password: String) {
        authenticate("auth.login") {
            mapOf("baseUrl" to normalizedServer(), "username" to username, "password" to password)
        }
    }

    fun register(username: String, password: String, displayName: String) {
        authenticate("auth.register") {
            mapOf(
                "baseUrl" to normalizedServer(),
                "username" to username,
                "password" to password,
                "displayName" to displayName,
            )
        }
    }

    private fun authenticate(command: String, args: () -> Map<String, Any?>) {
        if (phase == Phase.Loading) return
        phase = Phase.Loading
        viewModelScope.launch {
            runCatching {
                val payload = args().toMutableMap()
                payload["device"] = JSONObject(serial.encodeToString(store.device()))
                store.serverUrl = normalizedServer()
                call<AuthResult>(command, payload)
            }.onSuccess { applyAuth(it) }.onFailure {
                phase = Phase.SignedOut
                error = messageOf(it)
            }
        }
    }

    private fun applyAuth(result: AuthResult) {
        session = result.session
        store.saveSession(result.session)
        serverUrl = result.session.baseURL
        conversations = sort(result.conversations)
        phase = Phase.Ready
        syncRealtimeService()
        // Prefer the token Firebase reports now. Re-registering the cached
        // value unconditionally could overwrite a fresh token with one from a
        // previous install; the server then rejected it as invalid and every
        // push failed. The cache is only a fallback when token acquisition
        // itself fails.
        val cachedPushToken = settings.getString("push.token", null)
        runCatching {
            FirebaseMessaging.getInstance().token.addOnCompleteListener { task ->
                if (task.isSuccessful) {
                    registerPushToken(task.result)
                } else {
                    updatePushStatus("FCM unavailable: " + (task.exception?.message ?: "unknown error"))
                    cachedPushToken?.let(::registerPushToken)
                }
            }
        }.onFailure {
            updatePushStatus("FCM unavailable: " + messageOf(it))
            cachedPushToken?.let(::registerPushToken)
        }
        settings.getString("push.relay", null)?.let { registerPushToken(it, relay = true) }
        if (selectedId == null) {
            conversations.firstOrNull()?.let {
                selectedId = it.id
                viewModelScope.launch { loadConversation(it.id) }
            }
        } else {
            selectedId?.let { id -> viewModelScope.launch { loadConversation(id) } }
        }
        pendingConversationId?.let { target ->
            pendingConversationId = null
            openConversation(target)
        }
        refreshActiveCall()
        refreshPeerCallPresence()
    }

    /**
     * A ring is only delivered over the live socket. If the app was closed
     * while someone called, opening it used to show only the eventual missed
     * call log. Fetch the still-ringing call so the incoming-call UI appears.
     */
    fun refreshActiveCall() {
        if (phase != Phase.Ready || session == null) return
        viewModelScope.launch {
            var calls = runCatching { call<List<Call>>("call.active") }.getOrNull() ?: return@launch
            val myId = me ?: return@launch
            // A cold start has no local media session. If this account is still
            // marked joined, that is a ghost from a force-quit, an uninstall or
            // a lost call.end. Relinquish it so the room does not keep showing
            // us as a participant.
            if (!coldStartCallReconciled) {
                coldStartCallReconciled = true
                calls.firstOrNull { candidate ->
                    (candidate.status == "ringing" || candidate.status == "active") &&
                        candidate.participants.any { it.userId == myId && it.state == "joined" } &&
                        candidate.id != activeCall?.id && candidate.id != incomingCall?.id
                }?.let { orphan ->
                    runCatching { call<Call>("call.end", mapOf("id" to orphan.id)) }
                        .getOrNull()?.let { updated ->
                            calls = calls.map { if (it.id == updated.id) updated else it }
                            applyCallState(updated)
                        }
                }
            }
            // Reconcile every live room, including rooms that belong to this
            // conversation but are being carried by another device. Calls are
            // still never auto-joined; only invitations are restored.
            ongoingCalls = calls
                .filter { it.status == "ringing" || it.status == "active" }
                .associateBy { it.conversationId }
            activeCall?.let { local ->
                calls.firstOrNull { it.id == local.id }?.let { activeCall = it }
            }
            if (activeCall != null || incomingCall != null) return@launch
            // Never auto-join an ongoing room after a cold start. The server
            // keeps it joinable for a few minutes, but rejoining is a manual
            // Call press. Only a still-ringing invitation is restored.
            val mine = calls.firstOrNull { candidate ->
                candidate.status == "ringing" &&
                    candidate.initiatorId != myId &&
                    candidate.participants.any { it.userId == myId && it.state == "invited" }
            } ?: return@launch
            if (activeCall == null && incomingCall == null && callStatus == "idle") {
                recordCallVersion(mine)
                incomingCall = mine
                callStatus = "ringing"
                callRevision++
                scheduleIncomingTimeout(mine.id)
            }
        }
    }

    /**
     * Reconcile the backend participant row with the live room after a socket
     * reconnect or app resume. A stale `left` row is rejoined explicitly; it
     * must never be turned into a brand-new call.
     */
    fun syncActiveCallWithServer() {
        val local = activeCall ?: return
        if (callStatus == "reconnecting" || callStatus == "failed") {
            retryCall()
            return
        }
        viewModelScope.launch {
            val calls = runCatching { call<List<Call>>("call.active") }.getOrNull() ?: return@launch
            val live = calls.firstOrNull { it.id == local.id }
            if (live == null) {
                if (activeCall?.id == local.id) {
                    clearCallState(notifyServer = false)
                    error = "This call has ended."
                }
                return@launch
            }
            val mine = live.participants.firstOrNull { it.userId == me }?.state
            if (mine == "joined") {
                recordCallVersion(live)
                if (activeCall?.id == live.id) {
                    activeCall = live
                    rememberOngoing(live)
                    maybePlayJoinSound(live)
                    callRevision++
                }
                return@launch
            }
            if (mine != "left" && mine != null) {
                if (activeCall?.id == local.id) {
                    clearCallState(notifyServer = false)
                    error = "This call has ended."
                }
                return@launch
            }
            val rejoined = runCatching {
                call<Call>("call.rejoin", mapOf("id" to live.id))
            }.getOrNull()
            if (rejoined == null) {
                if (activeCall?.id == local.id) {
                    clearCallState(notifyServer = false)
                    error = "This call has ended."
                }
            } else {
                recordCallVersion(rejoined)
                activeCall = rejoined
                rememberOngoing(rejoined)
                maybePlayJoinSound(rejoined)
                callRevision++
            }
        }
    }

    private fun showInAppBanner(message: Message) {
        val app = getApplication<Application>() as? app.veil.mobile.VeilApplication ?: return
        if (!app.isForeground || message.conversationId == selectedId) return
        val conversation = conversations.firstOrNull { it.id == message.conversationId } ?: return
        val sender = conversation.members.firstOrNull { it.id == message.senderId }
        val reply = message.replyTo?.let { id ->
            messages[message.conversationId]?.firstOrNull { it.id == id }
        }
        val replyText = reply?.let {
            it.body.text ?: it.body.caption ?: it.attachments.firstOrNull()?.filename
        }
        val body = message.body.text?.takeIf { it.isNotBlank() }
            ?: message.body.caption?.takeIf { it.isNotBlank() }
            ?: message.attachments.firstOrNull()?.let { attachment ->
                when {
                    attachment.isImage -> "Photo"
                    attachment.isVideo -> "Video"
                    attachment.isAudio -> "Voice message"
                    else -> attachment.filename
                }
            }
            ?: "New message"
        inAppBanner = InAppBanner(
            conversationId = message.conversationId,
            senderName = sender?.displayName ?: conversation.displayTitle(me),
            avatarUrl = sender?.avatarUrl,
            body = body,
            replyTo = replyText,
        )
        bannerJob?.cancel()
        bannerJob = viewModelScope.launch {
            delay(5_000)
            inAppBanner = null
        }
    }

    fun dismissInAppBanner() {
        bannerJob?.cancel()
        inAppBanner = null
    }

    fun openInAppBanner() {
        val target = inAppBanner ?: return
        dismissInAppBanner()
        openConversation(target.conversationId)
    }

    /**
     * Refresh the participant states of the active call. `call.state` events
     * cover the normal path, but a missed event must not make the UI decide
     * that the other person never joined and show the "alone" screen.
     */
    fun refreshCallSummary() {
        val id = activeCall?.id ?: return
        viewModelScope.launch {
            runCatching { call<Call>("call.get", mapOf("id" to id)) }.onSuccess { updated ->
                if (activeCall?.id == id && acceptsCallState(updated)) {
                    activeCall = updated
                    maybePlayJoinSound(updated)
                    callRevision++
                }
            }
        }
    }

    fun receiptStatus(conversation: Conversation, message: Message): String? {
        if (message.senderId != me || message.deletedAt != null) return null
        val seq = message.seq.toLongOrNull() ?: return null
        val read = conversation.peerLastReadSeq.toLongOrNull() ?: 0L
        if (read >= seq) return "Seen"
        val delivered = conversation.peerLastDeliveredSeq.toLongOrNull() ?: 0L
        return if (delivered >= seq) "Delivered" else "Sent"
    }

    /** A live room for this DM, whether or not this device joined it. */
    fun ongoingCall(conversationId: String): Call? {
        val call = ongoingCalls[conversationId] ?: return null
        if (call.status != "ringing" && call.status != "active") return null
        // A stale/dormant room whose last participant left must not keep a
        // ticking "Ongoing Call" card on screen.
        return call.takeIf { c -> c.participants.any { it.state == "joined" } }
    }

    /** Derive green "in a call" status from the authoritative participants. */
    fun isUserInCall(userId: String): Boolean {
        if (peerCalls[userId]?.inCall == true) return true
        val local = activeCall
        if (local != null && local.status == "active" &&
            local.participants.any { it.userId == userId && it.state == "joined" }
        ) {
            return true
        }
        return ongoingCalls.values.any { call ->
            call.status == "active" &&
                call.participants.any { it.userId == userId && it.state == "joined" }
        }
    }

    private fun applyPeerCallPresence(presence: CallPresence) {
        if (presence.userId == me) return
        val current = peerCalls[presence.userId]
        if (current != null) {
            if (current.callId == presence.callId) {
                if (presence.version < current.version) return
            } else {
                val old = current.updatedAt?.let { runCatching { Instant.parse(it) }.getOrNull() }
                val fresh = presence.updatedAt?.let { runCatching { Instant.parse(it) }.getOrNull() }
                if (old != null && fresh != null && fresh.isBefore(old)) return
            }
        }
        peerCalls = if (presence.inCall) {
            peerCalls + (presence.userId to presence)
        } else {
            peerCalls - presence.userId
        }
    }

    /**
     * Refresh peer call indicators after launch or a socket reconnect. Only a
     * successful response clears stale entries.
     */
    fun refreshPeerCallPresence() {
        if (phase != Phase.Ready || session == null) return
        viewModelScope.launch {
            val list = runCatching { call<List<CallPresence>>("call.presence") }.getOrNull() ?: return@launch
            val ids = list.map { it.userId }.toSet()
            peerCalls = peerCalls.filterKeys { it in ids }
            list.forEach(::applyPeerCallPresence)
        }
    }

    private fun rememberOngoing(call: Call) {
        if (call.status != "ringing" && call.status != "active") return
        ongoingCalls = ongoingCalls + (call.conversationId to call)
    }

    private fun forgetOngoing(call: Call) {
        if (ongoingCalls[call.conversationId]?.id == call.id) {
            ongoingCalls = ongoingCalls - call.conversationId
        }
    }

    fun setAppForeground(active: Boolean) {
        VeilLog.d("app.foreground", "active" to active, "call" to activeCall?.id, "status" to callStatus)
        appForeground = active
        updatePresence()
        if (active) {
            selectedId?.let { id -> viewModelScope.launch { markRead(id) } }
            refreshPeerCallPresence()
            syncActiveCallWithServer()
            // Returning from the MediaProjection permission sheet can leave
            // the camera capture session paused. Re-open it once the activity
            // is actually resumed; the track and renderer stay untouched.
            if (activeCall != null && cameraEnabled) {
                val manager = callManager
                if (manager != null) {
                    viewModelScope.launch {
                        runCatching {
                            withContext(manager.dispatcher) { manager.refreshVideoCapture() }
                        }
                    }
                }
            }
        }
    }

    private fun updatePresence() {
        if (phase != Phase.Ready || session == null || !realtimeConnected) {
            presenceJob?.cancel()
            presenceJob = null
            return
        }
        val state = if (appForeground) "active" else "background"
        if (presenceState != state || appForeground) {
            presenceState = state
            sendRealtimeFrame(JSONObject().put("t", "presence").put("state", state))
        }
        presenceJob?.cancel()
        presenceJob = null
        if (!appForeground) return
        presenceJob = viewModelScope.launch {
            while (isActive) {
                delay(20_000)
                if (!appForeground || !realtimeConnected || session == null) continue
                sendRealtimeFrame(JSONObject().put("t", "presence").put("state", "active"))
            }
        }
    }

    private fun sendRealtimeFrame(frame: JSONObject) {
        viewModelScope.launch(Dispatchers.IO) {
            runCatching { requireCore().raw("realtime.send", mapOf("frame" to frame)) }
        }
    }

    private fun sendDelivered(conversationId: String, seq: String) {
        if (!realtimeConnected || seq.toLongOrNull() == null) return
        sendRealtimeFrame(
            JSONObject()
                .put("t", "delivered")
                .put("conversationId", conversationId)
                .put("upToSeq", seq),
        )
    }

    fun refreshConversations() {
        if (session == null) return
        viewModelScope.launch {
            runCatching { call<List<Conversation>>("chat.list") }.onSuccess {
                conversations = sort(it)
                if (selectedId != null && conversations.none { c -> c.id == selectedId }) selectedId = null
            }
        }
    }

    fun select(conversation: Conversation) {
        if (selectedId != conversation.id) {
            selectedId?.let { drafts[it] = draft }
            selectedId = conversation.id
            draft = drafts[conversation.id] ?: ""
            replyingTo = null
            editing = null
        }
        if (messages[conversation.id] == null) {
            viewModelScope.launch { loadConversation(conversation.id) }
        } else {
            viewModelScope.launch { markRead(conversation.id) }
        }
    }

    fun clearSelection() {
        selectedId?.let { drafts[it] = draft }
        selectedId = null
        draft = ""
        replyingTo = null
        editing = null
    }

    fun loadConversation(id: String) {
        if (loadingConversation == id) return
        viewModelScope.launch {
            loadingConversation = id
            try {
                val result = call<OpenResult>("chat.open", mapOf("conversationId" to id, "limit" to 500))
                mergeHistory(id, result.messages)
                hasMore = hasMore + (id to result.hasMore)
                result.conversation?.let(::replaceConversation)
                result.messages.lastOrNull()?.let { sendDelivered(id, it.seq) }
                if (appForeground) markRead(id)
            } catch (failure: Throwable) {
                error = messageOf(failure)
            } finally {
                loadingConversation = null
            }
            // Everything else arrives in the background, so opening a DM shows
            // its whole history without a "load earlier" tap.
            var guard = 0
            while (hasMore[id] == true && guard < 6 && selectedId == id) {
                guard += 1
                delay(120)
                val before = messages[id]?.firstOrNull()?.seq ?: break
                val page = runCatching {
                    call<MessagePage>("chat.older", mapOf("conversationId" to id, "before" to before, "limit" to 500))
                }.getOrNull() ?: break
                mergeHistory(id, page.messages)
                hasMore = hasMore + (id to page.hasMore)
                if (!page.hasMore || page.messages.isEmpty()) break
            }
        }
    }

    private fun mergeHistory(id: String, incoming: List<Message>) {
        if (incoming.isEmpty()) return
        val merged = ((messages[id] ?: emptyList()) + incoming)
            .associateBy { it.id }
            .values
            .sortedBy { it.seq.toLongOrNull() ?: 0L }
        messages = messages + (id to merged)
    }

    fun loadOlder(id: String) {
        if (hasMore[id] != true || loadingConversation == id) return
        val before = messages[id]?.firstOrNull()?.seq ?: return
        viewModelScope.launch {
            loadingConversation = id
            try {
                val page = call<MessagePage>("chat.older", mapOf("conversationId" to id, "before" to before, "limit" to 60))
                val merged = ((messages[id] ?: emptyList()) + page.messages).associateBy { it.id }.values
                messages = messages + (id to merged.sortedBy { it.seq.toLongOrNull() ?: 0L })
                hasMore = hasMore + (id to page.hasMore)
            } catch (failure: Throwable) {
                error = messageOf(failure)
            } finally {
                loadingConversation = null
            }
        }
    }

    fun sendDraft() {
        val id = selectedId ?: return
        val text = draft.trim()
        if (text.isEmpty()) return
        val clientId = UUID.randomUUID().toString()
        val target = replyingTo
        val attachmentTarget = replyingAttachmentId
        replyingTo = null
        replyingAttachmentId = null
        // Show the bubble immediately; the server response replaces this
        // temporary row by clientId. This makes sending feel instant even on a
        // slow mobile connection and allows several messages in a row.
        val optimistic = Message(
            id = "local-" + clientId,
            seq = Long.MAX_VALUE.toString(),
            conversationId = id,
            senderId = me,
            clientId = clientId,
            type = "text",
            body = MessageBody(text = text, replyAttachmentId = attachmentTarget),
            replyTo = target?.id,
            createdAt = Instant.now().toString(),
        )
        if (selectedId == id) draft = ""
        insert(optimistic)
        viewModelScope.launch {
            sendText(text, id, clientId, optimistic, target?.id, attachmentTarget)
        }
    }

    private suspend fun sendText(
        text: String,
        conversationId: String,
        clientId: String = UUID.randomUUID().toString(),
        optimistic: Message? = null,
        replyToId: String? = null,
        replyAttachmentId: String? = null,
    ) {
        sendingCount += 1
        try {
            val message = call<Message>(
                "message.send",
                mapOf(
                    "clientId" to clientId,
                    "conversationId" to conversationId,
                    "type" to "text",
                    "body" to mapOf("text" to text, "replyAttachmentId" to replyAttachmentId),
                    "replyTo" to replyToId,
                ),
            )
            insert(message)
            markRead(conversationId)
        } catch (failure: Throwable) {
            optimistic?.let { removeMessage(it) }
            if (draft.isBlank()) draft = text
            error = messageOf(failure)
        } finally {
            sendingCount = (sendingCount - 1).coerceAtLeast(0)
        }
    }

    /**
     * Sends every picked item as ONE message. The bubble appears immediately
     * with local previews; uploads run in the native core so the composer never
     * blocks and the X on the bubble can abort the transfer.
     */
    private class PendingItem(
        val localId: String,
        var file: File?,
        var filename: String,
        var mime: String,
        var kind: String,
        var width: Int? = null,
        var height: Int? = null,
        var durationMs: Long? = null,
        var attempts: Int = 0,
        var uploadedId: String? = null,
        var cancelled: Boolean = false,
    )

    private class PendingSend(
        val clientId: String,
        val conversationId: String,
        var caption: String,
        var replyTo: String?,
        val replyAttachmentId: String?,
        val items: MutableList<PendingItem> = mutableListOf(),
        var sending: Boolean = false,
    )

    private val pendingSends = mutableMapOf<String, PendingSend>()

    /**
     * Sends every picked item as ONE message. The bubble appears instantly and
     * each attachment uploads on its own, with its own spinner, cancel and
     * retry. The message is delivered once every remaining attachment is up.
     */
    fun sendAttachments(items: List<OutgoingAttachment>, caption: String = "", replyTo: Message? = null) {
        if (items.isEmpty()) return
        if (items.size > MAX_ATTACHMENTS) {
            error = "You can attach up to $MAX_ATTACHMENTS files per message."
            return
        }
        val conversationId = selectedId ?: return
        val clientId = UUID.randomUUID().toString()
        val attachmentTarget = replyingAttachmentId
        val optimistic = Message(
            id = "local-" + clientId,
            seq = Long.MAX_VALUE.toString(),
            conversationId = conversationId,
            senderId = me,
            clientId = clientId,
            type = when {
                items.all { it.kind == "image" } -> "image"
                items.all { it.kind == "video" } -> "video"
                items.all { it.kind == "audio" } -> "audio"
                else -> "file"
            },
            body = MessageBody(
                caption = caption.trim().ifBlank { null },
                replyAttachmentId = attachmentTarget,
            ),
            attachments = items.mapIndexed { index, item ->
                Attachment(
                    id = "local-$clientId-$index",
                    kind = item.kind,
                    filename = item.filename,
                    mime = "",
                    bytes = item.size ?: 0L,
                    width = null,
                    height = null,
                    durationMs = null,
                    url = item.uri.toString(),
                    sha256 = null,
                )
            },
            replyTo = replyTo?.id,
            createdAt = Instant.now().toString(),
        )
        this.replyingTo = null
        this.replyingAttachmentId = null
        insert(optimistic)

        val pending = PendingSend(clientId, conversationId, caption.trim(), replyTo?.id, attachmentTarget)
        pendingSends[clientId] = pending
        items.forEachIndexed { index, item ->
            pending.items.add(PendingItem("local-$clientId-$index", null, item.filename, "", item.kind))
        }
        uploads = uploads + pending.items.associate { it.localId to UploadState(it.localId, clientId) }

        viewModelScope.launch {
            val app = getApplication<Application>()
            val resolver = app.contentResolver
            items.forEachIndexed { index, item ->
                val target = pending.items.getOrNull(index) ?: return@forEachIndexed
                try {
                    val name = item.filename.replace('/', '_').replace('\\', '_').take(80)
                    target.filename = name
                    target.mime = resolver.getType(item.uri) ?: mimeFromName(name) ?: when (item.kind) {
                        "image" -> "image/jpeg"
                        "video" -> "video/mp4"
                        "audio" -> "audio/mp4"
                        else -> "application/octet-stream"
                    }
                    val upload = File(app.cacheDir, "$clientId-$index-$name")
                    // Photos are downscaled to 1600 px and re-encoded before
                    // upload; everything else is copied byte-for-byte.
                    val prepared = withContext(Dispatchers.IO) {
                        AttachmentPrep.prepare(app, item.uri, item.kind, target.mime, upload, name)
                    }
                    target.file = prepared.file
                    target.filename = prepared.filename
                    target.mime = prepared.mime
                    val media = withContext(Dispatchers.IO) {
                        if (prepared.width != null && prepared.height != null) {
                            Triple(prepared.width, prepared.height, null)
                        } else {
                            mediaDimensions(item.uri, item.kind)
                        }
                    }
                    target.width = media.first
                    target.height = media.second
                    target.durationMs = media.third
                } catch (failure: Throwable) {
                    uploads = uploads + (target.localId to UploadState(target.localId, clientId, messageOf(failure)))
                }
            }
            startSend(pending)
        }
    }

    /**
     * Uploads every attachment and posts the message in one Rust command. The
     * previous design uploaded each file separately and waited for an event
     * per file before sending; a single dropped event left the message stuck
     * as a local bubble forever. This path either returns a real message or a
     * concrete error, and `cancelUpload` still aborts in-flight transfers.
     */
    private fun startSend(send: PendingSend) {
        if (send.sending) return
        if (send.items.any { it.file == null || it.cancelled }) return
        send.sending = true
        uploads = uploads + send.items.associate {
            it.localId to UploadState(it.localId, send.clientId, cancellable = false)
        }
        viewModelScope.launch {
            try {
                // Synchronous on purpose: the whole upload+send runs inside one
                // Rust call, so a missed WebSocket event can no longer leave the
                // message stranded as a local bubble (the old per-file event
                // flow and the fire-and-forget uploadMany variant both did).
                val attachments = send.items.map { item ->
                    mapOf(
                        "path" to item.file!!.absolutePath,
                        "filename" to item.filename,
                        "mime" to item.mime,
                        "kind" to item.kind,
                        "width" to item.width,
                        "height" to item.height,
                        "durationMs" to item.durationMs,
                    )
                }
                // Large phone videos can take a long time on mobile data. The
                // Rust core already has its own 2-hour transport timeout and a
                // cancel flag, so keep this only as a last-resort watchdog.
                val message = withTimeoutOrNull(30 * 60_000) {
                    call<Message>(
                        "message.uploadMany",
                        mapOf(
                            "conversationId" to send.conversationId,
                            "clientId" to send.clientId,
                            "caption" to send.caption,
                            "replyTo" to send.replyTo,
                            "replyAttachmentId" to send.replyAttachmentId,
                            "attachments" to attachments,
                        ),
                    )
                } ?: throw IllegalStateException("Upload timed out. Try again.")
                uploads = uploads - send.items.map { it.localId }.toSet()
                send.items.forEach { it.file?.delete() }
                pendingSends.remove(send.clientId)
                insert(message)
            } catch (failure: Throwable) {
                send.sending = false
                val text = messageOf(failure)
                uploads = uploads + send.items.associate {
                    it.localId to UploadState(it.localId, send.clientId, text)
                }
                error = text
            }
        }
    }

    fun cancelAttachment(clientId: String, localId: String) {
        val send = pendingSends[clientId] ?: return
        if (send.sending) return
        val item = send.items.firstOrNull { it.localId == localId } ?: return
        item.cancelled = true
        item.file?.delete()
        send.items.remove(item)
        uploads = uploads - localId
        removeAttachment(clientId, localId)
        if (send.items.isEmpty()) {
            removeMessageByClientId(clientId)
            pendingSends.remove(clientId)
        } else {
            send.sending = false
            startSend(send)
        }
    }

    fun retryAttachment(clientId: String, localId: String) {
        val send = pendingSends[clientId] ?: return
        val item = send.items.firstOrNull { it.localId == localId } ?: return
        if (item.file == null) return
        send.sending = false
        uploads = uploads + (item.localId to UploadState(item.localId, clientId))
        startSend(send)
    }

    /** Pixel size and duration so bubbles can size themselves exactly. */
    private fun mediaDimensions(uri: Uri, kind: String): Triple<Int?, Int?, Long?> {
        val app = getApplication<Application>()
        return try {
            when (kind) {
                "image" -> {
                    val bounds = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    app.contentResolver.openInputStream(uri)?.use { android.graphics.BitmapFactory.decodeStream(it, null, bounds) }
                    Triple(bounds.outWidth.takeIf { it > 0 }, bounds.outHeight.takeIf { it > 0 }, null)
                }
                "video", "audio" -> {
                    val retriever = android.media.MediaMetadataRetriever()
                    try {
                        if (uri.scheme == "file") retriever.setDataSource(uri.path) else retriever.setDataSource(app, uri)
                        val w = retriever.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull()
                        val h = retriever.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull()
                        val d = retriever.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
                        Triple(w, h, d)
                    } finally {
                        runCatching { retriever.release() }
                    }
                }
                else -> Triple(null, null, null)
            }
        } catch (_: Throwable) {
            Triple(null, null, null)
        }
    }

    private fun removeAttachment(clientId: String, localId: String) {
        val message = selectedMessages.firstOrNull { it.clientId == clientId } ?: return
        val remaining = message.attachments.filterNot { it.id == localId }
        replaceMessage(message.copy(attachments = remaining))
    }

    private fun replaceAttachment(clientId: String, localId: String, attachment: Attachment) {
        val message = selectedMessages.firstOrNull { it.clientId == clientId } ?: return
        val updated = message.attachments.map { if (it.id == localId) attachment else it }
        replaceMessage(message.copy(attachments = updated))
    }

    fun reply(message: Message, attachment: Attachment? = null) {
        editing = null
        replyingTo = message
        replyingAttachmentId = attachment?.id
    }

    fun cancelReply() {
        replyingTo = null
        replyingAttachmentId = null
    }

    fun startEdit(message: Message) {
        if (message.senderId != me || message.attachments.isNotEmpty()) return
        replyingTo = null
        replyingAttachmentId = null
        editing = message
        draft = message.body.text.orEmpty()
    }

    fun cancelEdit() {
        editing = null
        draft = ""
    }

    fun submitEdit(text: String) {
        val message = editing ?: return
        val value = text.trim()
        if (value.isEmpty()) return
        val conversationId = message.conversationId
        editing = null
        if (selectedId == conversationId) draft = ""
        viewModelScope.launch {
            runCatching { call<Message>("message.edit", mapOf("id" to message.id, "text" to value)) }
                .onSuccess { replaceMessage(it) }
                .onFailure { error = messageOf(it) }
        }
    }

    suspend fun sendAttachment(uri: Uri, kind: String, caption: String = ""): Boolean {
        val conversationId = selectedId ?: return false
        if (isUploading) return false
        isUploading = true
        var temp: File? = null
        return try {
            val resolver = getApplication<Application>().contentResolver
            // file:// URIs (voice notes, share intents) have no ContentProvider,
            // so displayName() and getType() return null. Falling back to the
            // literal "attachment" made every Android voice note upload as an
            // extension-less octet-stream file, which recipients could not play.
            val name = (displayName(uri) ?: uri.lastPathSegment?.substringAfterLast('/') ?: "attachment")
                .replace('/', '_').replace('\\', '_')
            val mime = resolver.getType(uri) ?: mimeFromName(name) ?: when (kind) {
                "image" -> "image/jpeg"
                "video" -> "video/mp4"
                "audio" -> "audio/mp4"
                else -> "application/octet-stream"
            }
            val upload = File(getApplication<Application>().cacheDir, UUID.randomUUID().toString() + "-" + name)
            temp = upload
            withContext(Dispatchers.IO) {
                resolver.openInputStream(uri)?.use { input ->
                    upload.outputStream().use { output -> input.copyTo(output) }
                } ?: throw IllegalStateException("That file could not be opened")
            }
            val message = withTimeoutOrNull(10 * 60_000) {
                call<Message>(
                    "message.upload",
                    mapOf(
                        "conversationId" to conversationId,
                        "path" to upload.absolutePath,
                        "filename" to name,
                        "mime" to mime,
                        "kind" to kind,
                        "caption" to caption.trim(),
                        "clientId" to UUID.randomUUID().toString(),
                    ),
                )
            } ?: throw IllegalStateException("Upload timed out. Try again.")
            insert(message)
            markRead(conversationId)
                true
        } catch (failure: Throwable) {
            error = messageOf(failure)
            false
        } finally {
            isUploading = false
            temp?.delete()
        }
    }

    fun uploadAvatar(uri: Uri) {
        if (avatarUploading) return
        viewModelScope.launch {
            avatarUploading = true
            var temp: File? = null
            try {
                val resolver = getApplication<Application>().contentResolver
                val name = (displayName(uri) ?: "avatar.jpg").replace('/', '_').replace('\\', '_')
                val mime = resolver.getType(uri)?.takeIf { it.startsWith("image/") } ?: "image/jpeg"
                val upload = File(getApplication<Application>().cacheDir, UUID.randomUUID().toString() + "-" + name)
                temp = upload
                withContext(Dispatchers.IO) {
                    resolver.openInputStream(uri)?.use { input ->
                        upload.outputStream().use { output -> input.copyTo(output) }
                    } ?: throw IllegalStateException("That photo could not be opened")
                }
                val user = call<User>(
                    "profile.avatar",
                    mapOf("path" to upload.absolutePath, "filename" to name, "mime" to mime),
                )
                session?.let { current ->
                    val updated = current.copy(user = user)
                    session = updated
                    store.saveSession(updated)
                }
                conversations = conversations.map { conversation ->
                    conversation.copy(members = conversation.members.map { if (it.id == user.id) user else it })
                }
            } catch (failure: Throwable) {
                error = messageOf(failure)
            } finally {
                avatarUploading = false
                temp?.delete()
            }
        }
    }

    /** Resolves a social link to a playable file through the cobalt instance. */
    suspend fun resolveEmbed(url: String): EmbedInfo? {
        embedCache[url]?.let { cached -> return cached }
        val result = runCatching {
            val raw = callJson<JsonElement>("embed.resolve", JSONObject().put("url", url))
            val json = JSONObject(raw.toString())
            if (json.optString("status") != "ok") null else EmbedInfo(
                url = json.optString("url"),
                title = json.optString("filename").ifBlank { url },
            )
        }.getOrNull()
        embedCache[url] = result
        return result
    }

    suspend fun mediaPath(attachment: Attachment): String? {
        mediaCache[attachment.id]?.let { path -> if (File(path).exists()) return path }
        return runCatching {
            val path = callJson<MediaPath>("media.download", JSONObject(serial.encodeToString(attachment))).path
            mediaCache[attachment.id] = path
            path
        }.getOrNull()
    }

    suspend fun updateProfile(displayName: String?, username: String?): Boolean = try {
        val user = call<User>(
            "profile.update",
            mapOf("displayName" to displayName, "username" to username),
        )
        applyProfile(user)
        true
    } catch (failure: Throwable) {
        error = messageOf(failure)
        false
    }

    fun changeNotifyMessages(enabled: Boolean) {
        settings.edit().putBoolean("notify.messages", enabled).apply()
        notifyMessages = enabled
        syncRealtimeService()
    }

    fun changeNotifyCalls(enabled: Boolean) {
        settings.edit().putBoolean("notify.calls", enabled).apply()
        notifyCalls = enabled
        syncRealtimeService()
    }

    fun changeNotifySound(enabled: Boolean) {
        settings.edit().putBoolean("notify.sound", enabled).apply()
        notifySound = enabled
    }

    fun changePhoneCalls(enabled: Boolean) {
        settings.edit().putBoolean("phone.calls", enabled).apply()
        phoneCalls = enabled
    }

    fun changeCallQuality(value: String) {
        settings.edit().putString("veil.perf.callQuality", value).apply()
        callQuality = value
        applyPerformanceSettings()
    }

    fun changeScreenQuality(value: String) {
        settings.edit().putString("veil.perf.screenQuality", value).apply()
        screenQuality = value
        applyPerformanceSettings()
    }

    fun changePerformanceMode(value: String) {
        settings.edit().putString("veil.perf.mode", value).apply()
        performanceMode = value
        applyPerformanceSettings()
    }

    fun changePushRelay(value: String) {
        val trimmed = value.trim()
        settings.edit().putString("push.relay", trimmed).apply()
        pushRelay = trimmed
        if (trimmed.isNotEmpty()) registerPushToken(trimmed, relay = true)
    }

    /**
     * Register either the FCM token or a user-supplied ntfy/Bark relay. Both
     * survive process death; the relay also works when Firebase credentials
     * are unavailable on the self-hosted API.
     */
    fun registerPushToken(token: String, relay: Boolean = false) {
        if (token.isBlank()) return
        VeilLog.d("push.token", "relay" to relay, "len" to token.length)
        // Older builds could accidentally store a relay URL in push.token.
        val isRelay = relay || token.startsWith("http://") || token.startsWith("https://")
        settings.edit().putString(if (isRelay) "push.relay" else "push.token", token).apply()
        if (session == null) return
        viewModelScope.launch {
            val result = withContext(Dispatchers.IO) {
                runCatching {
                    requireCore().raw(
                        "push.register",
                        mapOf("token" to token, "platform" to if (isRelay) "unknown" else "android"),
                    )
                }
            }
            result.onSuccess {
                updatePushStatus(if (isRelay) "Relay registered" else "FCM registered")
                VeilLog.d("push.registered", "relay" to isRelay)
            }.onFailure {
                updatePushStatus("Push registration failed: " + messageOf(it))
                VeilLog.e("push.register.failed", it)
            }
        }
    }

    private fun updatePushStatus(value: String) {
        pushStatus = value
        settings.edit().putString("push.status", value).apply()
    }

    private fun syncRealtimeService() {
        // Notifications use FCM so they work even when the process is killed.
        // Do not keep a data-sync foreground service alive as a fallback.
        RealtimeService.stop(getApplication())
    }

    private fun notificationManager(): android.app.NotificationManager? =
        getApplication<Application>().getSystemService(android.app.NotificationManager::class.java)

    private fun channelBlocked(channelId: String): Boolean {
        val manager = notificationManager() ?: return true
        if (!manager.areNotificationsEnabled()) {
            VeilLog.w("notify.blocked", "reason" to "notifications_disabled")
            return true
        }
        if (Build.VERSION.SDK_INT >= 30 && manager.areNotificationsPaused()) {
            VeilLog.w("notify.blocked", "reason" to "paused")
            return true
        }
        val channel = manager.getNotificationChannel(channelId)
        if (channel != null && channel.importance == android.app.NotificationManager.IMPORTANCE_NONE) {
            VeilLog.w("notify.blocked", "reason" to "channel", "id" to channelId)
            return true
        }
        return false
    }

    private fun canNotify(): Boolean {
        val app = getApplication<Application>()
        if (Build.VERSION.SDK_INT >= 33 &&
            androidx.core.content.ContextCompat.checkSelfPermission(app, android.Manifest.permission.POST_NOTIFICATIONS) !=
            android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            VeilLog.w("notify.blocked", "reason" to "permission")
            return false
        }
        val enabled = notificationManager()?.areNotificationsEnabled() == true
        if (!enabled) VeilLog.w("notify.blocked", "reason" to "notifications_disabled")
        return enabled
    }

    private fun ensureChannel(channelId: String, name: String, sound: Boolean) {
        if (Build.VERSION.SDK_INT < 26) return
        val manager = notificationManager() ?: return
        val channel = android.app.NotificationChannel(channelId, name, android.app.NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Messages and calls that need your attention"
            enableVibration(sound)
            setShowBadge(true)
            lockscreenVisibility = android.app.Notification.VISIBILITY_PRIVATE
            if (!sound) setSound(null, null)
        }
        manager.createNotificationChannel(channel)
    }

    private fun notifyIncoming(message: Message) {
        if (!notifyMessages) {
            VeilLog.d("notify.skip", "reason" to "setting_off", "id" to message.id)
            return
        }
        if (!canNotify()) return
        // The app is open: use the in-app UI, not a system notification.
        if ((getApplication<Application>() as? app.veil.mobile.VeilApplication)?.isForeground == true) {
            VeilLog.d("notify.skip", "reason" to "foreground", "id" to message.id)
            return
        }
        val marker = "notified." + message.id
        if (settings.getBoolean(marker, false)) {
            VeilLog.d("notify.skip", "reason" to "duplicate", "id" to message.id)
            return
        }
        val app = getApplication<Application>()
        val channelId = if (notifySound) "messages-v2" else "messages-v2-silent"
        ensureChannel(channelId, "Messages", notifySound)
        if (channelBlocked(channelId)) return
        val conversation = conversations.firstOrNull { it.id == message.conversationId }
        val sender = conversation?.members?.firstOrNull { it.id == message.senderId }
        val title = sender?.displayName ?: conversation?.displayTitle(me) ?: "Veil"
        val body = message.body.text
            ?: message.body.caption
            ?: when {
                message.attachments.any { it.isAudio } -> "Voice message"
                message.attachments.any { it.isVideo } -> "Video"
                message.attachments.any { it.isImage } -> "Photo"
                message.attachments.isNotEmpty() -> "Attachment"
                else -> "New message"
            }
        val launch = app.packageManager.getLaunchIntentForPackage(app.packageName) ?: return
        launch.putExtra("conversationId", message.conversationId)
        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val pending = android.app.PendingIntent.getActivity(
            app,
            message.conversationId.hashCode(),
            launch,
            android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE,
        )
        val replyIntent = Intent(app, ReplyReceiver::class.java)
            .putExtra("conversationId", message.conversationId)
            .putExtra("messageId", message.id)
        val replyPending = android.app.PendingIntent.getBroadcast(
            app,
            ("reply-" + message.id).hashCode(),
            replyIntent,
            android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_MUTABLE,
        )
        val remoteInput = androidx.core.app.RemoteInput.Builder("text")
            .setLabel("Reply to $title")
            .build()
        val replyAction = androidx.core.app.NotificationCompat.Action.Builder(
            android.R.drawable.ic_menu_send,
            "Reply",
            replyPending,
        ).addRemoteInput(remoteInput).setAllowGeneratedReplies(true).build()
        val largeIcon = runCatching {
            android.graphics.BitmapFactory.decodeResource(app.resources, R.mipmap.ic_launcher)
        }.getOrNull()
        val notification = androidx.core.app.NotificationCompat.Builder(
            app,
            if (notifySound) "messages-v2" else "messages-v2-silent",
        )
            .setSmallIcon(R.drawable.ic_stat_veil)
            .setLargeIcon(largeIcon)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(androidx.core.app.NotificationCompat.BigTextStyle().bigText(body))
            .setContentIntent(pending)
            .addAction(replyAction)
            .setAutoCancel(true)
            .setWhen(System.currentTimeMillis())
            .setShowWhen(true)
            // A retried FCM delivery for the same message must update the same
            // notification silently, not alert a second time.
            .setOnlyAlertOnce(true)
            .setPriority(androidx.core.app.NotificationCompat.PRIORITY_MAX)
            .setCategory(androidx.core.app.NotificationCompat.CATEGORY_MESSAGE)
            .setDefaults(if (notifySound) android.app.Notification.DEFAULT_ALL else 0)
            .setGroup("veil-messages")
            .setGroupAlertBehavior(androidx.core.app.NotificationCompat.GROUP_ALERT_CHILDREN)
            .build()
        // One notification per message, not one per conversation. Reusing the
        // conversation id silently replaced the old notification, so only the
        // first message ever produced a heads-up banner and dismissing it made
        // later messages appear to stop.
        notificationManager()?.notify(("msg-" + message.id).hashCode(), notification)
        VeilLog.d(
            "notify.posted", "id" to message.id, "conversation" to message.conversationId,
            "sound" to notifySound, "title" to title,
        )
        settings.edit().putBoolean(marker, true).apply()
    }

    /**
     * Warms Coil's memory + disk cache for the photos in a conversation. Rows
     * are composed lazily, so without this the first image below the fold only
     * starts downloading when it scrolls into view.
     */
    fun prefetchImages(messages: List<Message>, limit: Int = 24) {
        val context = getApplication<Application>()
        val loader = context.imageLoader
        messages.asReversed().asSequence()
            .flatMap { it.attachments.asSequence() }
            .filter { it.isImage && it.url.startsWith("http") }
            .take(limit)
            .forEach { attachment ->
                loader.enqueue(
                    coil.request.ImageRequest.Builder(context)
                        .data(attachment.url)
                        .build(),
                )
            }
    }

    /** Warms avatars for the conversation list before the rows paint. */
    fun prefetchAvatars() {
        val context = getApplication<Application>()
        val loader = context.imageLoader
        val urls = LinkedHashSet<String>()
        session?.user?.avatarUrl?.let(urls::add)
        conversations.forEach { conversation ->
            conversation.avatarUrl?.let(urls::add)
            conversation.members.forEach { member -> member.avatarUrl?.let(urls::add) }
        }
        urls.forEach { url -> loader.enqueue(coil.request.ImageRequest.Builder(context).data(url).build()) }
    }

    fun notifyTyping() {
        val id = selectedId ?: return
        val now = System.currentTimeMillis()
        if (now - lastTypingSent < 2200) return
        lastTypingSent = now
        viewModelScope.launch {
            runCatching { call<JsonElement>("chat.typing", mapOf("conversationId" to id)) }
        }
    }

    fun search(term: String) {
        val query = term.trim()
        if (query.length < 2) {
            searchUsers = emptyList()
            searchHits = emptyList()
            isSearching = false
            return
        }
        searchJob?.cancel()
        searchJob = viewModelScope.launch {
            val job = coroutineContext[Job]
            isSearching = true
            try {
                coroutineScope {
                    val people = async { runCatching { call<List<User>>("users.search", mapOf("query" to query)) }.getOrDefault(emptyList()) }
                    val hits = async { runCatching { call<List<SearchHit>>("search.messages", mapOf("query" to query)) }.getOrDefault(emptyList()) }
                    val userResults = people.await()
                    val hitResults = hits.await()
                    if (!isActive) return@coroutineScope
                    searchUsers = userResults.filter { it.id != me }
                    searchHits = hitResults.filter { hit -> conversations.any { it.id == hit.conversationId } }
                }
            } finally {
                if (searchJob == job) isSearching = false
            }
        }
    }

    fun startDirect(user: User) {
        viewModelScope.launch {
            runCatching { call<Conversation>("chat.createDirect", mapOf("userId" to user.id)) }.onSuccess { conversation ->
                if (conversations.none { it.id == conversation.id }) conversations = listOf(conversation) + conversations
                select(conversation)
            }.onFailure { error = messageOf(it) }
        }
    }

    fun openConversation(id: String) {
        // A notification can launch the process before the saved session has
        // been restored. Remember the destination instead of dropping it.
        if (session == null || phase != Phase.Ready) {
            pendingConversationId = id
            return
        }
        conversations.firstOrNull { it.id == id }?.let { select(it); return }
        viewModelScope.launch {
            runCatching { call<List<Conversation>>("chat.list") }.onSuccess { list ->
                conversations = sort(list)
                conversations.firstOrNull { it.id == id }?.let { select(it) }
            }
        }
    }

    fun deleteMessage(message: Message) {
        if (message.senderId != me) return
        viewModelScope.launch {
            runCatching { call<Message>("message.delete", mapOf("id" to message.id)) }.onSuccess(::replaceMessage).onFailure {
                error = messageOf(it)
            }
        }
    }

    fun loadArchiveStatus() {
        if (session == null) return
        viewModelScope.launch {
            archiveStatus = runCatching { call<ArchiveStatus>("archive.status") }.getOrNull()
        }
    }

    fun signOut() {
        viewModelScope.launch {
            runCatching { call<JsonElement>("auth.logout") }
            store.clearSession()
            clearLocalSession()
            phase = Phase.SignedOut
        }
    }

    fun startVoiceRecording(): Boolean {
        if (isRecording || isUploading) return false
        val recorder = VoiceRecorder(getApplication())
        if (!recorder.start()) return false
        voiceRecorder = recorder
        isRecording = true
        recordingSeconds = 0
        recordingTimer?.cancel()
        recordingTimer = viewModelScope.launch {
            while (isRecording) {
                delay(1000)
                recordingSeconds += 1
            }
        }
        return true
    }

    fun stopVoiceRecording(send: Boolean): File? {
        if (!isRecording) return null
        isRecording = false
        recordingTimer?.cancel()
        recordingTimer = null
        val file = voiceRecorder?.stop()
        voiceRecorder = null
        recordingSeconds = 0
        if (send && file != null && file.length() > 0) {
            sendVoiceFile(file)
            return null
        }
        return file?.takeIf { it.length() > 0 }
    }

    fun sendVoiceFile(file: File) {
        viewModelScope.launch {
            if (!sendAttachment(Uri.fromFile(file), "audio")) {
                error = "Voice message could not be sent."
            }
            file.delete()
        }
    }

    fun cancelVoiceRecording(): File? = stopVoiceRecording(false)


    private fun scheduleCallReconnect() {
        if (activeCall == null || callReconnectJob != null) return
        if (callStatus == "connected" && callManager?.mediaConnected == true) {
            callReconnectAttempts = 0
            return
        }
        if (callReconnectAttempts >= 3) {
            callStatus = "failed"
            callError = "Network has failed. Please check your connection."
            return
        }
        val attempt = callReconnectAttempts
        val delayMs = if (callStatus == "reconnecting" && attempt == 0) 3_500L else 1_200L * (attempt + 1)
        callReconnectAttempts += 1
        callReconnectJob = viewModelScope.launch {
            delay(delayMs)
            callReconnectJob = null
            if (activeCall == null) return@launch
            reconnectCall()
        }
    }

    private fun reconnectCall() {
        val local = activeCall ?: return
        if (reconnectInFlight) return
        // A retry timer that fired after a successful recovery must not tear
        // down a healthy media session.
        if (callStatus == "connected" && callManager?.mediaConnected == true) {
            callReconnectJob?.cancel()
            callReconnectJob = null
            callReconnectAttempts = 0
            return
        }
        reconnectInFlight = true
        viewModelScope.launch {
            try {
                callStatus = "reconnecting"
                callError = null
                callRevision++
                // Refresh the participant row before rebuilding media. If the
                // socket outage made the server mark us left, rejoin the same
                // room instead of reconnecting as a ghost participant.
                val calls = runCatching { call<List<Call>>("call.active") }.getOrNull()
                val live = calls?.firstOrNull { it.id == local.id }
                if (calls != null && live == null) {
                    if (activeCall?.id == local.id) {
                        clearCallState(notifyServer = false)
                        error = "This call has ended."
                    }
                    return@launch
                }
                if (live != null) {
                    val mine = live.participants.firstOrNull { it.userId == me }?.state
                    if (mine == "joined") {
                        recordCallVersion(live)
                        activeCall = live
                    } else if (mine == "left" || mine == null) {
                        val rejoined = call<Call>("call.rejoin", mapOf("id" to live.id))
                        recordCallVersion(rejoined)
                        activeCall = rejoined
                        rememberOngoing(rejoined)
                    } else {
                        clearCallState(notifyServer = false)
                        error = "This call has ended."
                        return@launch
                    }
                }
                if (activeCall == null) return@launch
                val callId = activeCall?.id ?: local.id
                val mode = activeCall?.mode ?: local.mode
                val servers = iceServersFor(callId)
                val manager = ensureCallManager()
                manager.prepare()
                // The call may have been ended while the token/ICE lookup was
                // in flight. Never start media for a room the user has left.
                if (activeCall?.id != callId) return@launch
                val provider = activeCall?.provider ?: local.provider
                val p2pPeer = activeCall?.participants?.firstOrNull { it.userId != me }?.userId
                withContext(manager.dispatcher) {
                    manager.connect(
                        callId, mode == "video", servers, notifyServer = false,
                        p2p = provider == "mesh", peerId = p2pPeer,
                    )
                }
            } catch (failure: Throwable) {
                callError = messageOf(failure)
                callStatus = "reconnecting"
                scheduleCallReconnect()
            } finally {
                reconnectInFlight = false
            }
        }
    }

    fun retryCall() {
        callReconnectJob?.cancel()
        callReconnectJob = null
        callReconnectAttempts = 0
        if (activeCall == null) {
            callStatus = "idle"
            callError = null
            return
        }
        callStatus = "reconnecting"
        reconnectCall()
    }

    private fun recordCallVersion(call: Call) {
        callVersions[call.id] = maxOf(callVersions[call.id] ?: -1L, call.version)
    }

    private fun acceptsCallState(call: Call): Boolean {
        val known = callVersions[call.id] ?: -1L
        if (call.version < known) return false
        callVersions[call.id] = call.version
        return true
    }

    private fun maybePlayJoinSound(call: Call?) {
        if (call == null) {
            soundCallId = null
            knownJoinedCallUsers = emptySet()
            return
        }
        val joined = call.participants.filter { it.state == "joined" }.map { it.userId }.toSet()
        if (soundCallId != call.id) {
            // Seed the room as already heard when it first appears (including
            // a call restored after a cold start). Only a later transition is
            // a genuine join that deserves a chime.
            soundCallId = call.id
            knownJoinedCallUsers = joined
            return
        }
        val newcomers = joined - knownJoinedCallUsers
        knownJoinedCallUsers = joined
        if (call.status == "active" && newcomers.isNotEmpty()) {
            runCatching { SoundEffects.callJoined(getApplication<Application>()) }
        }
    }

    private fun applyCallState(call: Call) {
        if (!acceptsCallState(call)) return
        val myId = me ?: return
        val mineState = call.participants.firstOrNull { it.userId == myId }?.state
        // The live-room card is for everyone in the conversation, including
        // someone who declined or hung up on this device while the other
        // person is still connected. Track it before the local dismiss guard.
        if (call.status == "ringing" || call.status == "active") {
            rememberOngoing(call)
        } else if (call.status == "ended" || call.status == "declined" ||
            call.status == "missed" || call.status == "cancelled"
        ) {
            forgetOngoing(call)
        }
        if (call.id in ignoredCallIds) return
        if (mineState == "missed") {
            if (incomingCall?.id == call.id) {
                incomingTimeoutJob?.cancel()
                incomingCall = null
                if (activeCall == null) callStatus = "idle"
                cancelCallNotification(call.id)
                callRevision++
            }
            return
        }
        if (call.provider == "mesh" &&
            call.participants.any { it.userId != myId && it.state == "joined" }
        ) {
            callManager?.startP2POffer()
        }
        val departed = mineState == "left" || mineState == "declined"
        when (call.status) {
            "ringing" -> {
                if (departed) return
                if (call.initiatorId == myId) {
                    // A ringing room initiated by this account on another
                    // device must not open a media-less call screen here.
                    if (activeCall?.id == call.id) {
                        activeCall = call
                        if (callStatus == "idle" || callStatus == "starting" || callStatus == "ringing") {
                            callStatus = "connecting"
                        }
                        maybePlayJoinSound(call)
                        callRevision++
                    }
                } else if (activeCall == null && mineState == "invited") {
                    incomingCall = call
                    callStatus = "ringing"
                    callMinimized = false
                    callRevision++
                    scheduleIncomingTimeout(call.id)
                }
            }
            "active" -> {
                // The hang-up state also reaches the person who just left, so
                // never let it resurrect their call screen.
                if (departed) return
                incomingTimeoutJob?.cancel()
                if (activeCall?.id == call.id) {
                    activeCall = call
                    maybePlayJoinSound(call)
                } else if (incomingCall?.id == call.id) {
                    // Accepted on another device: dismiss the local ringer
                    // without creating a call screen that has no media session.
                    incomingCall = null
                    callMinimized = false
                    if (activeCall == null) callStatus = "idle"
                    cancelCallNotification(call.id)
                }
                callRevision++
            }
            "ended", "declined", "missed", "cancelled" -> {
                incomingTimeoutJob?.cancel()
                callReconnectJob?.cancel()
                callReconnectJob = null
                callReconnectAttempts = 0
                if (activeCall?.id == call.id) {
                    clearCallState(notifyServer = false)
                }
                if (incomingCall?.id == call.id) {
                    incomingCall = null
                    if (activeCall == null) callStatus = "idle"
                    cancelCallNotification(call.id)
                    callRevision++
                }
            }
        }
    }

    fun startCall(mode: String, forceApp: Boolean = false) {
        val conversation = selectedConversation ?: return
        if (activeCall != null || callStatus != "idle") return
        if (phoneCalls && mode == "audio" && !forceApp) {
            val number = conversation.peer(me)?.username?.trim()
            if (number != null && Regex("^\\+?[0-9]{6,}$").matches(number)) {
                val app = getApplication<Application>()
                // With CALL_PHONE the system phone app places the call
                // directly; otherwise ACTION_DIAL still opens the dialer with
                // the number filled in. Both are fully free system calls.
                val direct = ContextCompat.checkSelfPermission(app, Manifest.permission.CALL_PHONE) ==
                    PackageManager.PERMISSION_GRANTED
                runCatching {
                    app.startActivity(
                        Intent(if (direct) Intent.ACTION_CALL else Intent.ACTION_DIAL, Uri.parse("tel:$number"))
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                    )
                }
                return
            }
        }
        callError = null
        callStatus = "starting"
        VeilLog.d("call.start", "conversation" to conversation.id, "mode" to mode)
        viewModelScope.launch {
            pendingCallEnd?.join()
            val call = try {
                withTimeoutOrNull(20_000) {
                    callLifecycle.withLock {
                        call<Call>(
                            "call.start",
                            mapOf("conversationId" to conversation.id, "mode" to mode),
                        )
                    }
                }
            } catch (failure: Throwable) {
                val message = messageOf(failure)
                callError = message
                callStatus = "idle"
                error = message
                return@launch
            }
            if (call == null) {
                callStatus = "idle"
                error = "The call server did not respond."
                return@launch
            }
            recordCallVersion(call)
            ignoredCallIds.remove(call.id)
            rememberOngoing(call)
            activeCall = call
            callMinimized = false
            maybePlayJoinSound(call)
            callRevision++
            CallService.start(
                getApplication(),
                conversation.displayTitle(me),
                call.mode == "video",
            )
            if (call.provider != "sfu" && call.provider != "mesh") {
                runCatching { call<Call>("call.end", mapOf("id" to call.id)) }
                clearCallState()
                error = "This server has no media server configured, so native calls cannot connect."
                return@launch
            }
            runCatching {
                micEnabled = true
                cameraEnabled = call.mode == "video"
                screenSharing = false
                callStatus = "connecting"
                val servers = iceServersFor(call.id)
                // Initialize WebRTC only now, on the main thread, so a broken
                // native library cannot take down app startup. The peer
                // connections and camera sessions then run on the dedicated
                // Looper thread WebRTC expects.
                val manager = ensureCallManager()
                manager.prepare()
                withContext(manager.dispatcher) {
                    manager.connect(
                        call.id, call.mode == "video", servers,
                        p2p = call.provider == "mesh",
                        peerId = call.participants.firstOrNull { it.userId != me }?.userId,
                    )
                }
            }.onFailure { failure ->
                val message = messageOf(failure)
                callError = message
                callStatus = "reconnecting"
                scheduleCallReconnect()
            }
        }
    }

    private fun scheduleIncomingTimeout(callId: String) {
        incomingTimeoutJob?.cancel()
        incomingTimeoutJob = viewModelScope.launch {
            delay(35_000)
            if (incomingCall?.id == callId) {
                incomingCall = null
                if (activeCall == null) callStatus = "idle"
                callRevision++
                cancelCallNotification(callId)
            }
        }
    }

    fun acceptCall() {
        incomingTimeoutJob?.cancel()
        val call = incomingCall ?: return
        if (callStatus == "connecting") return
        callError = null
        callStatus = "connecting"
        viewModelScope.launch {
            val accepted = try {
                withTimeoutOrNull(20_000) {
                    callLifecycle.withLock {
                        call<Call>("call.accept", mapOf("id" to call.id))
                    }
                }
            } catch (failure: Throwable) {
                val message = messageOf(failure)
                callError = message
                callStatus = "idle"
                incomingCall = null
                error = message
                return@launch
            }
            if (accepted == null) {
                callStatus = "idle"
                incomingCall = null
                error = "The call server did not respond."
                return@launch
            }
            // A decline tapped while `accept` was in flight is newer intent.
            if (accepted.id in ignoredCallIds) {
                incomingCall = null
                if (activeCall == null) callStatus = "idle"
                return@launch
            }
            recordCallVersion(accepted)
            ignoredCallIds.remove(accepted.id)
            rememberOngoing(accepted)
            incomingCall = null
            activeCall = accepted
            callMinimized = false
            maybePlayJoinSound(accepted)
            callRevision++
            CallService.start(
                getApplication(),
                conversations.firstOrNull { it.id == accepted.conversationId }?.displayTitle(me) ?: "Veil call",
                accepted.mode == "video",
            )
            runCatching {
                micEnabled = true
                cameraEnabled = accepted.mode == "video"
                screenSharing = false
                val servers = iceServersFor(accepted.id)
                val manager = ensureCallManager()
                manager.prepare()
                withContext(manager.dispatcher) {
                    manager.connect(
                        accepted.id, accepted.mode == "video", servers,
                        p2p = accepted.provider == "mesh",
                        peerId = accepted.participants.firstOrNull { it.userId != me }?.userId,
                    )
                }
            }.onFailure { failure ->
                callError = messageOf(failure)
                callStatus = "reconnecting"
                scheduleCallReconnect()
            }
        }
    }

    fun declineCall() {
        incomingTimeoutJob?.cancel()
        val call = incomingCall ?: return
        ignoredCallIds.add(call.id)
        incomingCall = null
        callStatus = "idle"
        callError = null
        callRevision++
        cancelCallNotification(call.id)
        // Stop the local UI immediately. The server rejection is best-effort;
        // a slow/expired token must never leave a ringing call on screen.
        viewModelScope.launch {
            withTimeoutOrNull(15_000) {
                callLifecycle.withLock {
                    runCatching { call<Call>("call.reject", mapOf("id" to call.id)) }
                }
            }
        }
    }

    /**
     * User removed the app task. Tear down local media and close the realtime
     * socket without sending `call.end`: the server's disconnect grace keeps
     * the room dormant and rejoinable, but the user must intentionally press
     * Call to return.
     */
    fun disconnectForAppClose() {
        val call = activeCall ?: return
        ignoredCallIds.add(call.id)
        clearCallState(notifyServer = true)
        pendingCallEnd?.cancel()
        pendingCallEnd = null
        viewModelScope.launch(Dispatchers.IO) {
            runCatching { requireCore().raw("realtime.disconnect", emptyMap<String, Any?>()) }
        }
        RealtimeService.stop(getApplication())
    }

    fun endCall() {
        val call = activeCall ?: incomingCall
        if (call == null) {
            // A call that failed before it became active still has a status
            // screen; let the hang-up button dismiss it.
            clearCallState()
            return
        }
        ignoredCallIds.add(call.id)
        cancelCallNotification(call.id)
        // Hang up locally first so the call screen/audio stop immediately even
        // if the server request hangs or the access token expired. Server-side
        // mutations are serialized so a new call cannot race this leave.
        clearCallState()
        pendingCallEnd = viewModelScope.launch {
            withTimeoutOrNull(15_000) {
                callLifecycle.withLock {
                    // call.end is idempotent; retry transient API/DB failures
                    // so a dropped request cannot leave a ghost joined row.
                    for (attempt in 0..2) {
                        val result = runCatching { call<Call>("call.end", mapOf("id" to call.id)) }
                        if (result.isSuccess) {
                            result.getOrNull()?.let(::applyCallState)
                            break
                        }
                        if (attempt < 2) delay(500)
                    }
                }
            }
        }
    }

    fun toggleMicrophone() {
        val next = !micEnabled
        micEnabled = next
        viewModelScope.launch { runCatching { callManager?.setMicrophone(next) }.onFailure { callError = messageOf(it) } }
    }

    fun toggleCamera() {
        val next = !cameraEnabled
        cameraEnabled = next
        if (next) {
            val app = getApplication<Application>()
            val title = selectedConversation?.displayTitle(me) ?: "Veil call"
            // Extend the foreground service with the camera type when the
            // camera is enabled after an audio-only call started.
            CallService.start(app, title, video = true, screen = screenSharing)
        }
        viewModelScope.launch {
            runCatching {
                callManager?.let { manager ->
                    withContext(manager.dispatcher) { manager.setCamera(next) }
                }
            }
                .onFailure {
                    cameraEnabled = false
                    callError = messageOf(it)
                }
        }
    }

    fun switchCamera() {
        runCatching { callManager?.switchCamera() }
    }

    fun toggleScreenShare(permissionData: Intent? = null) {
        val next = !screenSharing
        if (next && permissionData == null) {
            callError = "Screen capture permission was not granted."
            return
        }
        val app = getApplication<Application>()
        val title = selectedConversation?.displayTitle(me) ?: "Veil call"
        val video = activeCall?.mode == "video"
        if (next) {
            // MediaProjection requires the foreground service to include that
            // type before the capture starts; adding it only for a call start
            // made Android 14 kill ordinary calls with a SecurityException.
            CallService.start(app, title, video, screen = true)
        }
        viewModelScope.launch {
            // Wait until onStartCommand has actually entered the foreground with
            // the mediaProjection type. A fixed delay was racy on slower OEM
            // builds, and MediaProjectionManager throws if the FGS is not ready.
            if (next) {
                var waited = 0
                while (!CallService.isForegroundReady() && waited < 2_000) {
                    delay(50)
                    waited += 50
                }
                delay(40)
            }
            runCatching {
                val changed = callManager?.let { manager ->
                    withContext(manager.dispatcher) { manager.setScreenShare(next, permissionData) }
                } ?: false
                if (!changed) throw IllegalStateException("Screen sharing could not start on this device.")
                screenSharing = next
                callRevision++
                if (!next) {
                    if (activeCall != null) CallService.start(app, title, video, screen = false)
                    else CallService.stop(app)
                }
            }.onFailure {
                callError = messageOf(it)
                if (next) {
                    if (activeCall != null) CallService.start(app, title, video, screen = false)
                    else CallService.stop(app)
                }
            }
        }
    }

    fun applyPerformanceSettings() {
        val manager = callManager ?: return
        viewModelScope.launch {
            runCatching { withContext(manager.dispatcher) { manager.applyPerformanceSettings() } }
        }
    }

    fun clearError() { error = null }

    fun clearCallError() { callError = null }

    fun videoTracks(): List<CallManager.RemoteVideo> = callManager?.remoteVideos ?: emptyList()

    fun hasRemoteAudio(): Boolean = callManager?.hasRemoteAudio == true

    fun isRemoteScreenSharing(): Boolean = callManager?.remoteScreenSharing == true

    fun localCameraTrack(): VideoTrack? {
        val manager = callManager
        val track = manager?.localVideo
        VeilLog.d(
            "call.local",
            "manager" to System.identityHashCode(manager),
            "local" to track?.id(),
            "camera" to cameraEnabled,
        )
        return track
    }

    private fun cancelCallNotification(callId: String) {
        notificationManager()?.cancel(("call-" + callId).hashCode())
    }

    private fun clearCallState(notifyServer: Boolean = true) {
        incomingTimeoutJob?.cancel()
        callReconnectJob?.cancel()
        callReconnectJob = null
        callReconnectAttempts = 0
        maybePlayJoinSound(null)
        activeCall?.let { cancelCallNotification(it.id) }
        incomingCall?.let { cancelCallNotification(it.id) }
        CallService.stop(getApplication())
        callManager?.disconnect(notifyServer)
        activeCall = null
        incomingCall = null
        callStatus = "idle"
        callError = null
        callMinimized = false
        micEnabled = true
        cameraEnabled = false
        screenSharing = false
        callRevision++
    }

    private fun clearLocalSession() {
        ignoredCallIds.clear()
        callVersions.clear()
        peerCalls = emptyMap()
        pendingCallEnd?.cancel()
        pendingCallEnd = null
        cancelVoiceRecording()?.delete()
        session = null
        conversations = emptyList()
        messages = emptyMap()
        hasMore = emptyMap()
        selectedId = null
        draft = ""
        drafts.clear()
        searchUsers = emptyList()
        searchHits = emptyList()
        archiveStatus = null
        typingJobs.values.forEach { it.cancel() }
        typingJobs.clear()
        typingIds = emptySet()
        onlineUserIds = emptySet()
        searchJob?.cancel()
        searchJob = null
        isSearching = false
        sendingCount = 0
        isUploading = false
        mediaCache.clear()
        lastTypingSent = 0L
        realtimeConnected = false
        clearCallState()
        ongoingCalls = emptyMap()
        RealtimeService.stop(getApplication())
    }

    private suspend fun markRead(id: String) {
        val conversation = conversations.firstOrNull { it.id == id } ?: return
        if (conversation.latestSeq == "0" || conversation.lastReadSeq == conversation.latestSeq) {
            if (conversation.unreadCount != 0) replaceConversation(conversation.with(unreadCount = 0))
            return
        }
        runCatching {
            call<JsonElement>("chat.read", mapOf("conversationId" to id, "upToSeq" to conversation.latestSeq))
            replaceConversation(conversation.with(unreadCount = 0, lastReadSeq = conversation.latestSeq))
        }
    }

    private suspend fun handleEvent(text: String) {
        val objectValue = runCatching { JSONObject(text) }.getOrNull() ?: return
        val name = objectValue.optString("event")
        val data = objectValue.optJSONObject("data") ?: JSONObject()
        when (name) {
            "message.new", "message.ack" -> decode<MessageFrame>(data)?.message?.let { message ->
                insert(message)
                if (message.senderId != me && message.type != "call" && message.deletedAt == null) {
                    // The socket still delivers while the process is alive.
                    // Posting here is what makes notifications work in the
                    // background even if FCM delivery is delayed or unavailable.
                    notifyIncoming(message)
                    showInAppBanner(message)
                }
            }
            "message.updated" -> decode<MessageFrame>(data)?.message?.let(::replaceMessage)
            "read" -> {
                val conversationId = data.optString("conversationId")
                val userId = data.optString("userId")
                val seq = data.optString("upToSeq")
                if (conversationId.isNotBlank() && userId != me && seq.isNotBlank()) {
                    applyPeerCursor(conversationId, seq, read = true)
                }
            }
            "delivered" -> {
                val conversationId = data.optString("conversationId")
                val userId = data.optString("userId")
                val seq = data.optString("upToSeq")
                if (conversationId.isNotBlank() && userId != me && seq.isNotBlank()) {
                    applyPeerCursor(conversationId, seq, read = false)
                }
            }
            "typing" -> {
                val id = data.optString("conversationId")
                val userId = data.optString("userId")
                if (id.isNotBlank() && userId != me) {
                    if (data.optString("state") == "start") {
                        typingIds = typingIds + id
                        typingJobs[id]?.cancel()
                        typingJobs[id] = viewModelScope.launch {
                            delay(3500)
                            typingIds = typingIds - id
                            typingJobs.remove(id)
                        }
                    } else {
                        typingIds = typingIds - id
                        typingJobs.remove(id)?.cancel()
                    }
                }
            }
            "session.updated" -> decode<ServerSession>(data)?.let { updated ->
                session = updated
                store.saveSession(updated)
            }
            "profile.updated" -> {
                val user = decode<ProfileFrame>(data)?.user
                if (user != null) applyProfile(user)
            }
            "call.ring" -> decode<CallFrame>(data)?.call?.let { call ->
                // A deliberate re-invite into the same still-running room must
                // ring even if this device declined that room earlier.
                if (call.status == "ringing" &&
                    call.participants.firstOrNull { it.userId == me }?.state == "invited"
                ) {
                    ignoredCallIds.remove(call.id)
                }
                applyCallState(call)
            }
            "call.signal" -> callManager?.handleSignalFrame(data)
            "call.state" -> decode<CallFrame>(data)?.call?.let(::applyCallState)
            "call.presence" -> decode<CallPresence>(data)?.let(::applyPeerCallPresence)
            "upload.finished" -> {
                val uploadId = data.optString("uploadId")
                val send = pendingSends[uploadId]
                val message = data.optJSONObject("message")?.let { decode<Message>(it) }
                if (send != null && message != null) {
                    uploads = uploads - send.items.map { it.localId }.toSet()
                    send.items.forEach { it.file?.delete() }
                    pendingSends.remove(uploadId)
                    insert(message)
                } else if (send != null) {
                    send.sending = false
                    val reason = "Upload finished without a message"
                    uploads = uploads + send.items.associate { it.localId to UploadState(it.localId, uploadId, reason) }
                    error = reason
                }
            }
            "upload.failed" -> {
                val uploadId = data.optString("uploadId")
                val reason = data.optJSONObject("error")?.optString("message").orEmpty().ifBlank { "Upload failed" }
                val send = pendingSends[uploadId]
                if (send != null) {
                    send.sending = false
                    uploads = uploads + send.items.associate { it.localId to UploadState(it.localId, uploadId, reason) }
                    error = reason
                }
            }
            "upload.cancelled" -> {
                val uploadId = data.optString("uploadId")
                uploads = uploads - (pendingSends[uploadId]?.items?.map { it.localId }?.toSet() ?: emptySet<String>())
                pendingSends.remove(uploadId)
            }
            "session.expired" -> {
                store.clearSession()
                clearLocalSession()
                phase = Phase.SignedOut
                error = "Your session expired. Sign in again."
            }
            "presence" -> {
                val userId = data.optString("userId")
                if (userId.isNotBlank() && userId != me) {
                    onlineUserIds = if (data.optBoolean("online", false)) {
                        onlineUserIds + userId
                    } else {
                        peerCalls = peerCalls - userId
                        onlineUserIds - userId
                    }
                }
            }
            "realtime.connected" -> {
                realtimeConnected = true
                updatePresence()
                refreshConversations()
                refreshPeerCallPresence()
                if (activeCall != null) {
                    refreshCallSummary()
                    refreshActiveCall()
                    syncActiveCallWithServer()
                } else if (incomingCall == null) {
                    refreshActiveCall()
                }
            }
            "realtime.disconnected" -> {
                onlineUserIds = emptySet()
                realtimeConnected = false
                presenceJob?.cancel()
                presenceJob = null
                presenceState = null
            }
            "realtime.error" -> {
                onlineUserIds = emptySet()
                realtimeConnected = false
                if (data.optString("message").isNotBlank()) error = data.optString("message")
            }
        }
    }

    private inline fun <reified T> decode(data: JSONObject): T? =
        runCatching { serial.decodeFromString<T>(data.toString()) }.getOrNull()

    private fun applyProfile(user: User) {
        if (user.id == me) {
            val current = session
            if (current != null) {
                val updated = current.copy(user = user)
                session = updated
                store.saveSession(updated)
            }
        }
        conversations = conversations.map { conversation ->
            conversation.copy(
                members = conversation.members.map { member -> if (member.id == user.id) user else member },
            )
        }
    }

    private fun insert(message: Message) {
        val id = message.conversationId
        val current = messages[id] ?: emptyList()
        // Keep the sender's freshly prepared local preview when the server's
        // real message arrives. Replacing it with the signed remote URL made the
        // picture vanish into a download spinner on the sending device.
        val previous = message.clientId?.let { clientId ->
            current.firstOrNull { it.clientId == clientId }
        }
        val localUrls = previous?.attachments?.map { it.url }.orEmpty()
        val incoming = if (localUrls.isNotEmpty() && localUrls.size == message.attachments.size) {
            message.copy(attachments = message.attachments.mapIndexed { index, attachment ->
                val local = localUrls[index]
                if (local.startsWith("content://") || local.startsWith("file://") || local.startsWith("/")) {
                    attachment.copy(url = local)
                } else {
                    attachment
                }
            })
        } else {
            message
        }
        val merged = (current.filterNot { it.id == incoming.id || (incoming.clientId != null && it.clientId == incoming.clientId) } + incoming)
            .sortedBy { it.seq.toLongOrNull() ?: 0L }
        messages = messages + (id to merged)
        val index = conversations.indexOfFirst { it.id == id }
        if (index < 0) {
            refreshConversations()
            return
        }
        val conversation = conversations[index]
        val mine = incoming.senderId == me
        val local = incoming.id.startsWith("local-")
        val unread = if (selectedId == id || mine) 0 else conversation.unreadCount + 1
        val latest = if (local) conversation.latestSeq
            else maxOf(conversation.latestSeq.toLongOrNull() ?: 0L, incoming.seq.toLongOrNull() ?: 0L).toString()
        conversations = conversations.toMutableList().also {
            it[index] = conversation.with(lastMessage = incoming, unreadCount = unread, latestSeq = latest)
        }
        if (!mine && !local) sendDelivered(id, incoming.seq)
        if (selectedId == id && appForeground) viewModelScope.launch { markRead(id) }
    }

    private fun removeMessage(message: Message) {
        val list = messages[message.conversationId] ?: return
        val remaining = list.filterNot { it.id == message.id }
        messages = messages + (message.conversationId to remaining)
        val index = conversations.indexOfFirst { it.id == message.conversationId }
        if (index >= 0 && conversations[index].lastMessage?.id == message.id) {
            conversations = conversations.toMutableList().also {
                it[index] = it[index].with(lastMessage = remaining.lastOrNull())
            }
        }
    }

    private fun removeMessageById(id: String) {
        for ((conversationId, list) in messages) {
            if (list.none { it.id == id }) continue
            messages = messages + (conversationId to list.filterNot { it.id == id })
        }
    }

    private fun removeMessageByClientId(clientId: String) {
        for ((conversationId, list) in messages) {
            val hit = list.firstOrNull { it.clientId == clientId } ?: continue
            messages = messages + (conversationId to list.filterNot { it.id == hit.id })
            val index = conversations.indexOfFirst { it.id == conversationId }
            if (index >= 0 && conversations[index].lastMessage?.id == hit.id) {
                conversations = conversations.toMutableList().also {
                    it[index] = it[index].with(lastMessage = list.lastOrNull { m -> m.id != hit.id })
                }
            }
        }
    }

    private fun replaceMessage(message: Message) {
        if (message.deletedAt != null) {
            removeMessageById(message.id)
            return
        }
        val list = messages[message.conversationId] ?: return
        val index = list.indexOfFirst { it.id == message.id }
        if (index < 0) return
        messages = messages + (message.conversationId to list.toMutableList().also { it[index] = message })
        val ci = conversations.indexOfFirst { it.id == message.conversationId }
        if (ci >= 0 && conversations[ci].lastMessage?.id == message.id) {
            conversations = conversations.toMutableList().also { it[ci] = it[ci].with(lastMessage = message) }
        }
    }

    private fun applyPeerCursor(conversationId: String, seq: String, read: Boolean) {
        val index = conversations.indexOfFirst { it.id == conversationId }
        if (index < 0) return
        val current = conversations[index]
        val incoming = seq.toLongOrNull() ?: 0L
        val nextRead = if (read) maxOf(current.peerLastReadSeq.toLongOrNull() ?: 0L, incoming).toString()
            else current.peerLastReadSeq
        val nextDelivered = maxOf(
            current.peerLastDeliveredSeq.toLongOrNull() ?: 0L,
            incoming,
        ).toString()
        conversations = conversations.toMutableList().also {
            it[index] = current.with(peerLastReadSeq = nextRead, peerLastDeliveredSeq = nextDelivered)
        }
    }

    private fun replaceConversation(conversation: Conversation) {
        val index = conversations.indexOfFirst { it.id == conversation.id }
        conversations = if (index >= 0) {
            conversations.toMutableList().also { it[index] = conversation }
        } else {
            listOf(conversation) + conversations
        }
    }

    private fun sort(list: List<Conversation>): List<Conversation> =
        list.sortedByDescending { it.lastMessage?.createdAt ?: it.createdAt }

    private fun normalizedServer(): String {
        var value = serverUrl.trim()
        if (!value.startsWith("http://") && !value.startsWith("https://")) value = "https://$value"
        return value.trimEnd('/')
    }

    private fun mimeFromName(name: String): String? =
        when (name.substringAfterLast('.', "").lowercase()) {
            "png" -> "image/png"
            "jpg", "jpeg" -> "image/jpeg"
            "gif" -> "image/gif"
            "webp" -> "image/webp"
            "heic" -> "image/heic"
            "heif" -> "image/heif"
            "mp4", "m4v" -> "video/mp4"
            "mov" -> "video/quicktime"
            "webm" -> "video/webm"
            "mkv" -> "video/x-matroska"
            "3gp" -> "video/3gpp"
            "m4a", "aac" -> "audio/mp4"
            "mp3" -> "audio/mpeg"
            "ogg", "oga", "opus" -> "audio/ogg"
            "wav" -> "audio/wav"
            "flac" -> "audio/flac"
            "amr" -> "audio/amr"
            "weba" -> "audio/webm"
            "caf" -> "audio/x-caf"
            "pdf" -> "application/pdf"
            else -> null
        }

    private fun displayName(uri: Uri): String? {
        return runCatching {
            getApplication<Application>().contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (index >= 0) cursor.getString(index) else null
                } else null
            }
        }.getOrNull()
    }

    private fun messageOf(failure: Throwable): String = failure.message ?: "Something went wrong"

    override fun onCleared() {
        cancelVoiceRecording()?.delete()
        callManager?.disconnect()
        core?.close()
        core = null
        super.onCleared()
    }

    class Factory(private val application: Application) : ViewModelProvider.Factory {
        @Suppress("UNCHECKED_CAST")
        override fun <T : ViewModel> create(modelClass: Class<T>): T {
            if (modelClass.isAssignableFrom(AppModel::class.java)) return AppModel(application) as T
            throw IllegalArgumentException("Unknown ViewModel: ${modelClass.name}")
        }
    }
}
