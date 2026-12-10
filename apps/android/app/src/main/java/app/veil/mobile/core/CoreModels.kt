package app.veil.mobile.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement

@Serializable
data class User(
    val id: String,
    val username: String,
    val displayName: String,
    val avatarUrl: String? = null,
    val lastSeenAt: String? = null,
)

@Serializable
data class Attachment(
    val id: String,
    val kind: String,
    val filename: String,
    val mime: String,
    val bytes: Long,
    val width: Int? = null,
    val height: Int? = null,
    val durationMs: Long? = null,
    val url: String,
    val sha256: String? = null,
) {
    private companion object {
        val MEDIA_EXT = mapOf(
            "png" to "image", "jpg" to "image", "jpeg" to "image", "gif" to "image",
            "webp" to "image", "heic" to "image", "heif" to "image", "avif" to "image",
            "mp4" to "video", "m4v" to "video", "mov" to "video", "webm" to "video",
            "mkv" to "video", "3gp" to "video",
            "m4a" to "audio", "mp3" to "audio", "ogg" to "audio", "oga" to "audio",
            "opus" to "audio", "wav" to "audio", "aac" to "audio", "flac" to "audio",
            "amr" to "audio", "weba" to "audio", "caf" to "audio",
        )
    }

    val isImage: Boolean get() = kind == "image" || mime.startsWith("image/") || MEDIA_EXT[filename.substringAfterLast('.', "").lowercase()] == "image"
    val isVideo: Boolean get() = kind == "video" || mime.startsWith("video/") || MEDIA_EXT[filename.substringAfterLast('.', "").lowercase()] == "video"
    val isAudio: Boolean get() = kind == "audio" || mime.startsWith("audio/") || MEDIA_EXT[filename.substringAfterLast('.', "").lowercase()] == "audio"
}

@Serializable
data class MessageBody(
    val text: String? = null,
    val caption: String? = null,
    val attachmentIds: List<String>? = null,
    val callId: String? = null,
    val replyAttachmentId: String? = null,
)

@Serializable
data class Message(
    val id: String,
    val seq: String,
    val conversationId: String,
    val senderId: String? = null,
    val clientId: String? = null,
    val type: String,
    val body: MessageBody = MessageBody(),
    val attachments: List<Attachment> = emptyList(),
    val replyTo: String? = null,
    val createdAt: String,
    val editedAt: String? = null,
    val deletedAt: String? = null,
    val archived: Boolean? = null,
)

@Serializable
data class Conversation(
    val id: String,
    val kind: String,
    val title: String? = null,
    val avatarUrl: String? = null,
    val members: List<User> = emptyList(),
    val lastMessage: Message? = null,
    val unreadCount: Int = 0,
    val lastReadSeq: String = "0",
    val peerLastReadSeq: String = "0",
    val peerLastDeliveredSeq: String = "0",
    val latestSeq: String = "0",
    val mutedUntil: String? = null,
    val retentionDays: Int? = null,
    val createdAt: String,
) {
    fun peer(me: String?): User? = members.firstOrNull { it.id != me }
    fun displayTitle(me: String?): String = if (kind == "direct") peer(me)?.displayName ?: "Direct message" else title ?: "Conversation"
    fun with(
        lastMessage: Message? = this.lastMessage,
        unreadCount: Int = this.unreadCount,
        latestSeq: String = this.latestSeq,
        lastReadSeq: String = this.lastReadSeq,
        peerLastReadSeq: String = this.peerLastReadSeq,
        peerLastDeliveredSeq: String = this.peerLastDeliveredSeq,
    ) = copy(
        lastMessage = lastMessage,
        unreadCount = unreadCount,
        latestSeq = latestSeq,
        lastReadSeq = lastReadSeq,
        peerLastReadSeq = peerLastReadSeq,
        peerLastDeliveredSeq = peerLastDeliveredSeq,
    )
}

@Serializable
data class CallParticipant(
    val userId: String,
    val state: String,
)

@Serializable
data class Call(
    val id: String,
    val conversationId: String,
    val initiatorId: String,
    val mode: String,
    val provider: String,
    val status: String,
    val version: Long = 0,
    val participants: List<CallParticipant> = emptyList(),
    val roomName: String? = null,
    val startedAt: String? = null,
    val endedAt: String? = null,
    val createdAt: String,
)

@Serializable
data class IceServerDto(
    val urls: List<String> = emptyList(),
    val username: String? = null,
    val credential: String? = null,
)

@Serializable
data class CallToken(
    val token: String? = null,
    val url: String? = null,
    val roomName: String? = null,
    val iceServers: List<IceServerDto> = emptyList(),
    val provider: String = "sfu",
)

@Serializable
data class CallFrame(val call: Call)

@Serializable
data class CallPresence(
    val userId: String,
    val inCall: Boolean,
    val callId: String? = null,
    val conversationId: String? = null,
    val mode: String? = null,
    val status: String? = null,
    val version: Long = 0,
    val updatedAt: String? = null,
)

@Serializable
data class ProfileFrame(val user: User)

@Serializable
data class ServerSession(
    @SerialName("baseUrl") val baseURL: String,
    val accessToken: String,
    val refreshToken: String,
    val deviceId: String,
    val user: User,
)

@Serializable
data class Device(
    val id: String,
    val name: String,
    val platform: String,
)

@Serializable
data class AuthResult(
    val session: ServerSession,
    val conversations: List<Conversation> = emptyList(),
)

@Serializable
data class OpenResult(
    val conversation: Conversation? = null,
    val messages: List<Message> = emptyList(),
    val hasMore: Boolean = false,
)

@Serializable
data class MessageFrame(val message: Message)

@Serializable
data class MessagePage(
    val messages: List<Message> = emptyList(),
    val hasMore: Boolean = false,
)

@Serializable
data class SearchHit(
    val id: String,
    val conversationId: String,
    val seq: String? = null,
    val type: String? = null,
    val text: String,
    val createdAt: String,
    val senderName: String? = null,
    val title: String? = null,
    val kind: String? = null,
)

@Serializable
data class MediaPath(val path: String)

@Serializable
data class ArchiveRun(
    val id: String,
    @SerialName("finished_at") val finishedAt: String? = null,
    @SerialName("messages_archived") val messagesArchived: Int? = null,
    val bytes: String? = null,
    val error: String? = null,
)

@Serializable
data class ArchiveStatus(
    val telegramConfigured: Boolean = false,
    val archiveAfterDays: Int = 30,
    val segments: Int = 0,
    val segmentBytes: Long = 0,
    val archivedAttachments: Int = 0,
    val archivedAttachmentBytes: Long = 0,
    val recentRuns: List<ArchiveRun> = emptyList(),
)
