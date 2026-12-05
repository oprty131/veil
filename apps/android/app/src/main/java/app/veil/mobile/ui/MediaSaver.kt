package app.veil.mobile.ui

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.widget.Toast
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Saves an attachment no matter where it came from.
 *
 * Received media is an https URL and is handed to Android's DownloadManager.
 * The sender's own staged media is usually a content:// or file:// URL, which
 * DownloadManager cannot fetch. Those are copied into the public Pictures or
 * Movies collection so the Save button works for your own photos and videos
 * too, not only for messages from other people.
 */
fun saveMedia(context: Context, source: String, filename: String) {
    if (source.startsWith("http://") || source.startsWith("https://")) {
        downloadMedia(context, source, filename)
        return
    }
    val safeName = filename
        .replace(Regex("[^A-Za-z0-9._ -]"), "_")
        .ifBlank { "veil-media" }
    Toast.makeText(context, "Saving $safeName", Toast.LENGTH_SHORT).show()
    kotlinx.coroutines.CoroutineScope(Dispatchers.IO).launch {
        val result = runCatching {
            val resolver = context.contentResolver
            val uri = when {
                source.startsWith("content://") -> Uri.parse(source)
                source.startsWith("file://") -> Uri.parse(source)
                else -> Uri.fromFile(File(source))
            }
            val mime = resolver.getType(uri)
                ?: when (safeName.substringAfterLast('.', "").lowercase()) {
                    "mp4", "m4v", "mov", "webm", "mkv", "3gp" -> "video/mp4"
                    "png" -> "image/png"
                    "webp" -> "image/webp"
                    "gif" -> "image/gif"
                    else -> "image/jpeg"
                }
            val isVideo = mime.startsWith("video/")
            val relative = if (isVideo) "${Environment.DIRECTORY_MOVIES}/Veil" else "${Environment.DIRECTORY_PICTURES}/Veil"
            val collection = if (isVideo) {
                if (Build.VERSION.SDK_INT >= 29) MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                else MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            } else {
                if (Build.VERSION.SDK_INT >= 29) MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            }
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, safeName)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                if (Build.VERSION.SDK_INT >= 29) {
                    put(MediaStore.MediaColumns.RELATIVE_PATH, relative)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
            }
            val target = resolver.insert(collection, values)
                ?: throw IllegalStateException("Android could not create the media entry")
            resolver.openOutputStream(target)?.use { output ->
                val input = if (uri.scheme == "file") {
                    File(uri.path ?: throw IllegalStateException("Missing file path")).inputStream()
                } else {
                    resolver.openInputStream(uri) ?: throw IllegalStateException("That file could not be opened")
                }
                input.use { it.copyTo(output) }
            } ?: throw IllegalStateException("Android could not open the media entry")
            if (Build.VERSION.SDK_INT >= 29) {
                resolver.update(
                    target,
                    ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) },
                    null,
                    null,
                )
            }
            target
        }
        withContext(Dispatchers.Main) {
            result.onSuccess {
                Toast.makeText(context, "Saved $safeName", Toast.LENGTH_SHORT).show()
            }.onFailure {
                Toast.makeText(context, "Could not save that file", Toast.LENGTH_SHORT).show()
            }
        }
    }
}
