package app.veil.mobile.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.veil.mobile.data.AppModel
import app.veil.mobile.data.Phase
import app.veil.mobile.ui.theme.VeilBackdrop
import app.veil.mobile.ui.theme.VeilMuted
import app.veil.mobile.ui.theme.VeilPanel
import app.veil.mobile.ui.theme.VeilText
import app.veil.mobile.ui.theme.VeilViolet

@Composable
fun VeilRoot(model: AppModel) {
    Box(Modifier.fillMaxSize().background(VeilBackdrop)) {
        when (val phase = model.phase) {
            Phase.Loading -> Splash()
            is Phase.Failed -> Failed(phase.message)
            Phase.SignedOut -> AuthScreen(model)
            Phase.Ready -> ChatScreen(model)
        }
    }

    if (model.phase == Phase.Ready) CallOverlay(model)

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
        VeilLogo(74.dp)
        androidx.compose.foundation.layout.Spacer(Modifier.padding(top = 18.dp))
        CircularProgressIndicator(modifier = Modifier.padding(top = 16.dp), color = VeilViolet, strokeWidth = 2.dp)
        androidx.compose.foundation.layout.Spacer(Modifier.padding(top = 10.dp))
        Text("Opening Veil", color = VeilMuted, fontSize = 10.sp, letterSpacing = 1.sp)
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
