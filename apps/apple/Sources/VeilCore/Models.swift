import Foundation

public struct User: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let username: String
    public let displayName: String
    public let avatarUrl: String?
    public let lastSeenAt: String?

    public init(id: String, username: String, displayName: String, avatarUrl: String? = nil, lastSeenAt: String? = nil) {
        self.id = id
        self.username = username
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.lastSeenAt = lastSeenAt
    }
}

public struct Attachment: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: String
    public let filename: String
    public let mime: String
    public let bytes: Int
    public let width: Int?
    public let height: Int?
    public let durationMs: Int?
    public let url: String
    public let sha256: String?

    private static let mediaExtensions: [String: String] = [
        "png": "image", "jpg": "image", "jpeg": "image", "gif": "image", "webp": "image",
        "heic": "image", "heif": "image", "avif": "image",
        "mp4": "video", "m4v": "video", "mov": "video", "webm": "video", "mkv": "video", "3gp": "video",
        "m4a": "audio", "mp3": "audio", "ogg": "audio", "oga": "audio", "opus": "audio",
        "wav": "audio", "aac": "audio", "flac": "audio", "amr": "audio", "weba": "audio", "caf": "audio",
    ]

    private var extensionKind: String? {
        Self.mediaExtensions[(filename as NSString).pathExtension.lowercased()]
    }

    public var isImage: Bool { kind == "image" || mime.hasPrefix("image/") || extensionKind == "image" }
    public var isVideo: Bool { kind == "video" || mime.hasPrefix("video/") || extensionKind == "video" }
    public var isAudio: Bool { kind == "audio" || mime.hasPrefix("audio/") || extensionKind == "audio" }

    public init(id: String, kind: String, filename: String, mime: String, bytes: Int,
                width: Int?, height: Int?, durationMs: Int?, url: String, sha256: String?) {
        self.id = id
        self.kind = kind
        self.filename = filename
        self.mime = mime
        self.bytes = bytes
        self.width = width
        self.height = height
        self.durationMs = durationMs
        self.url = url
        self.sha256 = sha256
    }
}

public struct EmbedInfo: Equatable, Sendable {
    public let url: String
    public let title: String

    public init(url: String, title: String) {
        self.url = url
        self.title = title
    }
}

/// Progress for an attachment message that is still uploading.
public struct UploadState: Equatable, Sendable {
    public let uploadId: String
    public let clientId: String
    public var failed: String? = nil

    public init(uploadId: String, clientId: String) {
        self.uploadId = uploadId
        self.clientId = clientId
    }
}

public struct MessageBody: Codable, Hashable, Sendable {
    public var text: String?
    public var caption: String?
    public var attachmentIds: [String]?
    public var callId: String?
    public var replyAttachmentId: String?

    public init(text: String? = nil, caption: String? = nil, attachmentIds: [String]? = nil,
                callId: String? = nil, replyAttachmentId: String? = nil) {
        self.text = text
        self.caption = caption
        self.attachmentIds = attachmentIds
        self.callId = callId
        self.replyAttachmentId = replyAttachmentId
    }
}

public struct Message: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let seq: String
    public let conversationId: String
    public let senderId: String?
    public let clientId: String?
    public let type: String
    public let body: MessageBody
    public let attachments: [Attachment]
    public let replyTo: String?
    public let createdAt: String
    public let editedAt: String?
    public let deletedAt: String?
    public let archived: Bool?

    public init(id: String, seq: String, conversationId: String, senderId: String?, clientId: String?,
                type: String, body: MessageBody, attachments: [Attachment] = [], replyTo: String? = nil,
                createdAt: String, editedAt: String? = nil, deletedAt: String? = nil, archived: Bool? = nil) {
        self.id = id
        self.seq = seq
        self.conversationId = conversationId
        self.senderId = senderId
        self.clientId = clientId
        self.type = type
        self.body = body
        self.attachments = attachments
        self.replyTo = replyTo
        self.createdAt = createdAt
        self.editedAt = editedAt
        self.deletedAt = deletedAt
        self.archived = archived
    }
}

public struct Conversation: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: String
    public let title: String?
    public let avatarUrl: String?
    public let members: [User]
    public let lastMessage: Message?
    public let unreadCount: Int
    public let lastReadSeq: String
    public var peerLastReadSeq: String? = nil
    public var peerLastDeliveredSeq: String? = nil
    public let latestSeq: String
    public let mutedUntil: String?
    public let retentionDays: Int?
    public let createdAt: String

    public func peer(me: String?) -> User? {
        members.first { $0.id != me }
    }

    public func displayTitle(me: String?) -> String {
        if kind == "direct" { return peer(me: me)?.displayName ?? "Direct message" }
        return title ?? "Conversation"
    }

    public func with(lastMessage: Message? = nil, unreadCount: Int? = nil, lastReadSeq: String? = nil,
                     latestSeq: String? = nil, peerLastReadSeq: String? = nil,
                     peerLastDeliveredSeq: String? = nil) -> Conversation {
        Conversation(id: id, kind: kind, title: title, avatarUrl: avatarUrl, members: members,
                     lastMessage: lastMessage ?? self.lastMessage, unreadCount: unreadCount ?? self.unreadCount,
                     lastReadSeq: lastReadSeq ?? self.lastReadSeq,
                     peerLastReadSeq: peerLastReadSeq ?? self.peerLastReadSeq,
                     peerLastDeliveredSeq: peerLastDeliveredSeq ?? self.peerLastDeliveredSeq,
                     latestSeq: latestSeq ?? self.latestSeq,
                     mutedUntil: mutedUntil, retentionDays: retentionDays, createdAt: createdAt)
    }

    public func replacingMember(_ user: User) -> Conversation {
        Conversation(id: id, kind: kind, title: title, avatarUrl: avatarUrl,
                     members: members.map { $0.id == user.id ? user : $0 },
                     lastMessage: lastMessage, unreadCount: unreadCount,
                     lastReadSeq: lastReadSeq,
                     peerLastReadSeq: peerLastReadSeq, peerLastDeliveredSeq: peerLastDeliveredSeq,
                     latestSeq: latestSeq,
                     mutedUntil: mutedUntil, retentionDays: retentionDays, createdAt: createdAt)
    }
}

public struct AuthTokens: Codable, Sendable {
    public let accessToken: String
    public let refreshToken: String
    public let accessExpiresIn: Int
    public let user: User
    public let deviceId: String
}

public struct MessagePage: Codable, Sendable {
    public let messages: [Message]
    public let hasMore: Bool
}

public struct SendMessageResponse: Codable, Sendable {
    public let message: Message
    public let created: Bool
}

public struct ServerSession: Codable, Identifiable, Hashable, Sendable {
    public let baseURL: String
    public let accessToken: String
    public let refreshToken: String
    public let deviceId: String
    public let user: User
    private enum CodingKeys: String, CodingKey {
        case baseURL = "baseUrl"
        case accessToken, refreshToken, deviceId, user
    }

    public var id: String { deviceId + baseURL }

    public init(baseURL: String, accessToken: String, refreshToken: String, deviceId: String, user: User) {
        self.baseURL = baseURL
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.deviceId = deviceId
        self.user = user
    }
}

public struct Device: Codable, Sendable {
    public let id: String
    public let name: String
    public let platform: String

    public init(id: String, name: String, platform: String) {
        self.id = id
        self.name = name
        self.platform = platform
    }
}

public struct ArchiveRun: Codable, Hashable, Sendable {
    public let id: String
    public let finished_at: String?
    public let messages_archived: Int?
    public let bytes: String?
    public let error: String?
}

public struct ArchiveStatus: Codable, Sendable {
    public let telegramConfigured: Bool
    public let archiveAfterDays: Int
    public let segments: Int
    public let segmentBytes: Int
    public let archivedAttachments: Int
    public let archivedAttachmentBytes: Int
    public let recentRuns: [ArchiveRun]
}

public struct ArchiveConversationStats: Codable, Sendable {
    public let telegramConfigured: Bool
    public let archiveAfterDays: Int
    public let archivedMessages: Int
    public let segments: Int
    public let archivedBytes: Int
    public let pendingMessages: Int
    public let localAttachmentBytes: Int
    public let telegramBytes: Int
}

public struct APIErrorBody: Codable, Sendable {
    public struct Detail: Codable, Sendable {
        public let code: String
        public let message: String
    }
    public let error: Detail
}

public struct IceServer: Codable, Sendable {
    public let urls: [String]
    public let username: String?
    public let credential: String?
}

public struct CallToken: Codable, Sendable {
    public let token: String?
    public let url: String?
    public let roomName: String?
    public let iceServers: [IceServer]?
    public let provider: String
}

public struct InAppBanner: Identifiable, Sendable {
    public let id = UUID()
    public let conversationId: String
    public let senderName: String
    public let avatarUrl: String?
    public let body: String
    public let replyTo: String?

    public init(conversationId: String, senderName: String, avatarUrl: String?, body: String, replyTo: String?) {
        self.conversationId = conversationId
        self.senderName = senderName
        self.avatarUrl = avatarUrl
        self.body = body
        self.replyTo = replyTo
    }
}

public struct CallPresence: Codable, Hashable, Sendable {
    public let userId: String
    public let inCall: Bool
    public let callId: String?
    public let conversationId: String?
    public let mode: String?
    public let status: String?
    public let version: Int?
    public let updatedAt: String?
}

public struct CallSummary: Codable, Identifiable, Hashable, Sendable {
    public struct Participant: Codable, Hashable, Sendable {
        public let userId: String
        public let state: String
    }
    public let id: String
    public let conversationId: String
    public let initiatorId: String
    public let mode: String
    public let provider: String
    public let status: String
    public var version: Int? = nil
    public let participants: [Participant]
    public let roomName: String?
    public let startedAt: String?
    public let endedAt: String?
    public let createdAt: String
}