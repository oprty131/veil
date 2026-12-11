package app.veil.mobile.ui

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.offset
import app.veil.mobile.ui.theme.VeilDanger
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.focus.FocusManager
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.ArrowUpward
import androidx.compose.material.icons.outlined.Call
import androidx.compose.material.icons.filled.CallEnd
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.outlined.Videocam
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.SmallFloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.abs
import kotlin.math.roundToInt
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.launch
import app.veil.mobile.core.Call
import app.veil.mobile.core.Conversation
import app.veil.mobile.core.Message
import app.veil.mobile.core.User
import app.veil.mobile.data.AppModel
import app.veil.mobile.data.Phase
import app.veil.mobile.ui.theme.VeilBackdrop
import app.veil.mobile.ui.theme.VeilBorder
import app.veil.mobile.ui.theme.VeilElevated
import app.veil.mobile.ui.theme.VeilMint
import app.veil.mobile.ui.theme.VeilMuted
import app.veil.mobile.ui.theme.VeilPanel
import app.veil.mobile.ui.theme.VeilText
import app.veil.mobile.ui.theme.VeilViolet
import kotlinx.coroutines.delay

@Composable
fun ChatScreen(model: AppModel) {
    var showSearch by remember { mutableStateOf(false) }
    var showSettings by remember { mutableStateOf(false) }
    val selected = model.selectedConversation

    BackHandler(enabled = selected != null) { model.clearSelection() }

    Box(Modifier.fillMaxSize().background(VeilBackdrop)) {
        AnimatedContent(
            targetState = selected,
            transitionSpec = {
                val enteringDetail = targetState != null
                (slideInHorizontally { width -> if (enteringDetail) width else -width / 3 } + fadeIn()) togetherWith
                    (slideOutHorizontally { width -> if (enteringDetail) -width / 3 else width } + fadeOut())
            },
            contentKey = { it?.id },
            label = "dm-navigation",
        ) { conversation ->
            if (conversation == null) {
                ConversationListScreen(
                    model = model,
                    onSearch = { showSearch = true },
                    onSettings = { showSettings = true },
                )
            } else {
                ConversationScreen(model = model, conversation = conversation)
            }
        }
    }

    if (showSearch) {
        SearchSheet(model = model, onDismiss = { showSearch = false })
    }
    if (showSettings) {
        SettingsSheet(model = model, onDismiss = { showSettings = false })
    }
}

@Composable
private fun ConversationListScreen(model: AppModel, onSearch: () -> Unit, onSettings: () -> Unit) {
    var filter by remember { mutableStateOf("") }
    LaunchedEffect(model.conversations.map { c -> c.avatarUrl to c.members.map { it.avatarUrl } }) {
        model.prefetchAvatars()
    }
    val shown = if (filter.isBlank()) model.conversations else model.conversations.filter {
        it.displayTitle(model.me).contains(filter, ignoreCase = true) ||
            (it.peer(model.me)?.username?.contains(filter, ignoreCase = true) == true)
    }

    Column(Modifier.fillMaxSize().statusBarsPadding()) {
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            VeilLogo(34.dp)
            Spacer(Modifier.width(11.dp))
            Column(Modifier.weight(1f)) {
                Text("VEIL", color = VeilText, fontSize = 15.sp, fontWeight = FontWeight.Bold, letterSpacing = 2.2.sp)
                Text("PRIVATE MESSAGES", color = VeilMuted, fontSize = 8.sp, letterSpacing = 1.2.sp)
            }
            IconButton(onClick = onSearch) {
                Icon(Icons.Outlined.Search, contentDescription = "Search", tint = VeilMuted)
            }
        }

        OutlinedTextField(
            value = filter,
            onValueChange = { filter = it },
            placeholder = { Text("Search conversations", fontSize = 12.sp, color = VeilMuted) },
            leadingIcon = { Icon(Icons.Outlined.Search, contentDescription = null, tint = VeilMuted, modifier = Modifier.size(17.dp)) },
            singleLine = true,
            shape = RoundedCornerShape(11.dp),
            modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp),
            colors = OutlinedTextFieldDefaults.colors(
                focusedContainerColor = Color.Black.copy(alpha = 0.18f),
                unfocusedContainerColor = Color.Black.copy(alpha = 0.18f),
                focusedBorderColor = VeilViolet.copy(alpha = 0.45f),
                unfocusedBorderColor = VeilBorder,
                focusedTextColor = VeilText,
                unfocusedTextColor = VeilText,
            ),
        )

        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 13.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            SectionLabel("Direct messages")
            Spacer(Modifier.weight(1f))
            Text("${model.conversations.size}", color = VeilMuted.copy(alpha = 0.7f), fontSize = 9.sp)
        }

        LazyColumn(
            modifier = Modifier.weight(1f).fillMaxWidth(),
            contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 8.dp, vertical = 2.dp),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            items(shown, key = { it.id }) { conversation ->
                ConversationRow(conversation, model) { model.select(conversation) }
            }
            if (shown.isEmpty()) {
                item {
                    Column(
                        modifier = Modifier.fillMaxWidth().padding(top = 48.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Text("No conversations yet", color = VeilMuted, fontSize = 13.sp)
                        Text(
                            "Tap search to start a direct message.",
                            color = VeilMuted.copy(alpha = 0.7f),
                            fontSize = 11.sp,
                        )
                    }
                }
            }
        }

        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(VeilPanel.copy(alpha = 0.85f))
                .navigationBarsPadding()
                .padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Avatar(
                name = model.currentUser?.displayName ?: "You",
                url = model.currentUser?.avatarUrl,
                size = 34.dp,
                online = model.realtimeConnected,
            )
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(model.currentUser?.displayName ?: "Signed in", color = VeilText, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                Text(
                    if (model.realtimeConnected) "Connected" else "Reconnecting",
                    color = if (model.realtimeConnected) VeilMint else VeilMuted,
                    fontSize = 9.sp,
                )
            }
            IconButton(onClick = onSettings) {
                Icon(Icons.Outlined.Settings, contentDescription = "Settings", tint = VeilMuted)
            }
        }
    }
}

@Composable
private fun ConversationRow(conversation: Conversation, model: AppModel, onClick: () -> Unit) {
    val title = conversation.displayTitle(model.me)
    val peer = conversation.peer(model.me)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(11.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 9.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Avatar(
            title,
            peer?.avatarUrl,
            40.dp,
            online = peer?.id?.let { model.onlineUserIds.contains(it) || model.isUserInCall(it) } == true,
        )
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    title,
                    color = VeilText,
                    fontSize = 14.sp,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                conversation.lastMessage?.let {
                    Text(VeilFormat.shortStamp(it.createdAt), color = VeilMuted.copy(alpha = 0.75f), fontSize = 9.sp)
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                val peerInCall = peer?.id?.let { model.isUserInCall(it) } == true
                Text(
                    if (peerInCall) "In a call"
                    else (if (conversation.lastMessage?.senderId == model.me) "You: " else "") +
                        VeilFormat.preview(conversation.lastMessage),
                    color = if (peerInCall) VeilMint
                    else if (conversation.unreadCount > 0) VeilText.copy(alpha = 0.82f)
                    else VeilMuted,
                    fontSize = 11.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (conversation.unreadCount > 0) {
                    Box(
                        modifier = Modifier
                            .size(18.dp)
                            .clip(CircleShape)
                            .background(VeilViolet),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            if (conversation.unreadCount > 99) "99+" else conversation.unreadCount.toString(),
                            color = Color(0xFF100A1C),
                            fontSize = 8.sp,
                            fontWeight = FontWeight.Bold,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun ConversationScreen(model: AppModel, conversation: Conversation) {
    val context = LocalContext.current
    val focusManager = LocalFocusManager.current
    var pendingMode by remember { mutableStateOf<String?>(null) }
    var confirmCallMode by remember { mutableStateOf<String?>(null) }
    var showDmSearch by remember(conversation.id) { mutableStateOf(false) }
    val permissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { grants ->
        val mode = pendingMode
        pendingMode = null
        // CALL_PHONE is optional: a denied CALL_PHONE still falls back to the
        // system dialer. Bluetooth routing is handled by Android itself, so we
        // no longer ask for Nearby devices when starting a call.
        val optional = setOf(Manifest.permission.CALL_PHONE)
        if (mode != null && grants.filterKeys { it !in optional }.values.all { it }) model.startCall(mode)
        else if (mode != null) model.error = "Microphone and camera access are needed for native calls."
    }
    fun requestCall(mode: String, forceApp: Boolean = false) {
        val numericPeer = conversation.peer(model.me)?.username?.trim()
            ?.matches(Regex("^\\+?[0-9]{6,}$")) == true
        val needed = buildList {
            if (!forceApp && model.phoneCalls && mode == "audio" && numericPeer) {
                // Direct system-phone calling. If the user declines this,
                // AppModel falls back to ACTION_DIAL, which still works.
                add(Manifest.permission.CALL_PHONE)
            } else {
                add(Manifest.permission.RECORD_AUDIO)
                if (mode == "video") add(Manifest.permission.CAMERA)
            }
        }.filter { ContextCompat.checkSelfPermission(context, it) != PackageManager.PERMISSION_GRANTED }
        if (needed.isEmpty()) model.startCall(mode, forceApp) else {
            pendingMode = mode
            permissionLauncher.launch(needed.toTypedArray())
        }
    }
    val messages = model.messages[conversation.id].orEmpty()
    val lastOutgoingId = messages.lastOrNull { it.senderId == model.me && it.deletedAt == null }?.id
    val listState = rememberLazyListState()
    var newBelow by remember(conversation.id) { mutableStateOf(0) }
    var showJump by remember(conversation.id) { mutableStateOf(false) }
    var atBottom by remember(conversation.id) { mutableStateOf(true) }
    var suppressJump by remember(conversation.id) { mutableStateOf(false) }
    var distanceFromBottom by remember(conversation.id) { mutableStateOf(0f) }
    val gestureScope = rememberCoroutineScope()
    var backDrag by remember(conversation.id) { mutableFloatStateOf(0f) }
    var backDragging by remember(conversation.id) { mutableStateOf(false) }
    val backOffset by animateFloatAsState(
        targetValue = backDrag,
        animationSpec = if (backDragging) androidx.compose.animation.core.snap() else spring(dampingRatio = 0.86f, stiffness = 650f),
        label = "dm-back-position",
    )
    val peer = conversation.peer(model.me)
    val title = conversation.displayTitle(model.me)
    val localCall = model.activeCall?.takeIf { it.conversationId == conversation.id }
    val ongoing = model.ongoingCall(conversation.id)
    val ongoingIsAudio = ongoing?.mode == "audio"
    val ongoingIsVideo = ongoing?.mode == "video"
    val peerInCall = peer?.id?.let { model.isUserInCall(it) } == true
    val callBusy = model.activeCall != null || model.incomingCall != null || model.callStatus != "idle"
    val inAnyCall = model.activeCall != null
    val callActive = inAnyCall
    val remoteCallActive = ongoing != null && !callActive
    val liveCall = ongoing ?: localCall
    LaunchedEffect(model.activeCall?.id, model.incomingCall?.id, ongoing?.id) {
        if (model.activeCall != null || model.incomingCall != null || ongoing != null) confirmCallMode = null
    }

    val density = LocalDensity.current
    val jumpShowPx = with(density) { 260.dp.toPx() }
    LaunchedEffect(listState, conversation.id) {
        val showAfter = jumpShowPx
        val hideBelow = with(density) { 64.dp.toPx() }
        val bottomSlop = with(density) { 28.dp.toPx() }
        // Index numbers alone are not scroll distance: one tall photo or voice
        // message can occupy several screens. Measure the real item heights as
        // they pass by, then sum everything hidden below the first visible row.
        val measuredHeights = mutableMapOf<Int, Int>()
        snapshotFlow {
            Triple(
                listState.layoutInfo,
                listState.firstVisibleItemIndex,
                listState.firstVisibleItemScrollOffset,
            )
        }.collect { (layout, firstIndex, firstOffset) ->
            layout.visibleItemsInfo.forEach { measuredHeights[it.index] = it.size }
            var hidden = 0
            var known = true
            for (index in 0 until firstIndex) {
                val size = measuredHeights[index]
                if (size == null) {
                    known = false
                    break
                }
                hidden += size
            }
            val distance = if (known) hidden + firstOffset else Int.MAX_VALUE
            distanceFromBottom = distance.toFloat()
            if (distance <= bottomSlop) {
                atBottom = true
                suppressJump = false
                if (showJump) showJump = false
                if (newBelow != 0) newBelow = 0
            } else {
                if (distance > hideBelow) atBottom = false
                if (!showJump && !suppressJump && distance >= showAfter) showJump = true
                else if (showJump && distance <= hideBelow) showJump = false
            }
        }
    }
    var lastSeenMessage by remember(conversation.id) { mutableStateOf<String?>(null) }
    LaunchedEffect(conversation.id, messages.lastOrNull()?.id) {
        // Load every visible video poster while the chat is open, not only
        // when the lazy row scrolls into view.
        val visibleWindow = (messages.takeLast(80) + messages.take(80))
            .distinctBy { it.id }
        VideoThumbnails.prefetch(
            visibleWindow.flatMap { message ->
                message.attachments
                    .filter { it.kind == "video" && it.url.startsWith("http") }
                    .map { it.url }
            },
        )
        // Warm the photos too, so scrolling down to a picture shows it instead
        // of a spinner that only starts downloading on first composition.
        model.prefetchImages(messages)
        val latest = messages.lastOrNull()?.id ?: return@LaunchedEffect
        val first = lastSeenMessage == null
        val nearBottom = atBottom
        val latestIsMine = messages.lastOrNull()?.senderId == model.me
        lastSeenMessage = latest
        // Sending always brings the new bubble into view. Incoming messages
        // follow only when the reader is already at the newest row.
        if (first) {
            newBelow = 0
            showJump = false
            atBottom = true
            listState.scrollToItem(0)
        } else if (nearBottom || latestIsMine) {
            suppressJump = true
            if (latestIsMine) atBottom = true
            newBelow = 0
            showJump = false
            listState.animateScrollToItem(0)
            gestureScope.launch {
                delay(450)
                suppressJump = false
            }
        } else {
            newBelow += 1
            // A new message only reveals the button once the reader is far
            // enough above the newest row to genuinely benefit from it.
            if (!showJump && !suppressJump && distanceFromBottom >= jumpShowPx) showJump = true
        }
    }

    Box(
        Modifier
            .fillMaxSize()
            .pointerInput(conversation.id) {
                val trigger = with(density) { 52.dp.toPx() }
                val edge = with(density) { 72.dp.toPx() }
                val slop = with(density) { 8.dp.toPx() }
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                    if (down.position.x > edge) return@awaitEachGesture
                    var dx = 0f
                    var dy = 0f
                    var locked = false
                    var abandoned = false
                    while (true) {
                        val event = awaitPointerEvent(PointerEventPass.Initial)
                        val change = event.changes.firstOrNull { it.id == down.id } ?: break
                        dx += change.position.x - change.previousPosition.x
                        dy += change.position.y - change.previousPosition.y
                        if (!locked && abs(dx) + abs(dy) > slop) {
                            if (dx > 0f && dx > abs(dy) * 0.95f) {
                                locked = true
                            } else {
                                abandoned = true
                                break
                            }
                        }
                        if (locked) {
                            change.consume()
                            backDragging = true
                            backDrag = dx.coerceAtLeast(0f)
                        }
                        if (!change.pressed) {
                            if (locked) {
                                backDragging = false
                                if (dx > trigger) {
                                    backDrag = size.width.toFloat()
                                    gestureScope.launch {
                                        delay(170)
                                        model.clearSelection()
                                        backDrag = 0f
                                    }
                                } else {
                                    backDrag = 0f
                                }
                            }
                            break
                        }
                    }
                    if (!locked || abandoned) {
                        backDragging = false
                        backDrag = 0f
                    }
                }
            },
    ) {
        Column(
            Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .imePadding()
                .offset { IntOffset(backOffset.roundToInt(), 0) },
        ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(VeilPanel.copy(alpha = 0.82f))
                .dismissKeyboardOnTap(focusManager)
                .padding(horizontal = 6.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = { model.clearSelection() }) {
                Icon(Icons.AutoMirrored.Outlined.ArrowBack, contentDescription = "Back", tint = VeilMuted)
            }
            Avatar(title, peer?.avatarUrl, 36.dp, online = peerInCall || peer?.id?.let { model.onlineUserIds.contains(it) } == true)
            Spacer(Modifier.width(9.dp))
            Column(Modifier.weight(1f)) {
                Text(title, color = VeilText, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                Text(
                    when {
                        model.typingIds.contains(conversation.id) -> "typing…"
                        peerInCall -> "In a call"
                        else -> peer?.username?.let { "@$it" } ?: "Direct message"
                    },
                    color = when {
                        model.typingIds.contains(conversation.id) -> VeilViolet
                        peerInCall -> VeilMint
                        else -> VeilMuted
                    },
                    fontSize = 10.sp,
                )
            }
            IconButton(onClick = { showDmSearch = true }) {
                Icon(Icons.Outlined.Search, contentDescription = "Search this DM", tint = VeilMuted)
            }
            IconButton(
                enabled = callActive || ongoingIsAudio || (!callBusy && ongoing == null),
                onClick = {
                    when {
                        callActive -> model.endCall()
                        ongoingIsAudio -> requestCall("audio", forceApp = true)
                        else -> confirmCallMode = "audio"
                    }
                },
            ) {
                Box(
                    modifier = Modifier
                        .size(30.dp)
                        .clip(CircleShape)
                        .background(
                            when {
                                callActive -> VeilDanger
                                ongoingIsAudio -> VeilMint.copy(alpha = 0.16f)
                                else -> Color.Transparent
                            },
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        if (callActive) Icons.Filled.CallEnd else Icons.Outlined.Call,
                        contentDescription = when {
                            callActive -> "End call"
                            ongoingIsAudio -> "Join ongoing audio call"
                            else -> "Voice call"
                        },
                        tint = when {
                            callActive -> Color.White
                            ongoingIsAudio -> VeilMint
                            else -> VeilMuted
                        },
                        modifier = Modifier.size(18.dp),
                    )
                }
            }
            IconButton(
                enabled = ongoingIsVideo || (!callActive && !callBusy && ongoing == null),
                onClick = {
                    if (ongoingIsVideo) requestCall("video", forceApp = true) else confirmCallMode = "video"
                },
            ) {
                Icon(
                    Icons.Outlined.Videocam,
                    contentDescription = if (ongoingIsVideo) "Join ongoing video call" else "Video call",
                    tint = if (ongoingIsVideo) VeilMint else VeilMuted,
                )
            }
        }

        val rows = remember(messages) {
            messages.mapIndexed { index, message ->
                ChatRow(
                    message = message,
                    dayLabel = if (index == 0 || !VeilFormat.sameDay(messages[index - 1].createdAt, message.createdAt)) {
                        VeilFormat.dayLabel(message.createdAt)
                    } else null,
                )
            }.asReversed()
        }
        val callStart = liveCall?.let { runCatching { java.time.Instant.parse(it.createdAt) }.getOrNull() }
        val callRowIndex = when {
            liveCall == null -> -1
            callStart == null -> 0
            else -> {
                val firstOlder = rows.indexOfFirst { row ->
                    runCatching { java.time.Instant.parse(row.message.createdAt) }
                        .getOrNull()?.isBefore(callStart) == true
                }
                if (firstOlder == -1) rows.size else firstOlder
            }
        }
        var highlighted by remember(conversation.id) { mutableStateOf<String?>(null) }
        val scope = rememberCoroutineScope()
        LaunchedEffect(highlighted) {
            if (highlighted != null) {
                delay(1800)
                highlighted = null
            }
        }
        fun jumpTo(id: String) {
            val index = rows.indexOfFirst { it.message.id == id }
            if (index < 0) return
            scope.launch {
                listState.animateScrollToItem(index.coerceAtLeast(0))
                highlighted = id
            }
        }

        Box(Modifier.weight(1f).fillMaxWidth().dismissKeyboardOnTap(focusManager)) {
            // reverseLayout puts index 0 at the bottom, so a chat opens exactly
            // at its newest message with no visible jump or loading flash.
            LazyColumn(
                state = listState,
                reverseLayout = true,
                modifier = Modifier.fillMaxSize(),
                contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 14.dp, vertical = 8.dp),
            ) {
                item(key = "bottom") { Spacer(Modifier.height(4.dp)) }
                if (model.typingIds.contains(conversation.id)) {
                    item(key = "typing") { TypingIndicator(peer) }
                }
                itemsIndexed(rows, key = { _, row -> row.message.id }) { index, row ->
                    Column(Modifier.animateItem()) {
                        row.dayLabel?.let { DayDivider(it) }
                        MessageBubble(
                            message = row.message,
                            conversation = conversation,
                            model = model,
                            highlighted = highlighted == row.message.id,
                            onJumpTo = ::jumpTo,
                            receiptStatus = if (row.message.id == lastOutgoingId) {
                                model.receiptStatus(conversation, row.message)
                            } else null,
                        )
                        // Keep the live call at the point where it started. New
                        // messages may arrive below it without pushing it down.
                        if (liveCall != null && index == callRowIndex) {
                            OngoingCallCard(
                                model = model,
                                conversation = conversation,
                                call = liveCall,
                                onRestore = { model.callMinimized = false },
                            )
                        }
                    }
                }
                if (liveCall != null && callRowIndex >= rows.size) {
                    item(key = "call-status") {
                        OngoingCallCard(
                            model = model,
                            conversation = conversation,
                            call = liveCall,
                            onRestore = { model.callMinimized = false },
                        )
                    }
                }
            }
            val jumpProgress by animateFloatAsState(
                targetValue = if (showJump) 1f else 0f,
                animationSpec = tween(durationMillis = 160),
                label = "jump-to-latest-visibility",
            )
            if (jumpProgress > 0.01f) {
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(end = 14.dp, bottom = 10.dp)
                        .graphicsLayer {
                            alpha = jumpProgress
                            scaleX = 0.86f + 0.14f * jumpProgress
                            scaleY = 0.86f + 0.14f * jumpProgress
                        },
                ) {
                    SmallFloatingActionButton(
                        onClick = {
                            newBelow = 0
                            showJump = false
                            atBottom = true
                            scope.launch { listState.animateScrollToItem(0) }
                        },
                        containerColor = VeilViolet,
                        contentColor = Color(0xFF100A1C),
                    ) {
                        Icon(Icons.Filled.KeyboardArrowDown, contentDescription = "Jump to latest")
                    }
                    if (newBelow > 0) {
                        Box(
                            modifier = Modifier
                                .align(Alignment.TopEnd)
                                .offset(x = 5.dp, y = (-5).dp)
                                .size(18.dp)
                                .clip(CircleShape)
                                .background(VeilDanger)
                                .border(1.5.dp, Color(0xFF101114), CircleShape),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                if (newBelow > 99) "99+" else newBelow.toString(),
                                color = Color.White,
                                fontSize = 8.sp,
                                fontWeight = FontWeight.Bold,
                            )
                        }
                    }
                }
            }
        }

        if (model.isUploading) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                CircularProgressIndicator(modifier = Modifier.size(12.dp), strokeWidth = 2.dp, color = VeilViolet)
                Spacer(Modifier.width(7.dp))
                Text("Sending…", color = VeilMuted, fontSize = 10.sp)
            }
        }
        if (showDmSearch) {
            ConversationSearchSheet(model, onJump = ::jumpTo, onDismiss = { showDmSearch = false })
        }
        Composer(model)
    }
    }
    confirmCallMode?.takeIf { !callBusy && !remoteCallActive }?.let { mode ->
        StartCallDialog(
            mode = mode,
            onStart = {
                confirmCallMode = null
                requestCall(mode)
            },
            onDismiss = { confirmCallMode = null },
        )
    }
}

@Composable
private fun OngoingCallCard(
    model: AppModel,
    conversation: Conversation,
    call: Call,
    onRestore: () -> Unit,
) {
    var now by remember(call.id) { mutableStateOf(System.currentTimeMillis()) }
    LaunchedEffect(call.id) {
        while (true) {
            now = System.currentTimeMillis()
            delay(1_000)
        }
    }
    val start = runCatching {
        java.time.Instant.parse(call.startedAt ?: call.createdAt).toEpochMilli()
    }.getOrDefault(now)
    val elapsed = ((now - start) / 1000).coerceAtLeast(0)
    val clock = "%d:%02d".format(elapsed / 60, elapsed % 60)
    val peer = conversation.peer(model.me)
    val state = if (call.participants.any { it.userId != model.me && it.state == "joined" }) {
        "joined"
    } else {
        peer?.let { p -> call.participants.firstOrNull { it.userId == p.id }?.state }
    }
    val local = model.activeCall?.id == call.id
    val detail = if (local) {
        when {
            model.callStatus == "reconnecting" || model.callStatus == "connecting" ||
                model.callStatus == "starting" -> "$clock · Connecting…"
            state == "invited" -> "$clock · Waiting for ${peer?.displayName ?: "them"}"
            state == "joined" -> "$clock · In progress"
            else -> "$clock · You're alone"
        }
    } else {
        // Informational only: the green Call button is the way to join.
        // There is no "Tap to join" prompt or separate Connect screen. Make it
        // explicit when this account already left instead of showing a live
        // timer that implies they stayed.
        when (call.participants.firstOrNull { it.userId == model.me }?.state) {
            "left" -> "You left · Ongoing Call"
            "declined" -> "Declined · Ongoing Call"
            "missed" -> "Missed · Ongoing Call"
            else -> "$clock · Ongoing Call"
        }
    }
    CallEventCard(
        title = "Call ongoing",
        subtitle = detail,
        video = call.mode == "video",
        peer = peer,
        live = true,
        onClick = if (local) onRestore else null,
    )
}

@Composable
fun StartCallDemoScreen() {
    Box(
        Modifier.fillMaxSize().background(Color(0xFF101114)),
        contentAlignment = Alignment.Center,
    ) {
        StartCallCard(mode = "audio", onStart = {}, onDismiss = {})
    }
}

@Composable
private fun StartCallDialog(mode: String, onStart: () -> Unit, onDismiss: () -> Unit) {
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        StartCallCard(mode = mode, onStart = onStart, onDismiss = onDismiss)
    }
}

@Composable
private fun StartCallCard(mode: String, onStart: () -> Unit, onDismiss: () -> Unit) {
    Column(
        modifier = Modifier
            .width(330.dp)
            .clip(RoundedCornerShape(24.dp))
            .background(
                androidx.compose.ui.graphics.Brush.verticalGradient(
                    listOf(VeilPanel, VeilElevated),
                ),
            )
            .border(1.dp, Color.White.copy(alpha = 0.08f), RoundedCornerShape(24.dp))
            .padding(horizontal = 20.dp, vertical = 22.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            modifier = Modifier
                .size(52.dp)
                .clip(CircleShape)
                .background(VeilViolet.copy(alpha = 0.12f))
                .border(1.dp, VeilViolet.copy(alpha = 0.22f), CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                if (mode == "video") Icons.Outlined.Videocam else Icons.Outlined.Call,
                contentDescription = null,
                tint = VeilViolet,
                modifier = Modifier.size(22.dp),
            )
        }
        Text(
            if (mode == "video") "Start a video call" else "Start a voice call",
            color = VeilText,
            fontSize = 19.sp,
            fontWeight = FontWeight.SemiBold,
            textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            modifier = Modifier.padding(top = 14.dp),
        )
        Text(
            "You'll join a private, encrypted room. You can leave at any time.",
            color = VeilMuted,
            fontSize = 13.sp,
            lineHeight = 18.sp,
            textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            modifier = Modifier.padding(top = 6.dp, bottom = 20.dp),
        )
        Button(
            onClick = onStart,
            modifier = Modifier.fillMaxWidth().height(48.dp),
            shape = RoundedCornerShape(14.dp),
            colors = ButtonDefaults.buttonColors(containerColor = VeilViolet, contentColor = Color(0xFF100A1C)),
        ) {
            Icon(
                if (mode == "video") Icons.Outlined.Videocam else Icons.Outlined.Call,
                contentDescription = null,
                modifier = Modifier.size(16.dp),
            )
            Spacer(Modifier.width(8.dp))
            Text("Start call", fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
        }
        Spacer(Modifier.height(9.dp))
        Button(
            onClick = onDismiss,
            modifier = Modifier.fillMaxWidth().height(44.dp),
            shape = RoundedCornerShape(14.dp),
            colors = ButtonDefaults.buttonColors(containerColor = VeilElevated.copy(alpha = 0.8f)),
        ) {
            Text("Not now", color = VeilMuted, fontSize = 14.sp, fontWeight = FontWeight.Medium)
        }
    }
}

private data class ChatRow(val message: Message, val dayLabel: String?)

@Composable
private fun DayDivider(label: String) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.weight(1f).height(1.dp).background(VeilBorder))
        Text(
            label.uppercase(),
            color = VeilMuted.copy(alpha = 0.8f),
            fontSize = 8.sp,
            letterSpacing = 1.1.sp,
            modifier = Modifier.padding(horizontal = 10.dp),
        )
        Box(Modifier.weight(1f).height(1.dp).background(VeilBorder))
    }
}

@Composable
private fun TypingIndicator(peer: User?) {
    Row(Modifier.padding(vertical = 5.dp), verticalAlignment = Alignment.CenterVertically) {
        Avatar(peer?.displayName ?: "Someone", peer?.avatarUrl, 30.dp)
        Spacer(Modifier.width(9.dp))
        Box(
            modifier = Modifier
                .clip(RoundedCornerShape(50))
                .background(VeilElevated)
                .padding(horizontal = 12.dp, vertical = 8.dp),
        ) {
            Text("• • •", color = VeilMuted, fontSize = 10.sp, letterSpacing = 1.sp)
        }
    }
}

/**
 * Watches taps in the initial pointer pass without consuming them. The tapped
 * row, link, attachment or button still receives its own event; only the
 * keyboard focus is cleared when the gesture was a tap rather than a scroll.
 */
private fun Modifier.dismissKeyboardOnTap(focusManager: FocusManager): Modifier = pointerInput(focusManager) {
    awaitPointerEventScope {
        while (true) {
            val downEvent = awaitPointerEvent(PointerEventPass.Initial)
            val down = downEvent.changes.firstOrNull { it.pressed } ?: continue
            val origin = down.position
            var moved = false
            while (true) {
                val event = awaitPointerEvent(PointerEventPass.Initial)
                val change = event.changes.firstOrNull { it.id == down.id } ?: break
                if ((change.position - origin).getDistance() > viewConfiguration.touchSlop) {
                    moved = true
                }
                if (!change.pressed) {
                    if (!moved) focusManager.clearFocus()
                    break
                }
            }
        }
    }
}
