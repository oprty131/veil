package app.veil.mobile.data

import android.net.Uri
import java.io.File

data class OutgoingAttachment(
    val uri: Uri,
    val kind: String,
    val filename: String,
    val size: Long? = null,
    /** Present for recordings that already live in the app cache. */
    val localFile: File? = null,
)

/** State for one attachment that is being uploaded inside a message. */
data class UploadState(
    val uploadId: String,
    val clientId: String,
    val failed: String? = null,
    /** False while the atomic upload+send call is already running. */
    val cancellable: Boolean = true,
)
