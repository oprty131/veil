package app.veil.mobile.data

import android.net.Uri

data class OutgoingAttachment(
    val uri: Uri,
    val kind: String,
    val filename: String,
    val size: Long? = null,
)

/** Progress for an attachment message that is still uploading. */
data class UploadState(
    val uploadId: String,
    val total: Int,
    val completed: Int = 0,
    val failed: String? = null,
    val cancelled: Boolean = false,
)
