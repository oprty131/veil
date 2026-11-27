package app.veil.mobile.data

import android.net.Uri

data class OutgoingAttachment(
    val uri: Uri,
    val kind: String,
    val filename: String,
    val size: Long? = null,
)
