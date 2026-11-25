package app.veil.mobile.ui

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.ArrowUpward
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import app.veil.mobile.data.AppModel
import app.veil.mobile.ui.theme.VeilBorder
import app.veil.mobile.ui.theme.VeilElevated
import app.veil.mobile.ui.theme.VeilMuted
import app.veil.mobile.ui.theme.VeilPanel
import app.veil.mobile.ui.theme.VeilText
import app.veil.mobile.ui.theme.VeilViolet

@Composable
fun Composer(model: AppModel) {
    val context = LocalContext.current
    var menu by remember { mutableStateOf(false) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri: Uri? ->
        if (uri != null) {
            val mime = context.contentResolver.getType(uri) ?: "application/octet-stream"
            val kind = when {
                mime.startsWith("image/") -> "image"
                mime.startsWith("video/") -> "video"
                mime.startsWith("audio/") -> "audio"
                else -> "file"
            }
            model.sendAttachment(uri, kind)
        }
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(VeilPanel.copy(alpha = 0.92f))
            .navigationBarsPadding()
            .padding(horizontal = 8.dp, vertical = 7.dp),
        verticalAlignment = Alignment.Bottom,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Box {
            IconButton(
                onClick = { menu = true },
                enabled = !model.isUploading,
                modifier = Modifier.size(42.dp),
            ) {
                if (model.isUploading) {
                    CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp, color = VeilViolet)
                } else {
                    Icon(Icons.Outlined.Add, contentDescription = "Attach", tint = VeilMuted)
                }
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(
                    text = { Text("Photo or video", fontSize = 12.sp) },
                    onClick = { menu = false; picker.launch("image/*") },
                )
                DropdownMenuItem(
                    text = { Text("Video", fontSize = 12.sp) },
                    onClick = { menu = false; picker.launch("video/*") },
                )
                DropdownMenuItem(
                    text = { Text("Any file", fontSize = 12.sp) },
                    onClick = { menu = false; picker.launch("*/*") },
                )
            }
        }

        OutlinedTextField(
            value = model.draft,
            onValueChange = {
                model.draft = it
                model.notifyTyping()
            },
            modifier = Modifier.weight(1f),
            placeholder = { Text("Message", color = VeilMuted, fontSize = 13.sp) },
            maxLines = 5,
            shape = RoundedCornerShape(18.dp),
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
            keyboardActions = KeyboardActions(onSend = { model.sendDraft() }),
            colors = OutlinedTextFieldDefaults.colors(
                focusedContainerColor = VeilElevated.copy(alpha = 0.82f),
                unfocusedContainerColor = VeilElevated.copy(alpha = 0.82f),
                focusedBorderColor = VeilViolet.copy(alpha = 0.35f),
                unfocusedBorderColor = VeilBorder,
                focusedTextColor = VeilText,
                unfocusedTextColor = VeilText,
                cursorColor = VeilViolet,
            ),
        )

        FilledIconButton(
            onClick = { model.sendDraft() },
            enabled = model.draft.isNotBlank() && !model.isSending,
            modifier = Modifier.size(42.dp),
            colors = IconButtonDefaults.filledIconButtonColors(
                containerColor = VeilViolet,
                contentColor = Color(0xFF100A1C),
                disabledContainerColor = VeilElevated,
                disabledContentColor = VeilMuted,
            ),
        ) {
            if (model.isSending) {
                CircularProgressIndicator(modifier = Modifier.size(17.dp), strokeWidth = 2.dp, color = Color(0xFF100A1C))
            } else {
                Icon(Icons.Outlined.ArrowUpward, contentDescription = "Send", modifier = Modifier.size(19.dp))
            }
        }
    }
}
