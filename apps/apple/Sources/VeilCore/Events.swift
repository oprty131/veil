import Foundation

public struct AuthResult: Codable, Sendable {
    public let session: ServerSession
    public let conversations: [Conversation]
}

public struct OpenResult: Codable, Sendable {
    public let conversation: Conversation?
    public let messages: [Message]
    public let hasMore: Bool
}

public struct SearchHit: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let conversationId: String
    public let seq: String
    public let type: String?
    public let text: String
    public let createdAt: String
    public let senderName: String?
    public let title: String?
    public let kind: String?
}

public struct MediaPath: Codable, Sendable {
    public let path: String
}

public struct RealtimeStatus: Codable, Sendable {
    public let message: String?
}

public enum VeilEvent {
    case messageNew(Message)
    case messageUpdated(Message)
    case typing(conversationId: String, userId: String, state: String)
    case read(conversationId: String, userId: String, upToSeq: String)
    case presence(userId: String, online: Bool, lastSeenAt: String?)
    case profileUpdated(User)
    case sessionUpdated(ServerSession)
    case callRing(CallSummary)
    case callState(CallSummary)
    case callSignal(callId: String, from: String, data: [String: Any])
    case uploadProgress(uploadId: String, completed: Int, total: Int)
    case uploadFinished(uploadId: String, message: Message)
    case uploadFailed(uploadId: String, reason: String)
    case uploadCancelled(uploadId: String)
    case sessionExpired
    case realtimeConnected
    case realtimeDisconnected
    case realtimeError(String)
    case raw(String, [String: Any])

    public static func parse(_ text: String) -> VeilEvent? {
        guard let data = text.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let object = raw as? [String: Any],
              let name = object["event"] as? String else { return nil }
        let payload = object["data"] as? [String: Any] ?? [:]
        func decode<T: Decodable>(_ type: T.Type) -> T? {
            guard let raw = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
            return try? JSONDecoder().decode(T.self, from: raw)
        }
        switch name {
        case "message.new", "message.ack":
            if let message = decode(EventFrame.self)?.message { return .messageNew(message) }
        case "message.updated":
            if let message = decode(EventFrame.self)?.message { return .messageUpdated(message) }
        case "typing":
            if let frame = decode(TypingFrame.self) {
                return .typing(conversationId: frame.conversationId, userId: frame.userId, state: frame.state)
            }
        case "read":
            if let frame = decode(ReadFrame.self) {
                return .read(conversationId: frame.conversationId, userId: frame.userId, upToSeq: frame.upToSeq)
            }
        case "presence":
            if let frame = decode(PresenceFrame.self) {
                return .presence(userId: frame.userId, online: frame.online, lastSeenAt: frame.lastSeenAt)
            }
        case "profile.updated":
            if let user = decode(ProfileFrame.self)?.user { return .profileUpdated(user) }
        case "session.updated":
            if let session = decode(ServerSession.self) { return .sessionUpdated(session) }
        case "call.ring":
            if let call = decode(CallFrame.self)?.call { return .callRing(call) }
        case "call.state":
            if let call = decode(CallFrame.self)?.call { return .callState(call) }
        case "call.signal":
            return .callSignal(
                callId: payload["callId"] as? String ?? "",
                from: payload["from"] as? String ?? "",
                data: payload["data"] as? [String: Any] ?? [:]
            )
        case "upload.progress":
            return .uploadProgress(
                uploadId: payload["uploadId"] as? String ?? "",
                completed: payload["completed"] as? Int ?? 0,
                total: payload["total"] as? Int ?? 1
            )
        case "upload.finished":
            if let frame = decode(EventFrame.self) {
                return .uploadFinished(uploadId: payload["uploadId"] as? String ?? "", message: frame.message)
            }
        case "upload.failed":
            let reason = (payload["error"] as? [String: Any])?["message"] as? String ?? "Upload failed"
            return .uploadFailed(uploadId: payload["uploadId"] as? String ?? "", reason: reason)
        case "upload.cancelled":
            return .uploadCancelled(uploadId: payload["uploadId"] as? String ?? "")
        case "session.expired":
            return .sessionExpired
        case "realtime.connected":
            return .realtimeConnected
        case "realtime.disconnected":
            return .realtimeDisconnected
        case "realtime.error":
            return .realtimeError(decode(RealtimeStatus.self)?.message ?? "Realtime connection lost")
        default:
            return .raw(name, payload)
        }
        return .raw(name, payload)
    }
}

private struct EventFrame: Codable { let message: Message }
private struct TypingFrame: Codable { let conversationId: String; let userId: String; let state: String }
private struct ReadFrame: Codable { let conversationId: String; let userId: String; let upToSeq: String }
private struct PresenceFrame: Codable { let userId: String; let online: Bool; let lastSeenAt: String? }
private struct CallFrame: Codable { let call: CallSummary }
private struct ProfileFrame: Codable { let user: User }
