package app.veil.mobile.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AlternateEmail
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.veil.mobile.data.AppModel
import app.veil.mobile.data.Phase
import app.veil.mobile.ui.theme.VeilBackdrop
import app.veil.mobile.ui.theme.VeilBorder
import app.veil.mobile.ui.theme.VeilElevated
import app.veil.mobile.ui.theme.VeilMuted
import app.veil.mobile.ui.theme.VeilPanel
import app.veil.mobile.ui.theme.VeilText
import app.veil.mobile.ui.theme.VeilViolet

@Composable
fun AuthScreen(model: AppModel) {
    var signUp by remember { mutableStateOf(false) }
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var displayName by remember { mutableStateOf("") }
    var showServer by remember { mutableStateOf(false) }
    var localError by remember { mutableStateOf<String?>(null) }
    val loading = model.phase == Phase.Loading

    Box(Modifier.fillMaxSize().background(VeilBackdrop)) {
        Box(
            Modifier
                .fillMaxSize()
                .background(
                    Brush.radialGradient(
                        colors = listOf(VeilViolet.copy(alpha = 0.20f), Color.Transparent),
                        radius = 900f,
                    )
                ),
        )
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .statusBarsPadding()
                .navigationBarsPadding()
                .imePadding()
                .padding(horizontal = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Spacer(Modifier.height(54.dp))
            VeilLogo(78.dp)
            Spacer(Modifier.height(18.dp))
            Text("Veil", color = VeilText, fontSize = 34.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.8).sp)
            Text(
                "Private conversations, kept close.",
                color = VeilMuted,
                fontSize = 13.sp,
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(30.dp))

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(22.dp))
                    .background(VeilPanel.copy(alpha = 0.90f))
                    .border(1.dp, VeilBorder, RoundedCornerShape(22.dp))
                    .padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(13.dp))
                        .background(Color.Black.copy(alpha = 0.20f))
                        .padding(4.dp),
                ) {
                    ModeTab("Sign in", !signUp, Modifier.weight(1f)) {
                        signUp = false; localError = null
                    }
                    ModeTab("Create account", signUp, Modifier.weight(1f)) {
                        signUp = true; localError = null
                    }
                }

                AnimatedVisibility(visible = signUp) {
                    OutlinedTextField(
                        value = displayName,
                        onValueChange = { displayName = it },
                        label = { Text("Display name") },
                        leadingIcon = { Icon(Icons.Outlined.Person, contentDescription = null) },
                        singleLine = true,
                        shape = RoundedCornerShape(13.dp),
                        modifier = Modifier.fillMaxWidth(),
                        colors = fieldColors(),
                    )
                }

                OutlinedTextField(
                    value = username,
                    onValueChange = { username = it.trim() },
                    label = { Text("Username") },
                    leadingIcon = { Icon(Icons.Outlined.AlternateEmail, contentDescription = null) },
                    singleLine = true,
                    shape = RoundedCornerShape(13.dp),
                    modifier = Modifier.fillMaxWidth(),
                    colors = fieldColors(),
                )

                OutlinedTextField(
                    value = password,
                    onValueChange = { password = it },
                    label = { Text("Password") },
                    leadingIcon = { Icon(Icons.Outlined.Lock, contentDescription = null) },
                    visualTransformation = PasswordVisualTransformation(),
                    singleLine = true,
                    shape = RoundedCornerShape(13.dp),
                    modifier = Modifier.fillMaxWidth(),
                    colors = fieldColors(),
                )

                localError?.let {
                    Text(it, color = app.veil.mobile.ui.theme.VeilDanger, fontSize = 12.sp)
                }

                Button(
                    onClick = {
                        localError = null
                        val name = username.trim()
                        when {
                            name.isEmpty() -> localError = "Choose a username."
                            password.length < 8 -> localError = "Passwords need at least 8 characters."
                            signUp && displayName.trim().isEmpty() -> localError = "Add a display name."
                            signUp -> model.register(name, password, displayName.trim())
                            else -> model.login(name, password)
                        }
                    },
                    enabled = !loading,
                    modifier = Modifier.fillMaxWidth().height(50.dp),
                    shape = RoundedCornerShape(14.dp),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = VeilViolet,
                        contentColor = Color(0xFF100A1C),
                        disabledContainerColor = VeilViolet.copy(alpha = 0.45f),
                    ),
                ) {
                    if (loading) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(18.dp),
                            color = Color(0xFF100A1C),
                            strokeWidth = 2.dp,
                        )
                    } else {
                        Text(
                            if (signUp) "Create your Veil" else "Enter Veil",
                            fontWeight = FontWeight.SemiBold,
                            fontSize = 15.sp,
                        )
                    }
                }

                TextButton(
                    onClick = { showServer = !showServer },
                    modifier = Modifier.align(Alignment.CenterHorizontally),
                ) {
                    Text(
                        if (showServer) "Hide server settings" else "Self-hosted server",
                        color = VeilMuted,
                        fontSize = 11.sp,
                    )
                }

                AnimatedVisibility(visible = showServer) {
                    Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                        SectionLabel("Server URL")
                        OutlinedTextField(
                            value = model.serverUrl,
                            onValueChange = { model.serverUrl = it },
                            singleLine = true,
                            shape = RoundedCornerShape(11.dp),
                            modifier = Modifier.fillMaxWidth(),
                            textStyle = androidx.compose.ui.text.TextStyle(
                                fontSize = 12.sp,
                                fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace,
                                color = VeilText,
                            ),
                            colors = fieldColors(),
                        )
                        Text(
                            "Use http://10.0.2.2:8080 in the emulator, or http://<LAN-IP>:8080 on a device.",
                            color = VeilMuted.copy(alpha = 0.8f),
                            fontSize = 10.sp,
                        )
                    }
                }
            }
            Spacer(Modifier.height(30.dp))
            Text(
                "Native Android · shared Rust core",
                color = VeilMuted.copy(alpha = 0.55f),
                fontSize = 9.sp,
                letterSpacing = 0.7.sp,
            )
            Spacer(Modifier.height(24.dp))
        }
    }
}

@Composable
private fun ModeTab(label: String, selected: Boolean, modifier: Modifier, onClick: () -> Unit) {
    Box(
        modifier = modifier
            .clip(RoundedCornerShape(9.dp))
            .background(if (selected) VeilElevated else Color.Transparent)
            .clickable(onClick = onClick)
            .padding(vertical = 9.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            label,
            color = if (selected) VeilText else VeilMuted,
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
        )
    }
}

@Composable
private fun fieldColors() = OutlinedTextFieldDefaults.colors(
    focusedContainerColor = VeilElevated.copy(alpha = 0.70f),
    unfocusedContainerColor = VeilElevated.copy(alpha = 0.70f),
    focusedBorderColor = VeilViolet.copy(alpha = 0.55f),
    unfocusedBorderColor = VeilBorder,
    focusedTextColor = VeilText,
    unfocusedTextColor = VeilText,
    focusedLabelColor = VeilViolet,
    unfocusedLabelColor = VeilMuted,
    cursorColor = VeilViolet,
)
