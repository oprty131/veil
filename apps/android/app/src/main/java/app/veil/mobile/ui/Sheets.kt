package app.veil.mobile.ui

import android.Manifest
import android.content.Intent
import android.provider.Settings
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Call
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material.icons.outlined.VolumeUp
import androidx.compose.material.icons.outlined.Logout
import androidx.compose.material.icons.outlined.PhotoCamera
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.TouchApp
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import app.veil.mobile.data.AppModel
import app.veil.mobile.core.VeilLog
import app.veil.mobile.ui.theme.VeilBorder
import app.veil.mobile.ui.theme.VeilDanger
import app.veil.mobile.ui.theme.VeilElevated
import app.veil.mobile.ui.theme.VeilMint
import app.veil.mobile.ui.theme.VeilMuted
import app.veil.mobile.ui.theme.VeilPanel
import app.veil.mobile.ui.theme.VeilText
import app.veil.mobile.ui.theme.VeilViolet
import kotlinx.coroutines.delay

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SearchSheet(model: AppModel, onDismiss: () -> Unit) {
    var query by remember { mutableStateOf("") }
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    LaunchedEffect(query) {
        delay(220)
        model.search(query)
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = VeilPanel,
        contentColor = VeilText,
        dragHandle = null,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.92f)
                .padding(horizontal = 16.dp)
                .padding(top = 16.dp, bottom = 18.dp),
        ) {
            Text("Find anyone", color = VeilText, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            Text("Search people and the words you remember.", color = VeilMuted, fontSize = 11.sp)
            Spacer(Modifier.height(14.dp))
            OutlinedTextField(
                value = query,
                onValueChange = { query = it },
                placeholder = { Text("Name or message", color = VeilMuted, fontSize = 13.sp) },
                leadingIcon = { Icon(Icons.Outlined.Search, contentDescription = null, tint = VeilMuted, modifier = Modifier.size(17.dp)) },
                singleLine = true,
                shape = RoundedCornerShape(12.dp),
                modifier = Modifier.fillMaxWidth(),
                colors = OutlinedTextFieldDefaults.colors(
                    focusedContainerColor = VeilElevated.copy(alpha = 0.8f),
                    unfocusedContainerColor = VeilElevated.copy(alpha = 0.8f),
                    focusedBorderColor = VeilViolet.copy(alpha = 0.45f),
                    unfocusedBorderColor = VeilBorder,
                    focusedTextColor = VeilText,
                    unfocusedTextColor = VeilText,
                    cursorColor = VeilViolet,
                ),
            )
            Spacer(Modifier.height(11.dp))

            if (model.isSearching && query.length >= 2) {
                Row(Modifier.padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    CircularProgressIndicator(modifier = Modifier.size(14.dp), strokeWidth = 2.dp, color = VeilMuted)
                    Spacer(Modifier.width(8.dp))
                    Text("Searching…", color = VeilMuted, fontSize = 11.sp)
                }
            }

            LazyColumn(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                if (model.searchUsers.isNotEmpty()) {
                    item {
                        Column {
                            SectionLabel("People")
                            Spacer(Modifier.height(3.dp))
                        }
                    }
                    items(model.searchUsers, key = { it.id }) { user ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .clickable {
                                    model.startDirect(user)
                                    onDismiss()
                                }
                                .padding(9.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Avatar(user.displayName, user.avatarUrl, 35.dp)
                            Spacer(Modifier.width(9.dp))
                            Column {
                                Text(user.displayName, color = VeilText, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                                Text("@${user.username}", color = VeilMuted, fontSize = 10.sp)
                            }
                        }
                    }
                }
                if (model.searchHits.isNotEmpty()) {
                    item {
                        Column {
                            SectionLabel("Messages")
                            Spacer(Modifier.height(3.dp))
                        }
                    }
                    items(model.searchHits, key = { it.id }) { hit ->
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .clickable {
                                    model.openConversation(hit.conversationId)
                                    onDismiss()
                                }
                                .padding(9.dp),
                        ) {
                            Row {
                                Text(
                                    hit.senderName ?: hit.title ?: "Message",
                                    color = VeilViolet,
                                    fontSize = 10.sp,
                                    fontWeight = FontWeight.Medium,
                                )
                                Text(VeilFormat.shortStamp(hit.createdAt), color = VeilMuted.copy(alpha = 0.7f), fontSize = 8.sp)
                            }
                            Text(
                                hit.text,
                                color = VeilText.copy(alpha = 0.9f),
                                fontSize = 12.sp,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
                if (query.length >= 2 && !model.isSearching && model.searchUsers.isEmpty() && model.searchHits.isEmpty()) {
                    item {
                        Text(
                            "No matches yet.",
                            color = VeilMuted,
                            fontSize = 12.sp,
                            modifier = Modifier.padding(vertical = 26.dp),
                        )
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsSheet(model: AppModel, onDismiss: () -> Unit) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val context = androidx.compose.ui.platform.LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    var displayEdit by remember { mutableStateOf(model.currentUser?.displayName.orEmpty()) }
    var usernameEdit by remember { mutableStateOf(model.currentUser?.username.orEmpty()) }
    var profileSaving by remember { mutableStateOf(false) }
    var relayEdit by remember { mutableStateOf(model.pushRelay) }
    var showRelayEdit by remember { mutableStateOf(false) }
    var perfPicker by remember { mutableStateOf<String?>(null) }
    val avatarPicker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) model.uploadAvatar(uri)
    }
    val notificationPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        VeilLog.d("notify.permission.result", "granted" to granted)
    }
    fun askNotifications() {
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            VeilLog.d("notify.permission.request")
            notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }
    LaunchedEffect(Unit) { if (model.notifyMessages) askNotifications() }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = VeilPanel,
        contentColor = VeilText,
        dragHandle = null,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.90f)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp)
                .padding(top = 18.dp, bottom = 22.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text("Settings", color = VeilText, fontSize = 20.sp, fontWeight = FontWeight.Bold)

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(VeilElevated.copy(alpha = 0.7f))
                    .padding(13.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(modifier = Modifier.size(48.dp)) {
                    Avatar(model.currentUser?.displayName ?: "You", model.currentUser?.avatarUrl, 48.dp)
                    if (model.avatarUploading) {
                        CircularProgressIndicator(
                            modifier = Modifier.align(Alignment.Center).size(18.dp),
                            color = VeilViolet,
                            strokeWidth = 2.dp,
                        )
                    } else {
                        Box(
                            modifier = Modifier
                                .align(Alignment.BottomEnd)
                                .size(19.dp)
                                .clip(CircleShape)
                                .background(VeilViolet)
                                .clickable {
                                    avatarPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(
                                Icons.Outlined.PhotoCamera,
                                contentDescription = "Change profile photo",
                                tint = Color(0xFF100A1C),
                                modifier = Modifier.size(11.dp),
                            )
                        }
                    }
                }
                Spacer(Modifier.width(11.dp))
                Column {
                    Text(model.currentUser?.displayName ?: "Signed in", color = VeilText, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                    Text("@${model.currentUser?.username.orEmpty()}", color = VeilMuted, fontSize = 10.sp)
                    Text("Tap the camera to change your photo", color = VeilMuted.copy(alpha = 0.7f), fontSize = 9.sp)
                }
            }

            OutlinedTextField(
                value = displayEdit,
                onValueChange = { displayEdit = it.take(60) },
                label = { Text("Display name", fontSize = 10.sp) },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
                colors = OutlinedTextFieldDefaults.colors(
                    focusedBorderColor = VeilViolet,
                    unfocusedBorderColor = VeilBorder,
                ),
            )
            OutlinedTextField(
                value = usernameEdit,
                onValueChange = { usernameEdit = it.take(32) },
                label = { Text("Username (once every 7 days)", fontSize = 10.sp) },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
                colors = OutlinedTextFieldDefaults.colors(
                    focusedBorderColor = VeilViolet,
                    unfocusedBorderColor = VeilBorder,
                ),
            )
            TextButton(
                enabled = !profileSaving,
                onClick = {
                    profileSaving = true
                    scope.launch {
                        model.updateProfile(
                            displayName = displayEdit.trim().ifBlank { null },
                            username = usernameEdit.trim().ifBlank { null },
                        )
                        profileSaving = false
                    }
                },
                modifier = Modifier.fillMaxWidth(),
            ) {
                if (profileSaving) CircularProgressIndicator(modifier = Modifier.size(14.dp), strokeWidth = 2.dp, color = VeilViolet)
                else Text("Save profile", color = VeilViolet, fontSize = 11.sp)
            }

            SettingLine(Icons.Outlined.Lock, "Connection", "Encrypted in transit")

            Text("NOTIFICATIONS", color = VeilMuted, fontSize = 9.sp, letterSpacing = 1.1.sp, fontWeight = FontWeight.SemiBold)
            SettingToggle(
                icon = Icons.Outlined.Notifications,
                title = "Message notifications",
                subtitle = "Show a notification for new messages",
                checked = model.notifyMessages,
            ) { enabled ->
                if (enabled) askNotifications()
                model.changeNotifyMessages(enabled)
            }
            if (model.notifyMessages &&
                Build.VERSION.SDK_INT >= 33 &&
                ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(11.dp))
                        .background(VeilDanger.copy(alpha = 0.12f))
                        .clickable {
                            runCatching {
                                context.startActivity(
                                    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                        .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName),
                                )
                            }
                        }
                        .padding(11.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(
                        Icons.Outlined.Notifications,
                        contentDescription = null,
                        tint = VeilDanger,
                        modifier = Modifier.size(17.dp),
                    )
                    Spacer(Modifier.width(10.dp))
                    Column(Modifier.weight(1f)) {
                        Text("Android notifications are blocked", color = VeilText, fontSize = 11.sp, fontWeight = FontWeight.Medium)
                        Text("Tap to open system notification settings", color = VeilMuted, fontSize = 10.sp)
                    }
                    Text("Open", color = VeilViolet, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                }
            }
            SettingToggle(
                icon = Icons.Outlined.Call,
                title = "Call notifications",
                subtitle = "Alert me when someone calls",
                checked = model.notifyCalls,
            ) { enabled ->
                if (enabled) askNotifications()
                model.changeNotifyCalls(enabled)
            }
            SettingToggle(
                icon = Icons.Outlined.VolumeUp,
                title = "Notification sound",
                subtitle = "Play a sound with notifications",
                checked = model.notifySound,
            ) { model.changeNotifySound(it) }

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(11.dp))
                    .background(VeilElevated.copy(alpha = 0.5f))
                    .clickable { relayEdit = model.pushRelay; showRelayEdit = true }
                    .padding(11.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Outlined.Notifications, contentDescription = null, tint = VeilMuted, modifier = Modifier.size(17.dp))
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text("Push relay (optional)", color = VeilText, fontSize = 11.sp, fontWeight = FontWeight.Medium)
                    Text(
                        model.pushRelay.ifBlank { "ntfy or Bark URL for force-quit delivery" },
                        color = VeilMuted,
                        fontSize = 9.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (model.pushStatus.isNotBlank()) {
                        Text(model.pushStatus, color = VeilViolet, fontSize = 8.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
                Text("Edit", color = VeilViolet, fontSize = 10.sp)
            }

            SettingToggle(
                icon = Icons.Outlined.Call,
                title = "Use phone dialer for calls",
                subtitle = "Audio calls to numeric usernames use the system phone app",
                checked = model.phoneCalls,
            ) { model.changePhoneCalls(it) }

            Text("PERFORMANCE", color = VeilMuted, fontSize = 9.sp, letterSpacing = 1.1.sp, fontWeight = FontWeight.SemiBold)
            PerformanceRow("Call and video quality", qualityTitle(model.callQuality)) { perfPicker = "call" }
            PerformanceRow("Screen-sharing quality", qualityTitle(model.screenQuality)) { perfPicker = "screen" }
            PerformanceRow("Performance preference", modeTitle(model.performanceMode)) { perfPicker = "mode" }
            Text(
                "Balanced is recommended. Bitrate changes apply live; capture resolution changes take effect on the next call or screen share.",
                color = VeilMuted.copy(alpha = 0.72f),
                fontSize = 9.sp,
                lineHeight = 13.sp,
            )

            if (java.io.File(context.filesDir, "last_crash.txt").exists()) {
                TextButton(
                    onClick = {
                        val file = java.io.File(context.filesDir, "last_crash.txt")
                        val text = runCatching { file.readText() }.getOrDefault("Veil crash log")
                        context.startActivity(
                            android.content.Intent.createChooser(
                                android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                                    type = "text/plain"
                                    putExtra(android.content.Intent.EXTRA_SUBJECT, "Veil crash log")
                                    putExtra(android.content.Intent.EXTRA_TEXT, text)
                                },
                                "Share crash log",
                            ).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK),
                        )
                    },
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Text("Share last crash log", color = VeilMuted, fontSize = 10.sp)
                }
            }

            Spacer(Modifier.height(8.dp))
            HorizontalDivider(color = VeilBorder)
            TextButton(
                onClick = {
                    model.signOut()
                    onDismiss()
                },
                modifier = Modifier.fillMaxWidth(),
            ) {
                Icon(Icons.Outlined.Logout, contentDescription = null, tint = VeilDanger, modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(7.dp))
                Text("Sign out", color = VeilDanger, fontSize = 12.sp)
            }
            Text(
                "Veil " + app.veil.mobile.BuildConfig.VERSION_NAME + " · build " + app.veil.mobile.BuildConfig.VERSION_CODE + " · shared Rust core",
                color = VeilMuted.copy(alpha = 0.55f),
                fontSize = 8.sp,
            )
        }
    }
    if (showRelayEdit) {
        AlertDialog(
            onDismissRequest = { showRelayEdit = false },
            containerColor = VeilPanel,
            title = { Text("Push relay", color = VeilText, fontSize = 16.sp, fontWeight = FontWeight.SemiBold) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        "Paste an ntfy topic URL or a Bark URL. It is called by the Veil API when a message arrives, so it keeps working after Android force-stops Veil.",
                        color = VeilMuted,
                        fontSize = 11.sp,
                    )
                    OutlinedTextField(
                        value = relayEdit,
                        onValueChange = { relayEdit = it },
                        singleLine = true,
                        placeholder = { Text("https://ntfy.sh/your-topic", color = VeilMuted, fontSize = 11.sp) },
                        colors = OutlinedTextFieldDefaults.colors(
                            focusedBorderColor = VeilViolet,
                            unfocusedBorderColor = VeilBorder,
                            focusedTextColor = VeilText,
                            unfocusedTextColor = VeilText,
                        ),
                    )
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    model.changePushRelay(relayEdit)
                    showRelayEdit = false
                }) { Text("Save", color = VeilViolet) }
            },
            dismissButton = {
                TextButton(onClick = { showRelayEdit = false }) { Text("Cancel", color = VeilMuted) }
            },
        )
    }
    perfPicker?.let { picker ->
        val options = when (picker) {
            "call" -> listOf("automatic" to "Automatic", "standard" to "Standard", "high" to "High", "maximum" to "Maximum")
            "screen" -> listOf("automatic" to "Automatic", "standard" to "Standard", "high" to "High", "maximum" to "Maximum")
            else -> listOf("performance" to "Performance", "balanced" to "Balanced", "quality" to "Quality")
        }
        val current = when (picker) {
            "call" -> model.callQuality
            "screen" -> model.screenQuality
            else -> model.performanceMode
        }
        AlertDialog(
            onDismissRequest = { perfPicker = null },
            containerColor = VeilPanel,
            title = {
                Text(
                    when (picker) {
                        "call" -> "Call and video quality"
                        "screen" -> "Screen-sharing quality"
                        else -> "Performance preference"
                    },
                    color = VeilText,
                    fontSize = 16.sp,
                    fontWeight = FontWeight.SemiBold,
                )
            },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    options.forEach { (value, label) ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(9.dp))
                                .background(if (value == current) VeilViolet.copy(alpha = 0.18f) else Color.Transparent)
                                .clickable {
                                    when (picker) {
                                        "call" -> model.changeCallQuality(value)
                                        "screen" -> model.changeScreenQuality(value)
                                        else -> model.changePerformanceMode(value)
                                    }
                                    perfPicker = null
                                }
                                .padding(horizontal = 12.dp, vertical = 11.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(label, color = if (value == current) VeilViolet else VeilText, fontSize = 12.sp)
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { perfPicker = null }) { Text("Done", color = VeilViolet) }
            },
        )
    }
}

@Composable
private fun PerformanceRow(title: String, value: String, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(11.dp))
            .background(VeilElevated.copy(alpha = 0.5f))
            .clickable(onClick = onClick)
            .padding(11.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Outlined.TouchApp, contentDescription = null, tint = VeilMuted, modifier = Modifier.size(17.dp))
        Spacer(Modifier.width(10.dp))
        Text(title, color = VeilText, fontSize = 11.sp, fontWeight = FontWeight.Medium)
        Spacer(Modifier.weight(1f))
        Text(value, color = VeilViolet, fontSize = 10.sp)
    }
}

private fun qualityTitle(value: String): String = when (value) {
    "standard" -> "Standard"
    "high" -> "High"
    "maximum" -> "Maximum"
    else -> "Automatic"
}

private fun modeTitle(value: String): String = when (value) {
    "performance" -> "Performance"
    "quality" -> "Quality"
    else -> "Balanced"
}

@Composable
private fun DirectionOption(
    label: String,
    selected: Boolean,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    Box(
        modifier = modifier
            .clip(RoundedCornerShape(8.dp))
            .background(if (selected) VeilViolet else Color.Transparent)
            .clickable(onClick = onClick)
            .padding(horizontal = 9.dp, vertical = 8.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            label,
            color = if (selected) Color(0xFF100A1C) else VeilMuted,
            fontSize = 10.sp,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
        )
    }
}

@Composable
private fun SettingToggle(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    title: String,
    subtitle: String,
    checked: Boolean,
    onChange: (Boolean) -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(11.dp))
            .background(VeilElevated.copy(alpha = 0.5f))
            .padding(11.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, tint = VeilMuted, modifier = Modifier.size(17.dp))
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = VeilText, fontSize = 11.sp, fontWeight = FontWeight.Medium)
            Text(subtitle, color = VeilMuted, fontSize = 9.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Switch(
            checked = checked,
            onCheckedChange = onChange,
            colors = SwitchDefaults.colors(checkedTrackColor = VeilViolet),
        )
    }
}

@Composable
private fun SettingLine(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, value: String) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(11.dp))
            .background(VeilElevated.copy(alpha = 0.5f))
            .padding(11.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, tint = VeilMuted, modifier = Modifier.size(17.dp))
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = VeilText, fontSize = 11.sp, fontWeight = FontWeight.Medium)
            Text(value, color = VeilMuted, fontSize = 9.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}
