package app.veil.mobile.ui

import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import java.io.File
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.veil.mobile.core.VeilLog
import app.veil.mobile.data.AppModel
import app.veil.mobile.data.Phase
import app.veil.mobile.ui.theme.VeilBackdrop
import app.veil.mobile.ui.theme.VeilDanger
import app.veil.mobile.ui.theme.VeilMint
import app.veil.mobile.ui.theme.VeilMuted
import app.veil.mobile.ui.theme.VeilPanel
import app.veil.mobile.ui.theme.VeilText
import app.veil.mobile.ui.theme.VeilViolet

@Composable
fun VeilRoot(model: AppModel) {
    // Veil ships a single English layout. Force the same left-to-right order as
    // iOS even on devices whose system locale is RTL, otherwise rows, sheets
    // and the call dock silently mirror themselves.
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        VeilRootContent(model)
    }
}

@Composable
private fun VeilRootContent(model: AppModel) {
    val context = LocalContext.current
    val settings = context.getSharedPreferences("veil-settings", android.content.Context.MODE_PRIVATE)
    val notificationPermission = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        settings.edit().putBoolean("notify.permission.asked", true).apply()
        VeilLog.d("notify.permission.startup", "granted" to granted)
    }
    LaunchedEffect(model.phase, model.notifyMessages) {
        if (model.phase != Phase.Ready || !model.notifyMessages || Build.VERSION.SDK_INT < 33) return@LaunchedEffect
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) return@LaunchedEffect
        if (settings.getBoolean("notify.permission.asked", false)) return@LaunchedEffect
        VeilLog.d("notify.permission.startup.request")
        notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
    }
    var crashLog by remember {
        mutableStateOf(
            runCatching {
                File(context.filesDir, "last_crash.txt")
                    .takeIf { it.exists() }
                    ?.readText()
                    ?.takeIf { it.isNotBlank() }
            }.getOrNull(),
        )
    }
    Box(Modifier.fillMaxSize().background(VeilBackdrop)) {
        when (val phase = model.phase) {
            Phase.Loading -> Splash()
            is Phase.Failed -> Failed(phase.message)
            Phase.SignedOut -> AuthScreen(model)
            Phase.Ready -> ChatScreen(model)
        }
        if (model.phase == Phase.Ready) {
            InAppBannerHost(model, Modifier.align(Alignment.TopCenter))
        }
    }

    if (model.phase == Phase.Ready) CallOverlay(model)

    crashLog?.let { log ->
        AlertDialog(
            onDismissRequest = { crashLog = null },
            containerColor = VeilPanel,
            titleContentColor = VeilText,
            textContentColor = VeilMuted,
            title = { Text("Veil crashed last time") },
            text = {
                Text(
                    "Send the crash log once so this can be fixed. It contains the stack trace and no message content.",
                    fontSize = 13.sp,
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    runCatching {
                        context.startActivity(
                            Intent.createChooser(
                                Intent(Intent.ACTION_SEND).apply {
                                    type = "text/plain"
                                    putExtra(Intent.EXTRA_SUBJECT, "Veil crash log")
                                    putExtra(Intent.EXTRA_TEXT, log)
                                },
                                "Share crash log",
                            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                        )
                    }
                    runCatching { File(context.filesDir, "last_crash.txt").delete() }
                    crashLog = null
                }) {
                    Text("Share log", color = VeilViolet)
                }
            },
            dismissButton = {
                TextButton(onClick = {
                    runCatching { File(context.filesDir, "last_crash.txt").delete() }
                    crashLog = null
                }) {
                    Text("Dismiss", color = VeilMuted)
                }
            },
        )
    }

    model.error?.let { message ->
        AlertDialog(
            onDismissRequest = { model.clearError() },
            containerColor = VeilPanel,
            titleContentColor = VeilText,
            textContentColor = VeilMuted,
            title = { Text("Something went wrong") },
            text = { Text(message, fontSize = 13.sp) },
            confirmButton = {
                TextButton(onClick = { model.clearError() }) {
                    Text("Okay", color = VeilViolet)
                }
            },
        )
    }
}

@Composable
private fun Splash() {
    Column(
        modifier = Modifier.fillMaxSize(),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = androidx.compose.foundation.layout.Arrangement.Center,
    ) {
        LoadingDots()
    }
}

@Composable
private fun LoadingDots() {
    val colors = listOf(VeilViolet, VeilViolet.copy(alpha = 0.65f), VeilViolet.copy(alpha = 0.35f))
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        colors.forEachIndexed { index, color ->
            val transition = rememberInfiniteTransition(label = "veil-dot-$index")
            val lift by transition.animateFloat(
                initialValue = 3f,
                targetValue = -3f,
                animationSpec = infiniteRepeatable(
                    animation = tween(720, delayMillis = index * 140, easing = FastOutSlowInEasing),
                    repeatMode = RepeatMode.Reverse,
                ),
                label = "offset-$index",
            )
            val alpha by transition.animateFloat(
                initialValue = 0.45f,
                targetValue = 1f,
                animationSpec = infiniteRepeatable(
                    animation = tween(720, delayMillis = index * 140, easing = FastOutSlowInEasing),
                    repeatMode = RepeatMode.Reverse,
                ),
                label = "alpha-$index",
            )
            Box(
                modifier = Modifier
                    .offset(y = lift.dp)
                    .size(9.dp)
                    .scale(0.65f + alpha * 0.35f)
                    .background(color.copy(alpha = alpha), CircleShape),
            )
        }
    }
}

@Composable
private fun Failed(message: String) {
    Column(
        modifier = Modifier.fillMaxSize().padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = androidx.compose.foundation.layout.Arrangement.Center,
    ) {
        VeilLogo(56.dp)
        Text(
            "Veil could not start",
            color = VeilText,
            fontSize = 20.sp,
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(top = 18.dp),
        )
        Text(
            message,
            color = VeilMuted,
            fontSize = 12.sp,
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(top = 8.dp),
        )
        Text(
            "Rebuild the app with the native core library installed.",
            color = Color(0xFF6F6A85),
            fontSize = 10.sp,
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(top = 18.dp),
        )
    }
}
