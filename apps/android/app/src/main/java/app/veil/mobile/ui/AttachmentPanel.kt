package app.veil.mobile.ui

import android.Manifest
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Apps
import androidx.compose.material.icons.outlined.AttachFile
import androidx.compose.material.icons.outlined.CameraAlt
import androidx.compose.material.icons.outlined.List
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import app.veil.mobile.data.OutgoingAttachment
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

private data class DeviceImage(
    val uri: Uri,
    val name: String,
    val size: Long?,
)

private val PanelBackground = Color(0xFF1E1F22)
private val PanelCard = Color(0xFF2B2D31)
private val PanelText = Color(0xFFF2F3F5)
private val PanelMuted = Color(0xFFB5BAC1)
private val PanelBlurple = Color(0xFF5865F2)

/**
 * Discord's reworked upload sheet: a large wall of recent photos with the
 * camera as the first tile and a floating Photos / Poll / Apps / Files bar.
 */
@Composable
fun AttachmentPanel(
    pending: List<OutgoingAttachment>,
    onAddMedia: (Uri) -> Unit,
    onRemoveMedia: (Uri) -> Unit,
    onOpenCamera: () -> Unit,
    onOpenPhotos: () -> Unit,
    onOpenFiles: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val settings = remember {
        context.getSharedPreferences("veil-settings", Context.MODE_PRIVATE)
    }
    var granted by remember { mutableStateOf(hasMediaAccess(context)) }
    var media by remember { mutableStateOf<List<DeviceImage>>(emptyList()) }
    var loading by remember { mutableStateOf(false) }

    val permissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) {
        granted = hasMediaAccess(context) || it.values.any { value -> value }
    }

    LaunchedEffect(Unit) {
        if (!granted && !settings.getBoolean("media.permission.asked", false)) {
            settings.edit().putBoolean("media.permission.asked", true).apply()
            permissionLauncher.launch(mediaPermissions())
        }
    }

    LaunchedEffect(granted) {
        if (!granted) return@LaunchedEffect
        loading = true
        media = withContext(Dispatchers.IO) { queryRecentImages(context, 60) }
        loading = false
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .background(PanelBackground),
    ) {
        Box(
            Modifier
                .align(Alignment.CenterHorizontally)
                .padding(top = 9.dp, bottom = 8.dp)
                .size(width = 34.dp, height = 4.dp)
                .clip(CircleShape)
                .background(Color.White.copy(alpha = 0.38f)),
        )

        Box(Modifier.fillMaxWidth().height(286.dp)) {
            if (!granted) {
                Column(
                    modifier = Modifier.fillMaxSize().padding(horizontal = 24.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center,
                ) {
                    Text(
                        "Allow photo access to see recent images here.",
                        color = PanelMuted,
                        fontSize = 12.sp,
                    )
                    TextButton(onClick = { permissionLauncher.launch(mediaPermissions()) }) {
                        Text("Allow access", color = PanelBlurple, fontSize = 12.sp)
                    }
                }
            } else if (loading) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(24.dp),
                        strokeWidth = 2.dp,
                        color = PanelBlurple,
                    )
                }
            } else {
                LazyVerticalGrid(
                    columns = GridCells.Fixed(4),
                    modifier = Modifier.fillMaxSize().padding(horizontal = 12.dp),
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                    contentPadding = androidx.compose.foundation.layout.PaddingValues(bottom = 66.dp),
                ) {
                    item(key = "camera") {
                        Box(
                            modifier = Modifier
                                .aspectRatio(1f)
                                .clip(RoundedCornerShape(8.dp))
                                .background(PanelCard)
                                .clickable(onClick = onOpenCamera),
                            contentAlignment = Alignment.Center,
                        ) {
                            Box(
                                Modifier
                                    .size(42.dp)
                                    .clip(CircleShape)
                                    .background(Color.White.copy(alpha = 0.10f)),
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(
                                    Icons.Outlined.CameraAlt,
                                    contentDescription = "Open camera",
                                    tint = PanelText,
                                    modifier = Modifier.size(21.dp),
                                )
                            }
                        }
                    }
                    items(media, key = { it.uri.toString() }) { item ->
                        val selectedIndex = pending.indexOfFirst { it.uri == item.uri }
                        Box(
                            modifier = Modifier
                                .aspectRatio(1f)
                                .clip(RoundedCornerShape(8.dp))
                                .background(PanelCard)
                                .clickable {
                                    if (selectedIndex >= 0) onRemoveMedia(item.uri) else onAddMedia(item.uri)
                                },
                        ) {
                            AsyncImage(
                                model = item.uri,
                                contentDescription = item.name,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier.fillMaxSize(),
                            )
                            if (selectedIndex >= 0) {
                                Box(
                                    Modifier
                                        .fillMaxSize()
                                        .background(PanelBlurple.copy(alpha = 0.26f))
                                        .border(2.dp, PanelBlurple, RoundedCornerShape(8.dp)),
                                )
                                Box(
                                    modifier = Modifier
                                        .align(Alignment.TopEnd)
                                        .padding(3.dp)
                                        .size(18.dp)
                                        .clip(CircleShape)
                                        .background(PanelBlurple),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Text(
                                        "${selectedIndex + 1}",
                                        color = Color.White,
                                        fontSize = 10.sp,
                                        fontWeight = FontWeight.Bold,
                                    )
                                }
                            }
                        }
                    }
                }
            }

            if (media.isEmpty() && granted && !loading) {
                Text(
                    "No recent photos",
                    color = PanelMuted,
                    fontSize = 12.sp,
                    modifier = Modifier.align(Alignment.Center).padding(bottom = 40.dp),
                )
            }

            Box(
                Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .height(88.dp)
                    .background(
                        Brush.verticalGradient(
                            listOf(Color.Transparent, PanelBackground.copy(alpha = 0.94f)),
                        ),
                    ),
            )
            Row(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 9.dp)
                    .clip(RoundedCornerShape(24.dp))
                    .background(PanelCard.copy(alpha = 0.96f))
                    .border(1.dp, Color.White.copy(alpha = 0.06f), RoundedCornerShape(24.dp))
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(2.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                PanelAction("Photos", Icons.Outlined.PhotoLibrary, onOpenPhotos)
                PanelAction("Poll", Icons.Outlined.List) {
                    Toast.makeText(context, "Polls are coming in a later update", Toast.LENGTH_SHORT).show()
                }
                PanelAction("Apps", Icons.Filled.Apps) {
                    Toast.makeText(context, "Call activities are coming to Android soon", Toast.LENGTH_SHORT).show()
                }
                PanelAction("Files", Icons.Outlined.AttachFile, onOpenFiles)
            }
            if (pending.isNotEmpty()) {
                Text(
                    "${pending.size}/10",
                    color = PanelMuted,
                    fontSize = 10.sp,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(top = 8.dp, end = 16.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .background(PanelCard.copy(alpha = 0.9f))
                        .padding(horizontal = 7.dp, vertical = 3.dp),
                )
            }
        }
        Spacer(Modifier.height(4.dp))
    }
}

@Composable
private fun PanelAction(title: String, icon: ImageVector, action: () -> Unit) {
    Column(
        modifier = Modifier
            .width(72.dp)
            .clip(RoundedCornerShape(16.dp))
            .clickable(onClick = action)
            .padding(vertical = 5.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(icon, contentDescription = title, tint = PanelText, modifier = Modifier.size(21.dp))
        Spacer(Modifier.height(4.dp))
        Text(
            title,
            color = PanelMuted,
            fontSize = 10.sp,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

private fun mediaPermissions(): Array<String> = when {
    Build.VERSION.SDK_INT >= 34 -> arrayOf(
        Manifest.permission.READ_MEDIA_IMAGES,
        Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED,
    )
    Build.VERSION.SDK_INT >= 33 -> arrayOf(Manifest.permission.READ_MEDIA_IMAGES)
    else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
}

private fun hasMediaAccess(context: Context): Boolean {
    fun granted(permission: String) =
        ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED

    return when {
        Build.VERSION.SDK_INT >= 34 ->
            granted(Manifest.permission.READ_MEDIA_IMAGES) ||
                granted(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
        Build.VERSION.SDK_INT >= 33 -> granted(Manifest.permission.READ_MEDIA_IMAGES)
        else -> granted(Manifest.permission.READ_EXTERNAL_STORAGE)
    }
}

private fun queryRecentImages(context: Context, limit: Int): List<DeviceImage> {
    val collection = if (Build.VERSION.SDK_INT >= 29) {
        MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
    } else {
        MediaStore.Images.Media.EXTERNAL_CONTENT_URI
    }
    val projection = arrayOf(
        MediaStore.Images.Media._ID,
        MediaStore.Images.Media.DISPLAY_NAME,
        MediaStore.Images.Media.SIZE,
        MediaStore.Images.Media.DATE_ADDED,
    )
    val results = mutableListOf<DeviceImage>()
    runCatching {
        context.contentResolver.query(
            collection,
            projection,
            null,
            null,
            "${MediaStore.Images.Media.DATE_ADDED} DESC",
        )?.use { cursor ->
            val idIndex = cursor.getColumnIndexOrThrow(MediaStore.Images.Media._ID)
            val nameIndex = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DISPLAY_NAME)
            val sizeIndex = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.SIZE)
            while (cursor.moveToNext() && results.size < limit) {
                val id = cursor.getLong(idIndex)
                val name = cursor.getString(nameIndex) ?: "Photo"
                val size = if (cursor.isNull(sizeIndex)) null else cursor.getLong(sizeIndex)
                results.add(DeviceImage(ContentUris.withAppendedId(collection, id), name, size))
            }
        }
    }
    return results
}
