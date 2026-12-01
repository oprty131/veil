package app.veil.mobile.ui

import android.Manifest
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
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
import androidx.compose.material.icons.outlined.CameraAlt
import androidx.compose.material.icons.outlined.Folder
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
import app.veil.mobile.ui.theme.VeilBorder
import app.veil.mobile.ui.theme.VeilElevated
import app.veil.mobile.ui.theme.VeilMuted
import app.veil.mobile.ui.theme.VeilPanel
import app.veil.mobile.ui.theme.VeilText
import app.veil.mobile.ui.theme.VeilViolet
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

private data class DeviceImage(
    val uri: Uri,
    val name: String,
    val size: Long?,
)

/**
 * Discord/TikTok-style attachment panel. It takes the keyboard's place and
 * shows the most recent gallery images so a photo can be selected without
 * opening a separate system picker first.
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
        // On Android 14 the user may grant only selected photos. Either grant
        // is enough to query MediaStore, which then returns that selection.
        granted = hasMediaAccess(context) || it.values.any { value -> value }
    }

    LaunchedEffect(Unit) {
        // Ask automatically the first time the panel is opened, like Discord.
        // After a denial the panel keeps an explicit "Allow" button instead of
        // re-prompting on every tap of "+".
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
            .background(VeilPanel),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 16.dp, end = 14.dp, top = 9.dp, bottom = 5.dp),
            horizontalArrangement = Arrangement.spacedBy(20.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            PanelAction("Camera", Icons.Outlined.CameraAlt, onOpenCamera)
            PanelAction("Photos", Icons.Outlined.PhotoLibrary, onOpenPhotos)
            PanelAction("Files", Icons.Outlined.Folder, onOpenFiles)
            Spacer(Modifier.weight(1f))
            if (pending.isNotEmpty()) {
                Text(
                    "${pending.size}/10",
                    color = VeilMuted,
                    fontSize = 10.sp,
                )
            }
        }

        when {
            !granted -> {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        "Allow photo access to see recent images here.",
                        color = VeilMuted,
                        fontSize = 12.sp,
                        modifier = Modifier.weight(1f),
                    )
                    TextButton(onClick = { permissionLauncher.launch(mediaPermissions()) }) {
                        Text("Allow", color = VeilViolet, fontSize = 12.sp)
                    }
                }
            }

            loading -> {
                Box(
                    modifier = Modifier.fillMaxWidth().height(170.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(22.dp),
                        strokeWidth = 2.dp,
                        color = VeilViolet,
                    )
                }
            }

            media.isEmpty() -> {
                Box(
                    modifier = Modifier.fillMaxWidth().height(120.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text("No recent photos", color = VeilMuted, fontSize = 12.sp)
                }
            }

            else -> {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 16.dp, end = 16.dp, top = 2.dp, bottom = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        "Recent",
                        color = VeilText,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                    Spacer(Modifier.weight(1f))
                    Text("Photos", color = VeilMuted, fontSize = 9.sp)
                }
                LazyVerticalGrid(
                    columns = GridCells.Fixed(4),
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(238.dp)
                        .padding(horizontal = 12.dp),
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    items(media, key = { it.uri.toString() }) { item ->
                        val selectedIndex = pending.indexOfFirst { it.uri == item.uri }
                        Box(
                            modifier = Modifier
                                .aspectRatio(1f)
                                .clip(RoundedCornerShape(7.dp))
                                .background(VeilElevated)
                                .clickable {
                                    if (selectedIndex >= 0) {
                                        onRemoveMedia(item.uri)
                                    } else {
                                        onAddMedia(item.uri)
                                    }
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
                                    modifier = Modifier
                                        .fillMaxSize()
                                        .background(VeilViolet.copy(alpha = 0.24f))
                                        .border(2.dp, VeilViolet, RoundedCornerShape(7.dp)),
                                )
                                Box(
                                    modifier = Modifier
                                        .align(Alignment.TopEnd)
                                        .padding(3.dp)
                                        .size(18.dp)
                                        .clip(CircleShape)
                                        .background(VeilViolet),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Text(
                                        "${selectedIndex + 1}",
                                        color = Color(0xFF100A1C),
                                        fontSize = 10.sp,
                                        fontWeight = FontWeight.Bold,
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
        Spacer(Modifier.height(4.dp))
    }
}

@Composable
private fun PanelAction(title: String, icon: ImageVector, action: () -> Unit) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Box(
            modifier = Modifier
                .size(42.dp)
                .clip(CircleShape)
                .background(VeilElevated)
                .border(1.dp, VeilBorder, CircleShape)
                .clickable(onClick = action),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, contentDescription = title, tint = VeilViolet, modifier = Modifier.size(19.dp))
        }
        Spacer(Modifier.height(3.dp))
        Text(
            title,
            color = VeilMuted,
            fontSize = 9.sp,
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
