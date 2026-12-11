import Foundation
import Combine
import UniformTypeIdentifiers
import ImageIO
import AVFoundation
#if os(iOS)
import UIKit
import BackgroundTasks
#endif
import AVFoundation
#if canImport(UserNotifications)
import UserNotifications
#endif

public enum AppPhase: Equatable {
    case loading
    case signedOut
    case ready
    case failed(String)
}

@MainActor
public final class AppModel: ObservableObject {
    /// Process-wide instance so background refresh can reach the live session.
    public static let shared = AppModel()

    @Published public private(set) var phase: AppPhase = .loading
    @Published public private(set) var session: ServerSession?
    @Published public private(set) var conversations: [Conversation] = []
    @Published public private(set) var selectedId: String?
    @Published public private(set) var messages: [String: [Message]] = [:]
    @Published public private(set) var hasMore: [String: Bool] = [:]
    @Published public private(set) var loadingConversation: String?
    @Published public private(set) var sendingCount = 0
    public var isSending: Bool { sendingCount > 0 }
    @Published public private(set) var isUploading = false
    @Published public private(set) var uploads: [String: UploadState] = [:]
    public let maxAttachments = 10
    @Published public var replyingTo: Message?
    @Published public var replyingAttachmentId: String?
    /// Scroll request from the composer reply banner or a notification.
    @Published public var jumpRequest: String?
    /// Local previews for media the user just sent, keyed by the server
    /// attachment id. The sender should never have to download their own file.
    @Published public private(set) var localPreviews: [String: URL] = [:]
    @Published public var editing: Message?
    private var embedCache: [String: EmbedInfo?] = [:]
    private var pendingSends: [String: PendingSend] = [:]
    @Published public private(set) var realtimeConnected = false
    @Published public private(set) var onlineUserIds: Set<String> = []
    @Published public private(set) var peerTyping: Set<String> = []
    @Published public private(set) var mediaPaths: [String: URL] = [:]
    @Published public var draft = ""
    /// Drafts belong to the conversation they were typed in. Switching DMs
    /// must neither leak one draft into another nor silently destroy it.
    private var drafts: [String: String] = [:]
    @Published public var errorMessage: String?
    @Published public var searchText = ""
    @Published public private(set) var searchUsers: [User] = []
    @Published public private(set) var searchHits: [SearchHit] = []
    @Published public private(set) var isSearching = false
    @Published public private(set) var archiveStatus: ArchiveStatus?
    @Published public private(set) var activeCall: CallSummary?
    /// Server-authoritative rooms keyed by conversation. This is populated
    /// even when this device has not joined the media session, so a second
    /// device (or the other participant) can see that a call is already in
    /// progress and join it instead of being offered a brand-new call.
    @Published public private(set) var ongoingCalls: [String: CallSummary] = [:]
    /// Server-authoritative in-call state for each DM peer. This is global to
    /// the person, not limited to the conversation currently on screen.
    @Published public private(set) var peerCalls: [String: CallPresence] = [:]
    @Published public var callMinimized = false
    @Published public var inAppBanner: InAppBanner?
    /// Starts false so a background notification reply process cannot claim
    /// foreground presence before the UI actually appears.
    public var isAppActive = false
    private var presenceHeartbeat: Task<Void, Never>?
    private var presenceState: String?
    private var bannerTask: Task<Void, Never>?
    private var incomingRingTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempts = 0
    /// Guards against a second reconnect pass starting while a rebuild is
    /// already in flight. Two overlapping rebuilds used to replace each other's
    /// SFU peer and made the call look like it was reconnecting continuously.
    private var reconnectInFlight = false
    private var callRefreshFailures = 0
    private var restoringCall = false
    /// Orphaned joined rows are only relinquished once per process launch, not
    /// on every socket reconnect (which could otherwise end a call another
    /// device is legitimately carrying).
    private var coldStartCallReconciled = false
    /// Calls the user dismissed locally. Late `call.ring`/`call.state` frames
    /// must not put the call screen back after a hang-up or decline.
    private var dismissedCallIds = Set<String>()
    /// Highest call-state version seen per room. A delayed `call.state` frame
    /// from before a rejoin must not close or overwrite the newer room state.
    private var callVersions: [String: Int] = [:]
    /// Serializes server-side call mutations (start/accept/decline/end). The UI
    /// clears immediately, but a new REST call.start must not race an in-flight
    /// call.end for a room the server may still consider open.
    private var callTransitionBusy = false
    private var callTransitionWaiters: [CheckedContinuation<Void, Never>] = []
    @Published public private(set) var incomingCall: CallSummary?
    @Published public private(set) var callStatus = "idle"
    @Published public private(set) var callError: String?
    @Published public var micEnabled = true
    @Published public var cameraEnabled = false
    @Published public var screenSharing = false
    @Published public private(set) var screenSessionToken: String?
    private var screenMonitorTask: Task<Void, Never>?
    @Published public private(set) var pushStatus = ""
    /// Set when the OS says camera access is denied; the call UI offers Settings.
    @Published public var cameraPermissionDenied = false
    @Published public private(set) var callRevision = 0
    public private(set) lazy var callController = CallController()

    private var coreFailure: String?
    private lazy var core: VeilCoreClient? = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Veil", isDirectory: true)
        do {
            return try VeilCoreClient(appDirectory: support) { [weak self] text in
                Task { @MainActor [weak self] in self?.consume(text) }
            }
        } catch {
            coreFailure = error.localizedDescription
            return nil
        }
    }()
    private var lastTypingSent: [String: Date] = [:]
    /// A Phone > Recents / Siri redial can arrive before auth.restore finishes.
    private var pendingDialHandle: String?
    /// A notification tap can arrive before auth.restore finishes.
    private var pendingConversationId: String?
    /// Inline notification replies can arrive before the native core and saved
    /// session finish restoring. Keep the text and deliver it once ready.
    private var pendingNotificationReplies: [(conversationId: String, text: String)] = []
    private var typingReset: [String: Task<Void, Never>] = [:]

    @Published public var browserURL: URL?
    public var currentUser: User? { session?.user }
    public var me: String? { session?.user.id }
    public var selectedConversation: Conversation? {
        guard let selectedId else { return nil }
        return conversations.first { $0.id == selectedId }
    }
    public var selectedPeer: User? { selectedConversation?.peer(me: me) }
    public var selectedMessages: [Message] {
        guard let selectedId else { return [] }
        return messages[selectedId] ?? []
    }

    public init() {
        // Signed media URLs are stable for an hour; a real disk cache keeps
        // photos instant when a conversation is reopened or the app relaunches.
        URLCache.shared = URLCache(memoryCapacity: 64 * 1024 * 1024,
                                   diskCapacity: 512 * 1024 * 1024,
                                   diskPath: "VeilHTTP")
        #if os(iOS)
        CallKitManager.shared.model = self
        #endif
        #if canImport(UserNotifications)
        VeilNotifications.registerCategories()
        UNUserNotificationCenter.current().delegate = VeilNotificationDelegate.shared
        VeilNotificationDelegate.shared.model = self
        #endif
        Task { await bootstrap() }
    }


    public func bootstrap() async {
        #if DEBUG
        if ProcessInfo.processInfo.environment["VEIL_UITEST"] == "1" {
            seedUITestState()
            return
        }
        #endif
        guard let core else {
            phase = .failed(coreFailure ?? "Veil could not start its native core.")
            return
        }
        guard var saved = SessionStore.shared.loadSession() else {
            phase = .signedOut
            return
        }
        // Migrate sessions created by the old self-hosted/localhost builds and
        // by the AWS-hosted instabox address, which many mobile networks cannot
        // reach. Both move to the Cloudflare edge the media already uses.
        if saved.baseURL.contains("localhost")
            || saved.baseURL.contains("10.0.2.2")
            || saved.baseURL.contains("instabox.tech")
            || saved.baseURL.contains("media.peeky.cc/api") {
            saved = ServerSession(
                baseURL: VeilDefaults.hostedAPIURL,
                accessToken: saved.accessToken,
                refreshToken: saved.refreshToken,
                deviceId: saved.deviceId,
                user: saved.user
            )
            SessionStore.shared.saveSession(saved)
        }
        do {
            let args = ["session": try encode(saved)]
            let result = try await core.sendDecodable(AuthResult.self, command: "auth.restore", args)
            applyAuth(result)
        } catch {
            SessionStore.shared.saveSession(nil)
            session = nil
            phase = .signedOut
        }
    }

    /// Display names are always editable; the server enforces the seven-day
    /// cooldown on usernames and returns a clear message when it is too soon.
    public func updateProfile(displayName: String?, username: String?) async throws {
        guard let core else { throw NSError(domain: "Veil", code: 1, userInfo: [NSLocalizedDescriptionKey: "The core is not ready"]) }
        var args: [String: Any] = [:]
        if let displayName { args["displayName"] = displayName }
        if let username { args["username"] = username }
        let user = try await core.sendDecodable(User.self, command: "profile.update", args)
        if user.id == me, let current = session {
            let updated = ServerSession(baseURL: current.baseURL, accessToken: current.accessToken,
                                        refreshToken: current.refreshToken, deviceId: current.deviceId,
                                        user: user)
            session = updated
            SessionStore.shared.saveSession(updated)
        }
        conversations = conversations.map { $0.replacingMember(user) }
    }

    public func changePassword(oldPassword: String, newPassword: String) async throws {
        guard let core else {
            throw NSError(domain: "Veil", code: 1, userInfo: [NSLocalizedDescriptionKey: "The core is not ready"])
        }
        _ = try await core.sendDecodable([String: Bool].self, command: "profile.password", [
            "oldPassword": oldPassword,
            "newPassword": newPassword,
        ])
    }

    public func login(username: String, password: String) async {
        await authenticate(command: "auth.login", args: [
            "baseUrl": normalizedServerURL(),
            "username": username,
            "password": password,
        ])
    }

    public func register(username: String, password: String, displayName: String) async {
        await authenticate(command: "auth.register", args: [
            "baseUrl": normalizedServerURL(),
            "username": username,
            "password": password,
            "displayName": displayName,
        ])
    }

    private func authenticate(command: String, args: [String: Any]) async {
        guard let core else { return }
        if case .failed = phase { return }
        phase = .loading
        do {
            var clean = args
            clean["device"] = try encode(SessionStore.shared.device())
            let result = try await core.sendDecodable(AuthResult.self, command: command, clean)
            applyAuth(result)
        } catch {
            phase = .signedOut
            errorMessage = error.localizedDescription
        }
    }

    #if DEBUG
    /// Deterministic local state for XCUITests: no network, no credentials.
    private func seedUITestState() {
        let meUser = User(id: "uitest-me", username: "uitest", displayName: "UI Tester")
        let peer = User(id: "uitest-peer", username: "testpeer", displayName: "Test Peer")
        let start = Date().addingTimeInterval(-7_200)
        let formatter = ISO8601DateFormatter()
        // The server returns millisecond timestamps. Seed the UI fixture the
        // same way so a parser that only accepts whole seconds is caught.
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var seeded: [Message] = []
        for index in 1...60 {
            let text: String
            switch index {
            case 59: text = "Newest message"
            case 60: text = "https://example.com"
            default: text = "Message \(index)"
            }
            seeded.append(Message(
                id: "uitest-message-\(index)",
                seq: String(index),
                conversationId: "uitest-conversation",
                senderId: index % 3 == 0 ? meUser.id : peer.id,
                clientId: nil,
                type: "text",
                body: MessageBody(text: text),
                createdAt: formatter.string(from: start.addingTimeInterval(Double(index) * 60))
            ))
        }
        let conversation = Conversation(
            id: "uitest-conversation",
            kind: "direct",
            title: nil,
            avatarUrl: nil,
            members: [meUser, peer],
            lastMessage: seeded.last,
            unreadCount: 0,
            lastReadSeq: "60",
            latestSeq: "60",
            mutedUntil: nil,
            retentionDays: nil,
            createdAt: formatter.string(from: start)
        )
        session = ServerSession(
            baseURL: "https://api.peeky.cc",
            accessToken: "uitest-token",
            refreshToken: "uitest-refresh",
            deviceId: "uitest-device",
            user: meUser
        )
        conversations = [conversation]
        messages = ["uitest-conversation": seeded]
        selectedId = nil
        phase = .ready

        let environment = ProcessInfo.processInfo.environment
        if environment["VEIL_UITEST_CALL"] == "1" {
            selectedId = "uitest-conversation"
            let joined = environment["VEIL_UITEST_CALL_JOINED"] == "1"
            let alone = environment["VEIL_UITEST_CALL_ALONE"] == "1"
            let age: TimeInterval = alone ? 20 : 2
            let callStart = Date().addingTimeInterval(-age)
            let call = CallSummary(
                id: "uitest-call",
                conversationId: "uitest-conversation",
                initiatorId: meUser.id,
                mode: "video",
                provider: "sfu",
                status: "active",
                participants: [
                    CallSummary.Participant(userId: meUser.id, state: "joined"),
                    CallSummary.Participant(
                        userId: peer.id,
                        state: joined ? "joined" : (alone ? "missed" : "invited")
                    ),
                ],
                roomName: nil,
                startedAt: formatter.string(from: callStart),
                endedAt: nil,
                createdAt: formatter.string(from: callStart)
            )
            ongoingCalls[call.conversationId] = call
            activeCall = call
            callStatus = "connected"
            micEnabled = false
            cameraEnabled = false
            screenSharing = false
            if environment["VEIL_UITEST_CALL_FAILED"] == "1" {
                callStatus = "failed"
                callError = "Network has failed. Please check your connection."
            }
        } else if environment["VEIL_UITEST_CALL_REMOTE"] == "1" {
            let callStart = Date().addingTimeInterval(-4)
            ongoingCalls["uitest-conversation"] = CallSummary(
                id: "uitest-remote-call",
                conversationId: "uitest-conversation",
                initiatorId: peer.id,
                mode: "audio",
                provider: "sfu",
                status: "active",
                participants: [
                    CallSummary.Participant(userId: meUser.id, state: "left"),
                    CallSummary.Participant(userId: peer.id, state: "joined"),
                ],
                roomName: nil,
                startedAt: formatter.string(from: callStart),
                endedAt: nil,
                createdAt: formatter.string(from: callStart)
            )
            activeCall = nil
            incomingCall = nil
            callStatus = "idle"
        }
    }
    #endif

    private func applyAuth(_ result: AuthResult) {
        session = result.session
        SessionStore.shared.saveSession(result.session)
        conversations = sort(result.conversations)
        phase = .ready
        Task { await deliverPendingNotificationReplies() }
        if let pendingConversationId {
            self.pendingConversationId = nil
            Task { await openConversation(id: pendingConversationId) }
        }
        if let handle = pendingDialHandle {
            pendingDialHandle = nil
            Task { await startCall(withHandle: handle) }
        }
        #if os(iOS)
        // The iPhone/iPad shell is a NavigationStack, so a DM is pushed when
        // tapped. Warm the newest conversation in the background anyway: by the
        // time it is opened, its messages are already on screen.
        if let selectedId {
            Task { await loadConversation(selectedId) }
        } else if let first = conversations.first {
            Task { await prefetchConversation(first.id) }
        }
        #else
        if selectedId == nil, let first = conversations.first {
            selectedId = first.id
            Task { await loadConversation(first.id) }
        } else if let selectedId {
            Task { await loadConversation(selectedId) }
        }
        #endif
        // A relaunch during a call should return to that room rather than
        // leaving the user with no way to clear or rejoin it.
        Task { await restoreActiveCall() }
        Task { await refreshPeerCallPresence() }
    }

    /// Register a user-supplied ntfy/Bark relay so notifications still arrive
    /// when iOS suspends or force-quits the app.
    public func registerPushRelay(_ value: String) async {
        let token = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, let core else { return }
        do {
            _ = try await core.send("push.register", ["token": token, "platform": "unknown"])
            pushStatus = "Relay registered"
        } catch {
            pushStatus = "Relay failed: " + error.localizedDescription
        }
    }

    /// Presence is an explicit foreground heartbeat. Socket reconnects,
    /// background refresh, push delivery and notification replies never make
    /// someone look online.
    public func setAppActive(_ active: Bool) {
        isAppActive = active
        updatePresence()
        if active, let selectedId {
            Task { await markRead(selectedId) }
        }
    }

    private func updatePresence() {
        guard phase == .ready, session != nil, realtimeConnected, let core else {
            presenceHeartbeat?.cancel()
            presenceHeartbeat = nil
            return
        }
        let state = isAppActive ? "active" : "background"
        if presenceState != state || isAppActive {
            presenceState = state
            Task {
                let frame: [String: Any] = ["t": "presence", "state": state]
                _ = try? await core.send("realtime.send", ["frame": frame])
            }
        }
        presenceHeartbeat?.cancel()
        presenceHeartbeat = nil
        guard isAppActive else { return }
        presenceHeartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard !Task.isCancelled, let self else { return }
                guard self.isAppActive, self.realtimeConnected, let core = self.core else { continue }
                let frame: [String: Any] = ["t": "presence", "state": "active"]
                _ = try? await core.send("realtime.send", ["frame": frame])
            }
        }
    }

    private func installedDeliveredFrames() {
        guard let id = selectedId, let latest = messages[id]?.last else { return }
        markDelivered(id, seq: latest.seq)
    }

    private func markDelivered(_ conversationId: String, seq: String) {
        guard realtimeConnected, let core else { return }
        Task {
            let frame: [String: Any] = [
                "t": "delivered",
                "conversationId": conversationId,
                "upToSeq": seq,
            ]
            _ = try? await core.send("realtime.send", ["frame": frame])
        }
    }

    public func openNotificationConversation(_ conversationId: String) {
        Task { await openConversation(id: conversationId) }
    }

    public func replyFromNotification(conversationId: String, text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        pendingNotificationReplies.append((conversationId, value))
        Task { await deliverPendingNotificationReplies() }
    }

    private func deliverPendingNotificationReplies() async {
        guard phase == .ready, session != nil, core != nil else { return }
        while !pendingNotificationReplies.isEmpty {
            let pending = pendingNotificationReplies.removeFirst()
            await sendText(
                pending.text,
                conversationId: pending.conversationId,
                markReadAfterSend: false
            )
        }
    }

    /// Receipt text only belongs on the newest outgoing message. Older
    /// messages do not need a repeated label, and a deleted message cannot be
    /// replied to or read in any meaningful way.
    public func receiptStatus(conversation: Conversation, message: Message) -> String? {
        guard message.senderId == me, message.deletedAt == nil,
              let seq = Int(message.seq) else { return nil }
        if let read = Int(conversation.peerLastReadSeq ?? "0"), read >= seq {
            return "Seen"
        }
        if let delivered = Int(conversation.peerLastDeliveredSeq ?? "0"), delivered >= seq {
            return "Delivered"
        }
        return "Sent"
    }

    /// A server-known room for this DM, whether or not this device is in it.
    public func ongoingCall(for conversationId: String) -> CallSummary? {
        guard let call = ongoingCalls[conversationId],
              call.status == "ringing" || call.status == "active" else { return nil }
        // A dormant/stale room whose last participant left must not keep a
        // ticking "Ongoing Call" card on screen. Only show a live room while
        // somebody is actually joined.
        guard call.participants.contains(where: { $0.state == "joined" }) else { return nil }
        return call
    }

    /// Green "in a call" state is driven by the authoritative participant list,
    /// not by the local call screen. It therefore appears on the other person's
    /// device as soon as the server marks them joined.
    public func isUserInCall(_ userId: String) -> Bool {
        if peerCalls[userId]?.inCall == true { return true }
        if let call = activeCall, call.status == "active",
           call.participants.contains(where: { $0.userId == userId && $0.state == "joined" }) {
            return true
        }
        return ongoingCalls.values.contains { call in
            call.status == "active" &&
                call.participants.contains(where: { $0.userId == userId && $0.state == "joined" })
        }
    }

    private func applyPeerCallPresence(_ presence: CallPresence) {
        guard presence.userId != me else { return }
        if let current = peerCalls[presence.userId] {
            if current.callId == presence.callId {
                if (presence.version ?? 0) < (current.version ?? 0) { return }
            } else if let old = current.updatedAt.flatMap({ VeilFormat.date($0) }),
                      let new = presence.updatedAt.flatMap({ VeilFormat.date($0) }),
                      new < old {
                // Different rooms cannot share a version. The server timestamp
                // is the tie-breaker so a late "ended" from the previous call
                // cannot clear a genuinely newer call.
                return
            }
        }
        if presence.inCall {
            peerCalls[presence.userId] = presence
        } else {
            peerCalls.removeValue(forKey: presence.userId)
        }
    }

    /// Refresh peer call indicators after launch or a socket reconnect. A
    /// successful empty response means nobody is in a call and clears stale
    /// entries; a failed request leaves the last known state untouched.
    public func refreshPeerCallPresence() async {
        guard phase == .ready, session != nil, let core else { return }
        guard let list = try? await core.sendDecodable([CallPresence].self, command: "call.presence") else { return }
        let ids = Set(list.map(\.userId))
        peerCalls = peerCalls.filter { ids.contains($0.key) }
        for presence in list { applyPeerCallPresence(presence) }
    }

    private func rememberOngoing(_ call: CallSummary) {
        guard call.status == "ringing" || call.status == "active" else { return }
        ongoingCalls[call.conversationId] = call
    }

    private func forgetOngoingCall(_ call: CallSummary) {
        if ongoingCalls[call.conversationId]?.id == call.id {
            ongoingCalls.removeValue(forKey: call.conversationId)
        }
    }

    /// Reconcile every live room after a cold launch or reconnect. Calls are
    /// still never auto-joined; only invitations are restored automatically.
    public func refreshOngoingCalls() async {
        guard phase == .ready, session != nil, let core else { return }
        guard let calls = try? await core.sendDecodable([CallSummary].self, command: "call.active") else { return }
        var next: [String: CallSummary] = [:]
        for call in calls where call.status == "ringing" || call.status == "active" {
            next[call.conversationId] = call
        }
        ongoingCalls = next
        if let active = activeCall,
           let fresh = calls.first(where: { $0.id == active.id }) {
            activeCall = fresh
        }
    }

    public func refreshConversations() async {
        guard let core, session != nil else { return }
        do {
            let list = try await core.sendDecodable([Conversation].self, command: "chat.list")
            conversations = sort(list)
            if let selectedId, !conversations.contains(where: { $0.id == selectedId }) {
                self.selectedId = nil
                messages[selectedId] = nil
            }
        } catch {
            if case .failed = phase { return }
        }
    }

#if os(iOS)
    private static let backgroundRefreshID = "app.veil.refresh"

    /// Ask iOS for a background app refresh. Without an APNs key this is what
    /// lets local notifications arrive while the app sits in the background.
    public func scheduleBackgroundRefresh() {
        guard phase == .ready else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.backgroundRefreshID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    public func performBackgroundRefresh() async {
        defer { scheduleBackgroundRefresh() }
        guard phase == .ready, session != nil else { return }
        await refreshConversations()
        let defaults = UserDefaults.standard
        for conversation in conversations where conversation.unreadCount > 0 {
            guard let message = conversation.lastMessage, message.senderId != me else { continue }
            let key = "veil.notified." + conversation.id
            if defaults.string(forKey: key) == message.id { continue }
            let sender = conversation.members.first { $0.id == message.senderId }
            let title = sender?.displayName ?? "Veil"
            let body = message.body.text ?? message.body.caption
                ?? (message.attachments.contains(where: { $0.isAudio }) ? "Voice message"
                    : message.attachments.contains(where: { $0.isVideo }) ? "Video"
                    : message.attachments.contains(where: { $0.isImage }) ? "Photo"
                    : "New message")
            VeilNotifications.postMessage(title: title, body: body,
                                          conversationId: conversation.id,
                                          messageId: message.id)
            defaults.set(message.id, forKey: key)
        }
    }
#endif

    public func select(_ conversation: Conversation) async {
        if selectedId != conversation.id {
            let previousId = selectedId
            if let previousId { drafts[previousId] = draft }
            selectedId = conversation.id
            draft = drafts[conversation.id] ?? ""
            replyingTo = nil
            replyingAttachmentId = nil
            editing = nil
        }
        if messages[conversation.id] == nil {
            await loadConversation(conversation.id)
        } else if isAppActive {
            await markRead(conversation.id)
        }
    }

    public func loadConversation(_ id: String) async {
        guard let core, loadingConversation != id else { return }
        loadingConversation = id
        defer { loadingConversation = nil }
        do {
            let result = try await core.sendDecodable(OpenResult.self, command: "chat.open", [
                "conversationId": id,
                "limit": 500,
            ])
            messages[id] = merge(messages[id] ?? [], result.messages).sorted(by: messageOrder)
            hasMore[id] = result.hasMore
            if let conversation = result.conversation { replace(conversation) }
            if isAppActive { await markRead(id) }
            installedDeliveredFrames()
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        // Pull the rest of the history while the conversation is on screen, so
        // there is no "load earlier" step.
        var guardCount = 0
        while hasMore[id] == true, guardCount < 6, selectedId == id, let first = messages[id]?.first?.seq {
            guardCount += 1
            do {
                let page = try await core.sendDecodable(MessagePage.self, command: "chat.older", [
                    "conversationId": id,
                    "before": first,
                    "limit": 500,
                ])
                messages[id] = merge(messages[id] ?? [], page.messages).sorted(by: messageOrder)
                hasMore[id] = page.hasMore
                if page.messages.isEmpty { break }
            } catch {
                break
            }
        }
    }

    /// Loads messages into memory without selecting or marking them read, so
    /// opening the chat is instant and the unread badge stays honest.
    public func prefetchConversation(_ id: String) async {
        guard let core, messages[id] == nil, loadingConversation != id else { return }
        do {
            let result = try await core.sendDecodable(OpenResult.self, command: "chat.open", [
                "conversationId": id,
                "limit": 500,
            ])
            messages[id] = merge(messages[id] ?? [], result.messages).sorted(by: messageOrder)
            hasMore[id] = result.hasMore
        } catch {
            // Prefetch is best effort; opening the chat will retry.
        }
    }

    public func loadOlder(_ id: String) async {
        guard let core, hasMore[id] == true, loadingConversation != id,
              let before = messages[id]?.first?.seq else { return }
        loadingConversation = id
        defer { loadingConversation = nil }
        do {
            let page = try await core.sendDecodable(MessagePage.self, command: "chat.older", [
                "conversationId": id,
                "before": before,
                "limit": 60,
            ])
            let merged = merge(messages[id] ?? [], page.messages)
            messages[id] = merged.sorted(by: messageOrder)
            hasMore[id] = page.hasMore
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func sendDraft() async {
        guard let id = selectedId else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let clientId = UUID().uuidString.lowercased()
        let target = replyingTo
        let attachmentTarget = replyingAttachmentId
        replyingTo = nil
        replyingAttachmentId = nil
        let optimistic = Message(
            id: "local-" + clientId,
            seq: String(Int64.max),
            conversationId: id,
            senderId: me,
            clientId: clientId,
            type: "text",
            body: MessageBody(text: text, replyAttachmentId: attachmentTarget),
            replyTo: target?.id,
            createdAt: ISO8601DateFormatter().string(from: Date())
        )
        if selectedId == id { draft = "" }
        insert(optimistic)
        await sendText(text, conversationId: id, clientId: clientId, optimistic: optimistic,
                       replyTo: target?.id, replyAttachmentId: attachmentTarget)
    }

    public func sendText(
        _ text: String,
        conversationId: String,
        clientId: String = UUID().uuidString.lowercased(),
        optimistic: Message? = nil,
        replyTo: String? = nil,
        replyAttachmentId: String? = nil,
        markReadAfterSend: Bool = true
    ) async {
        guard let core else { return }
        sendingCount += 1
        defer { sendingCount = max(0, sendingCount - 1) }
        do {
            let message = try await core.sendDecodable(Message.self, command: "message.send", [
                "clientId": clientId,
                "conversationId": conversationId,
                "type": "text",
                "body": ["text": text, "replyAttachmentId": replyAttachmentId ?? NSNull()] as [String: Any],
                "replyTo": replyTo ?? NSNull(),
            ])
            insert(message)
            // Replying from a notification must not pretend the whole
            // conversation was opened and read.
            if markReadAfterSend, isAppActive { await markRead(conversationId) }
        } catch {
            if let optimistic { removeMessage(optimistic) }
            if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft = text }
            errorMessage = error.localizedDescription
        }
    }

    public struct OutgoingAttachment: Sendable {
        public let url: URL
        public let kind: String
        public let filename: String
        public let size: Int?
        public init(url: URL, kind: String, filename: String, size: Int? = nil) {
            self.url = url
            self.kind = kind
            self.filename = filename
            self.size = size
        }
    }

    /// Sends every picked item as ONE message. The bubble appears instantly with
    /// local previews; uploads run in the native core with progress events and
    /// can be cancelled from the bubble.
    private final class PendingItem {
        let localId: String
        var url: URL
        var filename: String
        var mime: String
        let kind: String
        var uploadedId: String?
        var width: Int?
        var height: Int?
        var durationMs: Int?
        var attempts = 0

        init(localId: String, url: URL, filename: String, mime: String, kind: String) {
            self.localId = localId
            self.url = url
            self.filename = filename
            self.mime = mime
            self.kind = kind
        }
    }

    private final class PendingSend {
        let clientId: String
        let conversationId: String
        var caption: String
        var replyId: String?
        var replyAttachmentId: String?
        var items: [PendingItem]
        var sending = false

        init(clientId: String, conversationId: String, caption: String, replyId: String?, replyAttachmentId: String?, items: [PendingItem]) {
            self.clientId = clientId
            self.conversationId = conversationId
            self.caption = caption
            self.replyId = replyId
            self.replyAttachmentId = replyAttachmentId
            self.items = items
        }
    }

    /// Sends every picked item as ONE message. The bubble appears immediately and
    /// each attachment uploads on its own with its own spinner, cancel and retry.
    public func sendAttachments(_ items: [OutgoingAttachment], caption: String? = nil, replyTo: Message? = nil) {
        guard let core, let id = selectedId, !items.isEmpty else { return }
        guard items.count <= maxAttachments else {
            errorMessage = "You can attach up to \(maxAttachments) files per message."
            return
        }
        let clientId = UUID().uuidString.lowercased()
        let trimmed = (caption ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let type: String
        if items.allSatisfy({ $0.kind == "image" }) {
            type = "image"
        } else if items.allSatisfy({ $0.kind == "video" }) {
            type = "video"
        } else if items.allSatisfy({ $0.kind == "audio" }) {
            type = "audio"
        } else {
            type = "file"
        }
        let attachmentTarget = replyingAttachmentId
        let optimistic = Message(
            id: "local-" + clientId,
            seq: String(Int64.max),
            conversationId: id,
            senderId: me,
            clientId: clientId,
            type: type,
            body: MessageBody(caption: trimmed.isEmpty ? nil : trimmed,
                              replyAttachmentId: attachmentTarget),
            attachments: items.enumerated().map { index, item in
                Attachment(id: "local-\(clientId)-\(index)", kind: item.kind,
                           filename: item.filename, mime: "", bytes: item.size ?? 0,
                           width: nil, height: nil, durationMs: nil,
                           url: item.url.absoluteString, sha256: nil)
            },
            replyTo: replyTo?.id,
            createdAt: ISO8601DateFormatter().string(from: Date())
        )
        self.replyingTo = nil
        self.replyingAttachmentId = nil
        insert(optimistic)

        let pendingItems = items.enumerated().map { index, item in
            PendingItem(localId: "local-\(clientId)-\(index)", url: item.url,
                        filename: item.filename, mime: "", kind: item.kind)
        }
        let send = PendingSend(clientId: clientId, conversationId: id, caption: trimmed,
                               replyId: replyTo?.id, replyAttachmentId: attachmentTarget,
                               items: pendingItems)
        pendingSends[clientId] = send
        for item in pendingItems {
            uploads[item.localId] = UploadState(uploadId: item.localId, clientId: clientId)
        }

        Task {
            for item in send.items {
                do {
                    guard FileManager.default.fileExists(atPath: item.url.path) else {
                        throw NSError(domain: "Veil", code: 2,
                                      userInfo: [NSLocalizedDescriptionKey: "That file is no longer available. Please attach it again."])
                    }
                    let staged = try await Self.stageOne(item.url, name: item.filename, clientId: clientId)
                    item.url = staged.url
                    item.filename = staged.filename
                    item.mime = staged.mime
                    let media = await Self.mediaSize(staged.url, kind: item.kind)
                    item.width = media.0
                    item.height = media.1
                    item.durationMs = media.2
                } catch {
                    uploads[item.localId]?.failed = error.localizedDescription
                    continue
                }
                startUpload(send, item)
            }
        }
    }

    private func startUpload(_ send: PendingSend, _ item: PendingItem) {
        guard let core else { return }
        item.attempts += 1
        // A stalled transport must not leave the message spinning forever, but
        // a multi-minute phone video can legitimately take much longer than the
        // old 90 seconds on mobile data.
        Task {
            try? await Task.sleep(nanoseconds: 900_000_000_000)
            guard let live = pendingSends[send.clientId],
                  let current = live.items.first(where: { $0.localId == item.localId }),
                  current.uploadedId == nil,
                  uploads[item.localId]?.failed == nil else { return }
            if item.attempts < 2 {
                startUpload(live, item)
            } else {
                uploads[item.localId]?.failed = "Upload timed out"
            }
        }
        uploads[item.localId] = UploadState(uploadId: item.localId, clientId: send.clientId)
        Task {
            do {
                _ = try await core.send("message.uploadOne", [
                    "path": item.url.path,
                    "filename": item.filename,
                    "mime": item.mime,
                    "kind": item.kind,
                    "uploadId": item.localId,
                    "width": item.width ?? NSNull(),
                    "height": item.height ?? NSNull(),
                    "durationMs": item.durationMs ?? NSNull(),
                ])
            } catch {
                uploads[item.localId]?.failed = error.localizedDescription
            }
        }
    }

    public func cancelAttachment(_ clientId: String, _ localId: String) {
        guard let send = pendingSends[clientId],
              let item = send.items.first(where: { $0.localId == localId }) else { return }
        send.items.removeAll { $0.localId == localId }
        uploads[localId] = nil
        removeAttachment(clientId, localId)
        if let core {
            Task { _ = try? await core.send("message.cancelUpload", ["uploadId": localId]) }
        }
        try? FileManager.default.removeItem(at: item.url)
        maybeSend(send)
    }

    public func retryAttachment(_ clientId: String, _ localId: String) {
        guard let send = pendingSends[clientId],
              let item = send.items.first(where: { $0.localId == localId }) else { return }
        startUpload(send, item)
    }

    private func maybeSend(_ send: PendingSend) {
        guard !send.sending else { return }
        if send.items.isEmpty {
            if let local = messages[send.conversationId]?.first(where: { $0.clientId == send.clientId }) {
                removeMessage(local)
            }
            pendingSends[send.clientId] = nil
            return
        }
        guard send.items.allSatisfy({ $0.uploadedId != nil }) else { return }
        send.sending = true
        let ids = send.items.compactMap { $0.uploadedId }
        let caption = send.caption
        let replyId = send.replyId
        Task {
            guard let core else { return }
            do {
                let message = try await core.sendDecodable(Message.self, command: "message.send", [
                    "clientId": send.clientId,
                    "conversationId": send.conversationId,
                    "type": "file",
                    "body": ["caption": caption, "attachmentIds": ids,
                             "replyAttachmentId": send.replyAttachmentId ?? NSNull()],
                    "replyTo": replyId ?? NSNull(),
                ])
                insert(message)
                // Keep the staged local file so the sender's own bubble can
                // render immediately from disk instead of re-downloading it.
                pendingSends[send.clientId] = nil
            } catch {
                send.sending = false
                errorMessage = error.localizedDescription
            }
        }
    }

    private func removeAttachment(_ clientId: String, _ localId: String) {
        guard let conversation = selectedId,
              let message = messages[conversation]?.first(where: { $0.clientId == clientId }) else { return }
        let remaining = message.attachments.filter { $0.id != localId }
        replaceMessage(Message(id: message.id, seq: message.seq, conversationId: message.conversationId,
                              senderId: message.senderId, clientId: message.clientId, type: message.type,
                              body: message.body, attachments: remaining, replyTo: message.replyTo,
                              createdAt: message.createdAt, editedAt: message.editedAt,
                              deletedAt: message.deletedAt, archived: message.archived))
    }

    private func replaceAttachment(_ clientId: String, _ localId: String, _ attachment: Attachment) {
        guard let conversation = selectedId,
              let message = messages[conversation]?.first(where: { $0.clientId == clientId }) else { return }
        let updated = message.attachments.map { $0.id == localId ? attachment : $0 }
        replaceMessage(Message(id: message.id, seq: message.seq, conversationId: message.conversationId,
                              senderId: message.senderId, clientId: message.clientId, type: message.type,
                              body: message.body, attachments: updated, replyTo: message.replyTo,
                              createdAt: message.createdAt, editedAt: message.editedAt,
                              deletedAt: message.deletedAt, archived: message.archived))
    }

    private struct StagedOne {
        let url: URL
        let filename: String
        let mime: String
    }

    private nonisolated static func mediaSize(_ url: URL, kind: String) async -> (Int?, Int?, Int?) {
        if kind == "image" {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
                return (nil, nil, nil)
            }
            let width = props[kCGImagePropertyPixelWidth] as? Int
            let height = props[kCGImagePropertyPixelHeight] as? Int
            return (width, height, nil)
        }
        let asset = AVURLAsset(url: url)
        var width: Int?
        var height: Int?
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let natural = try? await track.load(.naturalSize),
           let transform = try? await track.load(.preferredTransform) {
            let size = natural.applying(transform)
            width = Int(abs(size.width))
            height = Int(abs(size.height))
        }
        var durationMs: Int?
        if let duration = try? await asset.load(.duration) {
            let seconds = CMTimeGetSeconds(duration)
            if seconds.isFinite, seconds > 0 { durationMs = Int(seconds * 1000) }
        }
        return (width, height, durationMs)
    }

    private nonisolated static func stageOne(_ source: URL, name: String, clientId: String) async throws -> StagedOne {
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        let safe = name.replacingOccurrences(of: "/", with: "_")
        let target: URL
        if source.path.hasPrefix(FileManager.default.temporaryDirectory.path) {
            target = source
        } else {
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(clientId)-\(UUID().uuidString)-\(safe)")
            try FileManager.default.copyItem(at: source, to: copy)
            target = copy
        }
        let mime = UTType(filenameExtension: target.pathExtension)?.preferredMIMEType
            ?? (name.lowercased().hasSuffix(".mp4") ? "video/mp4" : "application/octet-stream")
        // Send the original bytes. Re-encoding photos as 1600 px JPEG saved
        // upload bandwidth but visibly lowered quality for recipients.
        return StagedOne(url: target, filename: safe, mime: mime)
    }

    public func reply(to message: Message, attachment: Attachment? = nil) {
        editing = nil
        replyingTo = message
        replyingAttachmentId = attachment?.id
    }

    public func cancelReply() {
        replyingTo = nil
        replyingAttachmentId = nil
    }

    public func startEdit(_ message: Message) {
        guard message.senderId == me, message.attachments.isEmpty else { return }
        replyingTo = nil
        replyingAttachmentId = nil
        editing = message
        draft = message.body.text ?? ""
    }

    public func cancelEdit() {
        editing = nil
        draft = ""
    }

    public func submitEdit(_ text: String) async {
        guard let core, let message = editing else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let conversationId = message.conversationId
        editing = nil
        if selectedId == conversationId { draft = "" }
        do {
            let updated = try await core.sendDecodable(Message.self, command: "message.edit", ["id": message.id, "text": value])
            replaceMessage(updated)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    public func sendAttachment(_ url: URL, kind: String, caption: String? = nil) async -> Bool {
        guard let core, let id = selectedId else { return false }
        isUploading = true
        defer { isUploading = false }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let name = url.lastPathComponent.isEmpty ? "attachment" : url.lastPathComponent
            // The composer already stages picks in the app temp directory. Reuse
            // that file instead of copying a large video a second time; files from
            // other callers still get a stable copy before the core reads them.
            let alreadyStaged = url.path.hasPrefix(FileManager.default.temporaryDirectory.path)
            var uploadURL = url
            var copied: URL?
            if !alreadyStaged {
                let temp = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString + "-" + name)
                try FileManager.default.copyItem(at: url, to: temp)
                uploadURL = temp
                copied = temp
            }
            defer { if let copied { try? FileManager.default.removeItem(at: copied) } }
            let ext = url.pathExtension
            let mime = UTType(filenameExtension: ext)?.preferredMIMEType
                ?? (kind == "video" ? "video/mp4" : kind == "audio" ? "audio/mp4" : "application/octet-stream")
            let message = try await core.sendDecodable(Message.self, command: "message.upload", [
                "conversationId": id,
                "path": uploadURL.path,
                "filename": name,
                "mime": mime,
                "kind": kind,
                "caption": caption ?? "",
                "clientId": UUID().uuidString.lowercased(),
            ])
            insert(message)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func markRead(_ id: String) async {
        guard let core, let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        let conversation = conversations[index]
        guard conversation.latestSeq != "0", conversation.lastReadSeq != conversation.latestSeq else {
            if conversation.unreadCount != 0 { conversations[index] = conversation.with(unreadCount: 0) }
            return
        }
        do {
            _ = try await core.send("chat.read", ["conversationId": id, "upToSeq": conversation.latestSeq])
            conversations[index] = conversation.with(unreadCount: 0, lastReadSeq: conversation.latestSeq)
        } catch {
        }
    }

    public func notifyTyping() {
        guard let core, let id = selectedId else { return }
        let now = Date()
        if let last = lastTypingSent[id], now.timeIntervalSince(last) < 2 { return }
        lastTypingSent[id] = now
        Task { _ = try? await core.send("chat.typing", ["conversationId": id]) }
    }

    public func search(_ term: String) async {
        searchText = term
        let query = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2, let core else {
            searchUsers = []
            searchHits = []
            isSearching = false
            return
        }
        isSearching = true
        defer { isSearching = false }
        async let users = core.sendDecodable([User].self, command: "users.search", ["query": query])
        async let hits = core.sendDecodable([SearchHit].self, command: "search.messages", ["query": query])
        do {
            let (userList, hitList) = try await (users, hits)
            searchUsers = userList.filter { $0.id != me }
            searchHits = hitList.filter { hit in conversations.contains { $0.id == hit.conversationId } }
        } catch {
            searchUsers = []
            searchHits = []
        }
    }

    public func openConversation(id: String) async {
        guard phase == .ready, session != nil else {
            pendingConversationId = id
            return
        }
        if let conversation = conversations.first(where: { $0.id == id }) {
            await select(conversation)
            return
        }
        await refreshConversations()
        if let conversation = conversations.first(where: { $0.id == id }) {
            await select(conversation)
        }
    }

    public func deleteMessage(_ message: Message) async {
        guard let core, message.senderId == me else { return }
        do {
            let updated = try await core.sendDecodable(Message.self, command: "message.delete", ["id": message.id])
            replaceMessage(updated)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func resolveEmbed(_ url: String) async -> EmbedInfo? {
        if let cached = embedCache[url] { return cached }
        guard let core else { return nil }
        let result: EmbedInfo? = await {
            guard let value = try? await core.send("embed.resolve", ["url": url]),
                  let raw = value as? [String: Any],
                  raw["status"] as? String == "ok",
                  let media = raw["url"] as? String else { return nil }
            let title = (raw["filename"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? url
            return EmbedInfo(url: media, title: title)
        }()
        embedCache[url] = result
        return result
    }

    public func loadArchiveStatus() async {
        guard let core, session != nil else { return }
        archiveStatus = try? await core.sendDecodable(ArchiveStatus.self, command: "archive.status")
    }

    public func startDirect(with user: User) async {
        guard let core else { return }
        do {
            let conversation = try await core.sendDecodable(Conversation.self, command: "chat.createDirect", ["userId": user.id])
            if !conversations.contains(where: { $0.id == conversation.id }) {
                conversations.insert(conversation, at: 0)
            }
            if selectedId != conversation.id {
                if let previousId = selectedId { drafts[previousId] = draft }
                selectedId = conversation.id
                draft = drafts[conversation.id] ?? ""
                replyingTo = nil
                replyingAttachmentId = nil
                editing = nil
            }
            await loadConversation(conversation.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func openBrowser(_ url: URL) {
        browserURL = url
    }

    public func dismissInAppBanner() {
        bannerTask?.cancel()
        inAppBanner = nil
    }

    public func openInAppBanner() {
        guard let banner = inAppBanner else { return }
        dismissInAppBanner()
        Task { await openConversation(id: banner.conversationId) }
    }

    public func closeConversation() {
        if let current = selectedId { drafts[current] = draft }
        selectedId = nil
        draft = ""
        replyingTo = nil
        replyingAttachmentId = nil
        editing = nil
    }

    public func uploadAvatar(data: Data, filename: String, mime: String) async throws {
        guard let core else { throw NSError(domain: "Veil", code: 1, userInfo: [NSLocalizedDescriptionKey: coreFailure ?? "Native core is unavailable"]) }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("veil-avatar-" + UUID().uuidString + "-" + filename)
        try data.write(to: tmp, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let user = try await core.sendDecodable(User.self, command: "profile.avatar", [
            "path": tmp.path,
            "filename": filename,
            "mime": mime,
        ])
        if let current = session {
            let updated = ServerSession(
                baseURL: current.baseURL,
                accessToken: current.accessToken,
                refreshToken: current.refreshToken,
                deviceId: current.deviceId,
                user: user
            )
            session = updated
            SessionStore.shared.saveSession(updated)
        }
        conversations = conversations.map { $0.replacingMember(user) }
    }

    public func mediaURL(for attachment: Attachment) async -> URL? {
        if let cached = mediaPaths[attachment.id] {
            if FileManager.default.fileExists(atPath: cached.path) { return cached }
            // A cache path can outlive the temp/cache file (OS pressure or a
            // previous app version). Drop the stale entry and re-download.
            mediaPaths[attachment.id] = nil
        }
        guard let core else { return nil }
        do {
            let args = try encode(attachment)
            let path = try await core.sendDecodable(MediaPath.self, command: "media.download", args)
            let url = URL(fileURLWithPath: path.path)
            guard FileManager.default.fileExists(atPath: url.path) else {
                // Never surface a scary global "No such file" alert for a
                // single attachment. The row shows its own retryable state.
                return nil
            }
            mediaPaths[attachment.id] = url
            return url
        } catch {
            // Attachment failures belong to the row, not the app-wide alert.
            return nil
        }
    }

    public func signOut() async {
        if let core { _ = try? await core.send("auth.logout") }
        resetCallState()
        SessionStore.shared.saveSession(nil)
        session = nil
        conversations = []
        messages = [:]
        hasMore = [:]
        selectedId = nil
        draft = ""
        drafts.removeAll()
        pendingConversationId = nil
        searchText = ""
        searchUsers = []
        searchHits = []
        archiveStatus = nil
        peerTyping = []
        onlineUserIds = []
        realtimeConnected = false
        phase = .signedOut
    }

    public func clearError() { errorMessage = nil }

    // MARK: - Native calls

    private func ensureCameraPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraPermissionDenied = false
            return true
        case .notDetermined:
            let granted = await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    continuation.resume(returning: granted)
                }
            }
            cameraPermissionDenied = !granted
            return granted
        default:
            cameraPermissionDenied = true
            return false
        }
    }

    /// Settings can explicitly request access even if a previous call path
    /// never managed to present the system prompt.
    public func requestCameraPermission() async {
        _ = await ensureCameraPermission()
        bumpCallRevision()
    }

    /// Used by Phone > Recents and Siri `INStartCallIntent` redials.
    public func startCall(withHandle handle: String) async {
        let normalized = handle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return }
        guard phase == .ready, !conversations.isEmpty else {
            pendingDialHandle = normalized
            return
        }
        let match = conversations.first { conversation in
            let peer = conversation.peer(me: me)
            return peer?.username.lowercased() == normalized
                || peer?.displayName.lowercased() == normalized
                || conversation.displayTitle(me: me).lowercased() == normalized
        }
        guard let match else { return }
        selectedId = match.id
        await startCall(mode: "audio")
    }

    /// Enter the single call-mutation lane. Permissions and media setup happen
    /// outside it so opening Settings or connecting cannot block hanging up.
    private func beginCallMutation() async {
        if !callTransitionBusy {
            callTransitionBusy = true
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            callTransitionWaiters.append(continuation)
        }
    }

    private func endCallMutation() {
        if callTransitionWaiters.isEmpty {
            callTransitionBusy = false
        } else {
            callTransitionWaiters.removeFirst().resume()
        }
    }

    private func recordCallVersion(_ call: CallSummary) {
        guard let version = call.version else { return }
        callVersions[call.id] = max(callVersions[call.id] ?? -1, version)
    }

    /// Returns false for a frame produced before a newer state for this room.
    /// Equal versions are still applied so a retried fetch can refresh fields
    /// that changed in the same transaction.
    private func acceptsCallState(_ call: CallSummary) -> Bool {
        guard let version = call.version else { return true }
        let known = callVersions[call.id] ?? -1
        guard version >= known else { return false }
        callVersions[call.id] = version
        return true
    }

    private static func ensureMicrophonePermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    continuation.resume(returning: granted)
                }
            }
        default: return false
        }
    }

    public func startCall(mode: String, forceVeil: Bool = false) async {
        guard let core, let conversation = selectedConversation else { return }
        // The room may still be alive even when the UI was minimized. Bring it
        // back instead of creating a second call record.
        if activeCall != nil {
            callMinimized = false
            return
        }
        if callStatus != "idle" { return }
        let phoneCalls = UserDefaults.standard.object(forKey: "veil.phone.calls") as? Bool ?? true
        if mode == "audio", phoneCalls, !forceVeil {
            let number = conversation.peer(me: me)?.username.trimmingCharacters(in: .whitespaces) ?? ""
            if number.range(of: "^\\+?[0-9]{6,}$", options: .regularExpression) != nil,
               let url = URL(string: "tel:\(number)") {
                #if os(iOS)
                await UIApplication.shared.open(url)
                #endif
                return
            }
        }
        guard await Self.ensureMicrophonePermission() else {
            failCall("Microphone access is off. Enable Microphone for Veil in Settings and try again.")
            return
        }
        if mode == "video", !(await ensureCameraPermission()) {
            failCall("Camera access is off. Enable Camera for Veil in Settings and try again.")
            return
        }
        callError = nil
        callRefreshFailures = 0
        reconnectAttempts = 0
        callMinimized = false
        callStatus = "starting"
        await beginCallMutation()
        let call: CallSummary
        do {
            call = try await core.sendDecodable(CallSummary.self, command: "call.start", [
                "conversationId": conversation.id,
                "mode": mode,
            ])
        } catch {
            endCallMutation()
            failCall(error.localizedDescription)
            return
        }
        endCallMutation()
        recordCallVersion(call)
        dismissedCallIds.remove(call.id)
        ongoingCalls[call.conversationId] = call
        activeCall = call
        incomingCall = nil
        micEnabled = true
        cameraEnabled = mode == "video"
        screenSharing = false
        #if os(iOS)
        CallKitManager.shared.startOutgoing(
            callId: call.id,
            handle: conversation.displayTitle(me: me),
            video: mode == "video"
        )
        #endif
        await connect(call, core: core)
    }

    public func acceptCall() async {
        incomingRingTask?.cancel()
        guard let core, let call = incomingCall else { return }
        guard callStatus != "connecting" else { return }
        guard await Self.ensureMicrophonePermission() else {
            failCall("Microphone access is off. Enable Microphone for Veil in Settings and try again.")
            return
        }
        #if os(iOS)
        CallKitManager.shared.answeredInApp(callId: call.id)
        #endif
        callError = nil
        callRefreshFailures = 0
        reconnectAttempts = 0
        callMinimized = false
        callStatus = "connecting"
        await beginCallMutation()
        let accepted: CallSummary
        do {
            accepted = try await core.sendDecodable(CallSummary.self, command: "call.accept", ["id": call.id])
        } catch {
            endCallMutation()
            failCall(error.localizedDescription)
            return
        }
        endCallMutation()
        // The user may have declined while the accept request was in flight.
        // Their newer intent wins; never resurrect the call screen.
        guard !dismissedCallIds.contains(call.id) else {
            incomingCall = nil
            if activeCall == nil { callStatus = "idle" }
            return
        }
        recordCallVersion(accepted)
        dismissedCallIds.remove(call.id)
        ongoingCalls[accepted.conversationId] = accepted
        incomingCall = nil
        activeCall = accepted
        micEnabled = true
        cameraEnabled = accepted.mode == "video"
        screenSharing = false
        await connect(accepted, core: core)
    }

    public func declineCall() async {
        incomingRingTask?.cancel()
        guard let call = incomingCall else { return }
        dismissedCallIds.insert(call.id)
        incomingCall = nil
        activeCall = nil
        callStatus = "idle"
        #if os(iOS)
        CallKitManager.shared.end(callId: call.id)
        #endif
        if let core {
            await beginCallMutation()
            _ = try? await core.send("call.reject", ["id": call.id])
            endCallMutation()
        }
    }

    /// Best-effort shutdown when the OS terminates the app. No `call.end` is
    /// sent, so the backend's disconnect grace keeps the room dormant for an
    /// intentional rejoin instead of writing a premature Call Ended log.
    public func disconnectForAppClose() {
        let call = activeCall
        if let call { dismissedCallIds.insert(call.id) }
        if screenSharing { stopScreenShare() }
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectAttempts = 0
        activeCall = nil
        incomingCall = nil
        callStatus = "idle"
        callError = nil
        callMinimized = false
        micEnabled = true
        cameraEnabled = false
        #if os(iOS)
        if let call { CallKitManager.shared.end(callId: call.id) }
        #endif
        Task {
            await callController.disconnect(notifyServer: true)
            if let core {
                _ = try? await core.send("realtime.disconnect")
            }
        }
    }

    public func endCall() async {
        let call = activeCall
        if let call { dismissedCallIds.insert(call.id) }
        if screenSharing { stopScreenShare() }
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectAttempts = 0
        callRefreshFailures = 0
        activeCall = nil
        incomingCall = nil
        callStatus = "idle"
        callError = nil
        callMinimized = false
        micEnabled = true
        cameraEnabled = false
        screenSharing = false
        await beginCallMutation()
        await callController.disconnect(notifyServer: true)
        #if os(iOS)
        if let call { CallKitManager.shared.end(callId: call.id) }
        #endif
        // `call.end` is per-participant on the server now: the other side keeps
        // the room while they are still connected. It is idempotent, so retry
        // transient failures; a dropped end request used to leave a ghost
        // joined participant behind long after the user hung up.
        if let core, let call {
            for attempt in 0..<3 {
                if let updated = try? await core.sendDecodable(CallSummary.self, command: "call.end", ["id": call.id]) {
                    applyCallState(updated)
                    break
                }
                if attempt < 2 {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
            }
        }
        endCallMutation()
    }

    private func connect(_ call: CallSummary, core: VeilCoreClient) async {
        guard call.provider == "sfu" || call.provider == "mesh" else {
            await endCall()
            errorMessage = "This server has no media server configured, so native calls cannot connect."
            return
        }
        do {
            let token = try await core.sendDecodable(CallToken.self, command: "call.token", ["id": call.id])
            // The call can be ended from another screen while the token request
            // is in flight. Never build a media session for a dead call.
            guard activeCall?.id == call.id else { return }
            await callController.connect(
                model: self, callId: call.id, mode: call.mode,
                iceServers: token.iceServers ?? [],
                p2p: call.provider == "mesh",
                peerId: call.participants.first(where: { $0.userId != self.me })?.userId
            )
        } catch {
            handleCallConnectionFailure(error.localizedDescription)
        }
    }

    /// Retry media without leaving the backend room. CallKit and the server
    /// participant row stay untouched, so the other side never sees a phantom
    /// hang-up during a brief network or ICE interruption.
    public func reconnectCall(auto: Bool = false) async {
        guard let core, activeCall != nil else { return }
        guard !reconnectInFlight else { return }
        if auto, reconnectAttempts >= 3 {
            callStatus = "failed"
            callError = callError ?? "The call could not reconnect."
            return
        }
        // Never tear down a call whose media connection is already healthy.
        // A stale retry timer firing after a successful recovery used to cause
        // exactly that loop.
        if callStatus == "connected", callController.isMediaConnected {
            reconnectTask?.cancel()
            reconnectTask = nil
            reconnectAttempts = 0
            return
        }
        reconnectInFlight = true
        defer { reconnectInFlight = false }
        reconnectTask?.cancel()
        reconnectTask = nil
        callStatus = "reconnecting"
        callError = nil
        // The socket may have been away long enough for the server to mark us
        // `left`. Reconcile and explicitly rejoin before rebuilding media;
        // otherwise the screen reconnects while the other side sees us gone.
        guard let live = await reconcileCallParticipation() else { return }
        guard activeCall != nil else { return }
        do {
            let token = try await core.sendDecodable(CallToken.self, command: "call.token", ["id": live.id])
            guard activeCall?.id == live.id else { return }
            await callController.connect(
                model: self, callId: live.id, mode: live.mode,
                iceServers: token.iceServers ?? [],
                p2p: live.provider == "mesh",
                peerId: live.participants.first(where: { $0.userId != self.me })?.userId
            )
        } catch {
            handleCallConnectionFailure(error.localizedDescription)
        }
    }

    /// Reconcile the backend participant row with the live room. Returns the
    /// room to use for media, or nil when the call truly ended.
    @discardableResult
    private func reconcileCallParticipation() async -> CallSummary? {
        guard let core, let call = activeCall else { return nil }
        guard let calls = try? await core.sendDecodable([CallSummary].self, command: "call.active") else {
            return call
        }
        guard let live = calls.first(where: { $0.id == call.id }) else {
            if activeCall?.id == call.id {
                await endCall()
                errorMessage = "This call has ended."
            }
            return nil
        }
        let mine = live.participants.first(where: { $0.userId == me })?.state
        if mine == "joined" {
            applyCallState(live)
            return live
        }
        guard mine == "left" || mine == nil else {
            await endCall()
            errorMessage = "This call has ended."
            return nil
        }
        do {
            let rejoined = try await core.sendDecodable(CallSummary.self, command: "call.rejoin", ["id": live.id])
            recordCallVersion(rejoined)
            activeCall = rejoined
            ongoingCalls[rejoined.conversationId] = rejoined
            bumpCallRevision()
            return rejoined
        } catch {
            handleCallConnectionFailure("The call could not be rejoined.")
            return nil
        }
    }

    /// Called after a socket reconnect or app resume. Healthy calls only get a
    /// state refresh; stale `left` rows are rejoined without creating a room.
    public func syncActiveCallWithServer() async {
        guard activeCall != nil else { return }
        if callStatus == "reconnecting" || callStatus == "failed" {
            await reconnectCall()
        } else {
            _ = await reconcileCallParticipation()
        }
    }

    public func sendCallSignal(_ data: [String: Any], callId: String, to: String = "sfu") {
        guard let core else { return }
        let frame: [String: Any] = [
            "t": "call.signal",
            "callId": callId,
            "to": to,
            "data": data,
        ]
        Task {
            _ = try? await core.send("realtime.send", ["frame": frame])
        }
    }

    public func toggleMicrophone() {
        guard activeCall != nil else { return }
        let next = !micEnabled
        micEnabled = next
        Task {
            do { try await callController.setMicrophone(next) }
            catch { reportCallError(error.localizedDescription) }
        }
    }

    public func toggleCamera() {
        guard activeCall != nil else { return }
        let next = !cameraEnabled
        Task {
            if next, !(await ensureCameraPermission()) {
                reportCallError("Camera access is off. Enable Camera for Veil in Settings and try again.")
                return
            }
            cameraEnabled = next
            do { try await callController.setCamera(next) }
            catch {
                cameraEnabled = !next
                reportCallError(error.localizedDescription)
            }
        }
    }

    public func toggleScreenShare() {
        guard activeCall != nil else { return }
        if screenSharing {
            stopScreenShare()
        } else {
            Task { await beginScreenShare() }
        }
    }

    /// Creates a short-lived backend session, then hands only its token to the
    /// Broadcast Upload Extension. Video frames never cross an App Group.
    private func beginScreenShare() async {
        guard let session, let call = activeCall else {
            callError = "Screen sharing needs an active media call."
            return
        }
        if call.provider == "mesh" {
            do {
                try await callController.setScreenShare(true)
                screenSharing = true
                bumpCallRevision()
            } catch {
                callError = error.localizedDescription
                bumpCallRevision()
            }
            return
        }
        guard call.provider == "sfu" else {
            callError = "Screen sharing needs an active media call."
            return
        }
        guard let core else {
            callError = "Screen sharing needs the Veil core."
            return
        }
        do {
            // Use the core so an expired 15-minute access token is refreshed
            // before creating the session. The old raw URLSession request
            // returned 401 after a long call and looked like the server had
            // refused to create a broadcast.
            let info = try await core.sendDecodable(
                ScreenSessionInfo.self,
                command: "call.screenSession",
                ["id": call.id]
            )
            guard !info.token.isEmpty else {
                throw CallShareError.message("The server did not create a screen-share session.")
            }
            screenSessionToken = info.token
            #if os(iOS)
            // Named pasteboards are readable by this app's own extension
            // without App Groups or provisioning-profile entitlements.
            let quality = VeilPerformanceSettings.profile.screenQualityToken
            let board = UIPasteboard(name: UIPasteboard.Name("app.veil.screen-share"), create: true)
            board?.string = [info.token, session.baseURL, quality].joined(separator: "|")
            ScreenSessionServer.shared.start(token: info.token, api: session.baseURL, quality: quality)
            #endif
            screenSharing = true
            startScreenMonitor(token: info.token, baseURL: session.baseURL)
        } catch {
            callError = error.localizedDescription
            bumpCallRevision()
        }
    }

    /// Detect a cancelled Broadcast picker, a crashed extension, or a session
    /// that the server already ended. Without this the UI could stay stuck on
    /// "Sharing screen" with no media behind it.
    private func startScreenMonitor(token: String, baseURL: String) {
        screenMonitorTask?.cancel()
        screenMonitorTask = Task { [weak self] in
            var pendingChecks = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, !Task.isCancelled,
                      self.screenSharing, self.screenSessionToken == token else { return }
                guard let url = URL(string: baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) +
                                    "/v1/screen-sessions/\(token)") else { return }
                guard let (data, response) = try? await URLSession.shared.data(from: url),
                      let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let status = object["status"] as? String else {
                    continue
                }
                if status == "streaming" {
                    pendingChecks = 0
                    if let last = object["lastSeenAt"] as? String,
                       let seen = VeilFormat.date(last) {
                        if Date().timeIntervalSince(seen) > 12 {
                            await MainActor.run { self.stopScreenShare() }
                            return
                        }
                    }
                } else if status == "ended" {
                    await MainActor.run { self.stopScreenShare() }
                    return
                } else if status == "pending" {
                    pendingChecks += 1
                    if pendingChecks >= 15 {
                        await MainActor.run { self.stopScreenShare() }
                        return
                    }
                }
            }
        }
    }

    public func stopScreenShare() {
        screenMonitorTask?.cancel()
        screenMonitorTask = nil
        screenSharing = false
        if activeCall?.provider == "mesh" {
            screenSessionToken = nil
            Task { try? await callController.setScreenShare(false) }
            bumpCallRevision()
            return
        }
        #if os(iOS)
        UIPasteboard(name: UIPasteboard.Name("app.veil.screen-share"), create: true)?.string = nil
        ScreenSessionServer.shared.stop()
        #endif
        guard let token = screenSessionToken, let session else {
            screenSessionToken = nil
            return
        }
        screenSessionToken = nil
        guard let endpoint = URL(string: session.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) +
                                 "/v1/screen-sessions/\(token)/end") else { return }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        Task { _ = try? await URLSession.shared.data(for: request) }
    }

    public func switchCamera() {
        Task { await callController.switchCamera() }
    }

    public func applyPerformanceSettings() {
        guard activeCall != nil else { return }
        Task { await callController.applyPerformanceSettings() }
    }

    /// Refresh participant states so a missed `call.state` frame cannot make
    /// the caller think the other person never joined (or never left).
    public func refreshCallSummary() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["VEIL_UITEST"] == "1" { return }
        #endif
        guard let core, let id = activeCall?.id else { return }
        Task {
            do {
                let call = try await core.sendDecodable(CallSummary.self, command: "call.get", ["id": id])
                await MainActor.run {
                    guard self.activeCall?.id == id else { return }
                    self.callRefreshFailures = 0
                    self.applyCallState(call)
                }
            } catch {
                await MainActor.run {
                    guard self.activeCall?.id == id else { return }
                    self.callRefreshFailures += 1
                    guard self.callRefreshFailures >= 3 else { return }
                    self.callRefreshFailures = 0
                    Task { await self.reconcileActiveCall() }
                }
            }
        }
    }

    /// If `call.get` keeps failing, ask the live-call endpoint whether the room
    /// still exists. This is the final guard against a call screen living on
    /// after the backend forgot the room (expired token, server restart, ...).
    private func reconcileActiveCall() async {
        guard let core, let id = activeCall?.id else { return }
        guard let calls = try? await core.sendDecodable([CallSummary].self, command: "call.active") else { return }
        if let call = calls.first(where: { $0.id == id }) {
            applyCallState(call)
        } else if activeCall?.id == id {
            await endCall()
            errorMessage = "This call has ended."
        }
    }

    public func updateCallStatus(_ status: String) {
        guard activeCall != nil else { return }
        if status == "connected" {
            reconnectTask?.cancel()
            reconnectTask = nil
            reconnectAttempts = 0
            callRefreshFailures = 0
            callError = nil
        } else if callStatus == "failed" {
            // A stale ICE callback must not replace an explicit failure panel.
            return
        }
        callStatus = status
    }

    /// Show a recoverable problem (for example a camera format failure) without
    /// tearing down an otherwise healthy call.
    public func reportCallError(_ message: String) {
        callError = message
        bumpCallRevision()
    }

    public func clearCallError() {
        callError = nil
        bumpCallRevision()
    }

    public func retryCall() async {
        guard activeCall != nil else {
            callStatus = "idle"
            callError = nil
            return
        }
        reconnectAttempts = 0
        callStatus = "reconnecting"
        await reconnectCall()
    }

    /// Media failed (ICE, SFU, network). Keep the participant in the backend
    /// room and retry a few times before showing the manual retry/leave panel.
    public func handleCallConnectionFailure(_ message: String) {
        callError = message
        guard activeCall != nil else {
            callStatus = "idle"
            errorMessage = message
            return
        }
        callStatus = "reconnecting"
        scheduleCallReconnect()
    }

    private func scheduleCallReconnect() {
        guard activeCall != nil, reconnectTask == nil else { return }
        guard !(callStatus == "connected" && callController.isMediaConnected) else {
            reconnectAttempts = 0
            return
        }
        guard reconnectAttempts < 3 else {
            callStatus = "failed"
            callError = "Network has failed. Please check your connection."
            return
        }
        let delay = reconnectAttempts == 0 ? 1.2 : 1.2 * Double(reconnectAttempts + 1)
        reconnectAttempts += 1
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            guard let self, self.activeCall != nil else { return }
            self.reconnectTask = nil
            await self.reconnectCall(auto: true)
        }
    }

    public func failCall(_ message: String) {
        callError = message
        guard activeCall != nil || incomingCall != nil else {
            // Permission / validation failures happen before a call exists.
            // Leaving `callStatus` non-idle used to present an empty call screen
            // that could only be dismissed by force-quitting the app.
            callStatus = "idle"
            errorMessage = message
            return
        }
        callStatus = "failed"
        #if os(iOS)
        if let id = activeCall?.id ?? incomingCall?.id { CallKitManager.shared.end(callId: id) }
        #endif
    }

    public func bumpCallRevision() { callRevision += 1 }

    public func resetCallState() {
        if screenSharing { stopScreenShare() }
        incomingRingTask?.cancel()
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectAttempts = 0
        callRefreshFailures = 0
        dismissedCallIds.removeAll()
        callVersions.removeAll()
        ongoingCalls.removeAll()
        peerCalls.removeAll()
        callMinimized = false
        activeCall = nil
        incomingCall = nil
        callStatus = "idle"
        callError = nil
        micEnabled = true
        cameraEnabled = false
        screenSharing = false
        #if os(iOS)
        CallKitManager.shared.endAll()
        #endif
        Task { await callController.disconnect(notifyServer: true) }
    }

    /// Pull a live room back after the process was suspended, force-quit, or
    /// relaunched. This is what makes "reconnect" possible without placing a
    /// brand new call.
    public func restoreActiveCall() async {
        #if DEBUG
        if ProcessInfo.processInfo.environment["VEIL_UITEST"] == "1" { return }
        #endif
        guard phase == .ready, session != nil, activeCall == nil, incomingCall == nil,
              callStatus == "idle", !callTransitionBusy, !restoringCall, let core else { return }
        restoringCall = true
        defer { restoringCall = false }
        guard let calls = try? await core.sendDecodable([CallSummary].self, command: "call.active") else { return }
        // Rooms that are still live belong to the conversation even when this
        // device is not part of the media session. Showing them is what keeps
        // the "Call ongoing / Join" state authoritative across devices.
        var live: [String: CallSummary] = [:]
        for call in calls where call.status == "ringing" || call.status == "active" {
            live[call.conversationId] = call
        }
        ongoingCalls = live
        // The user may have started a call while the REST request was in
        // flight; never overwrite it with a stale room.
        guard activeCall == nil, incomingCall == nil, callStatus == "idle", !callTransitionBusy else { return }
        // A cold launch has no local media session. If the server still has
        // this account marked joined, that is a ghost from the previous
        // process (especially after force-quit or a failed end request).
        // Relinquish that row instead of showing a live call the user is not
        // actually in. A minimized/active call has activeCall != nil and never
        // reaches this path.
        if !coldStartCallReconciled, let me, let orphan = calls.first(where: { call in
            (call.status == "ringing" || call.status == "active") &&
                call.participants.first(where: { $0.userId == me })?.state == "joined"
        }) {
            coldStartCallReconciled = true
            if let updated = try? await core.sendDecodable(
                CallSummary.self,
                command: "call.end",
                ["id": orphan.id]
            ) {
                applyCallState(updated)
            } else {
                ongoingCalls.removeValue(forKey: orphan.conversationId)
            }
        }
        coldStartCallReconciled = true
        // A cold launch must not silently reconnect media. If the user was in
        // a call when the process died, the server keeps the room available and
        // they can intentionally rejoin by pressing Call. Incoming ringing
        // invitations are the only state we restore automatically.
        guard let call = calls.first(where: { call in
            call.status == "ringing" && call.initiatorId != me &&
                call.participants.first(where: { $0.userId == me })?.state == "invited"
        }) else { return }
        guard !dismissedCallIds.contains(call.id) else { return }
        recordCallVersion(call)
        presentIncoming(call)
    }

    /// Called when the app becomes active again. A suspended socket/ICE session
    /// can come back to a stale UI; reconcile first, then revive media.
    public func appBecameActive() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["VEIL_UITEST"] == "1" { return }
        #endif
        guard phase == .ready, session != nil else { return }
        if activeCall != nil {
            refreshCallSummary()
            Task {
                await refreshOngoingCalls()
                await refreshPeerCallPresence()
                await syncActiveCallWithServer()
                if cameraEnabled {
                    await callController.refreshVideoCapture()
                }
            }
        } else if incomingCall == nil {
            Task {
                await refreshPeerCallPresence()
                await restoreActiveCall()
            }
        }
    }

    private func presentIncoming(_ call: CallSummary) {
        guard !dismissedCallIds.contains(call.id) else { return }
        if incomingCall?.id == call.id {
            incomingCall = call
            return
        }
        incomingCall = call
        callMinimized = false
        callStatus = "ringing"
        bumpCallRevision()
        #if os(iOS)
        let caller = conversations.first(where: { $0.id == call.conversationId })?
            .members.first(where: { $0.id == call.initiatorId })?.displayName
            ?? "Incoming call"
        CallKitManager.shared.reportIncoming(
            callId: call.id,
            handle: caller,
            video: call.mode == "video"
        )
        #endif
        incomingRingTask?.cancel()
        // A call restored from a relaunch may already be most of the way
        // through its 35-second ring window. Only wait the remainder.
        let created = VeilFormat.date(call.createdAt) ?? Date()
        let remaining = max(0, 35 - Date().timeIntervalSince(created))
        incomingRingTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.incomingCall?.id == call.id else { return }
                self.incomingCall = nil
                if self.activeCall == nil { self.callStatus = "idle" }
                #if os(iOS)
                CallKitManager.shared.end(callId: call.id)
                #endif
            }
        }
    }

    private func applyCallState(_ call: CallSummary) {
        guard acceptsCallState(call) else { return }
        let mineState = call.participants.first(where: { $0.userId == me })?.state
        // Track the live room before applying the local-dismissal guard. The
        // "Call ongoing" card must remain visible to a member who declined,
        // left, or ended on this device while somebody else is still in it.
        if call.status == "ringing" || call.status == "active" {
            rememberOngoing(call)
        } else if call.status == "ended" || call.status == "declined" ||
                    call.status == "missed" || call.status == "cancelled" {
            forgetOngoingCall(call)
        }
        guard !dismissedCallIds.contains(call.id) else { return }
        // A missed invitation only stops this device ringing. It must never
        // clear the caller's active session or produce a Call Ended event.
        if mineState == "missed" {
            if incomingCall?.id == call.id {
                incomingRingTask?.cancel()
                incomingCall = nil
                if activeCall == nil { callStatus = "idle" }
                #if os(iOS)
                CallKitManager.shared.end(callId: call.id)
                #endif
                bumpCallRevision()
            }
            return
        }
        if call.provider == "mesh" &&
            call.participants.contains(where: { $0.userId != me && $0.state == "joined" }) {
            callController.startP2POffer()
        }
        let departed = mineState == "left" || mineState == "declined"
        switch call.status {
        case "ringing":
            guard !departed else { return }
            if call.initiatorId == me {
                // The room may have been started by this account on another
                // device. Only adopt it here when this device already owns the
                // media session; otherwise it stays a server-known ongoing call.
                if activeCall?.id == call.id {
                    activeCall = call
                    if callStatus == "idle" || callStatus == "starting" {
                        callStatus = "connecting"
                    }
                    bumpCallRevision()
                }
            } else if activeCall == nil, mineState == "invited" {
                presentIncoming(call)
            }
        case "active":
            // The hang-up state arrives at every member, including the person
            // who just left. Never let that frame resurrect their call screen.
            guard !departed else { return }
            incomingRingTask?.cancel()
            if activeCall?.id == call.id {
                activeCall = call
                if mineState == "joined" || mineState == nil {
                    callRefreshFailures = 0
                }
            } else if incomingCall?.id == call.id {
                // Accepted on another device: stop ringing here, but do not
                // leave a media-less call screen behind. The room remains an
                // ongoing call that this device can intentionally join.
                incomingCall = nil
                callMinimized = false
                if activeCall == nil { callStatus = "idle" }
                #if os(iOS)
                CallKitManager.shared.end(callId: call.id)
                #endif
            }
            bumpCallRevision()
        case "ended", "declined", "missed", "cancelled":
            incomingRingTask?.cancel()
            reconnectTask?.cancel()
            reconnectTask = nil
            reconnectAttempts = 0
            callRefreshFailures = 0
            if activeCall?.id == call.id {
                if screenSharing { stopScreenShare() }
                activeCall = nil
                callMinimized = false
                micEnabled = true
                cameraEnabled = false
                screenSharing = false
                Task { await callController.disconnect(notifyServer: true) }
            }
            if incomingCall?.id == call.id { incomingCall = nil }
            if activeCall == nil && incomingCall == nil {
                callStatus = "idle"
                callError = nil
            }
            #if os(iOS)
            CallKitManager.shared.end(callId: call.id)
            #endif
            bumpCallRevision()
        default:
            break
        }
    }

    private func consume(_ text: String) {
        guard let event = VeilEvent.parse(text) else { return }
        switch event {
        case .messageNew(let message):
            insert(message)
            if let sender = message.senderId, sender != me, selectedId != message.conversationId {
                let conversation = conversations.first(where: { $0.id == message.conversationId })
                let name = conversation?.members.first(where: { $0.id == sender })?.displayName
                    ?? conversation?.displayTitle(me: me)
                    ?? "Veil"
                let body = message.body.text
                    ?? message.body.caption
                    ?? (message.attachments.contains(where: { $0.isAudio }) ? "Voice message"
                        : message.attachments.contains(where: { $0.isVideo }) ? "Video"
                        : message.attachments.contains(where: { $0.isImage }) ? "Photo"
                        : message.attachments.isEmpty ? "New message" : "Attachment")
                VeilNotifications.postMessage(
                    title: name,
                    body: body,
                    conversationId: message.conversationId,
                    messageId: message.id
                )
                if isAppActive, message.type != "call", message.deletedAt == nil {
                    let reply = message.replyTo.flatMap { id in
                        messages[message.conversationId]?.first(where: { $0.id == id })
                    }
                    let replyText = reply?.body.text ?? reply?.body.caption ?? reply?.attachments.first?.filename
                    inAppBanner = InAppBanner(
                        conversationId: message.conversationId,
                        senderName: name,
                        avatarUrl: conversation?.members.first(where: { $0.id == sender })?.avatarUrl,
                        body: body,
                        replyTo: replyText
                    )
                    bannerTask?.cancel()
                    bannerTask = Task { [weak self] in
                        try? await Task.sleep(nanoseconds: 5_000_000_000)
                        guard !Task.isCancelled else { return }
                        await MainActor.run { self?.inAppBanner = nil }
                    }
                }
            }
        case .messageUpdated(let message):
            if message.deletedAt != nil {
                removeMessage(message)
            } else {
                replaceMessage(message)
            }
        case .attachmentUploaded(let uploadId, let attachment):
            if let send = pendingSends.values.first(where: { $0.items.contains(where: { $0.localId == uploadId }) }),
               let item = send.items.first(where: { $0.localId == uploadId }) {
                item.uploadedId = attachment.id
                if item.url.isFileURL { localPreviews[attachment.id] = item.url }
                replaceAttachment(send.clientId, uploadId, attachment)
                uploads[uploadId] = nil
                maybeSend(send)
            } else {
                uploads[uploadId] = nil
            }
        case .attachmentFailed(let uploadId, let reason):
            if let send = pendingSends.values.first(where: { $0.items.contains(where: { $0.localId == uploadId }) }),
               let item = send.items.first(where: { $0.localId == uploadId }),
               item.attempts < 2 {
                Task {
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    if pendingSends[send.clientId] != nil { startUpload(send, item) }
                }
            } else {
                uploads[uploadId]?.failed = reason
            }
        case .attachmentCancelled(let uploadId):
            uploads[uploadId] = nil
            if let send = pendingSends.values.first(where: { $0.items.contains(where: { $0.localId == uploadId }) }),
               let item = send.items.first(where: { $0.localId == uploadId }) {
                send.items.removeAll { $0.localId == uploadId }
                try? FileManager.default.removeItem(at: item.url)
                removeAttachment(send.clientId, uploadId)
                maybeSend(send)
            }
        case .typing(let conversationId, let userId, let state):
            guard userId != me else { return }
            if state == "start" {
                peerTyping.insert(conversationId)
                typingReset[conversationId]?.cancel()
                typingReset[conversationId] = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 3_500_000_000)
                    guard !Task.isCancelled else { return }
                    await MainActor.run { self?.peerTyping.remove(conversationId) }
                }
            } else {
                peerTyping.remove(conversationId)
            }
        case .read(let conversationId, let userId, let upToSeq):
            guard userId != me,
                  let index = conversations.firstIndex(where: { $0.id == conversationId }) else { break }
            let current = conversations[index]
            conversations[index] = current.with(
                peerLastReadSeq: maxSeq(current.peerLastReadSeq ?? "0", upToSeq),
                peerLastDeliveredSeq: maxSeq(current.peerLastDeliveredSeq ?? "0", upToSeq)
            )
        case .delivered(let conversationId, let userId, let upToSeq):
            guard userId != me,
                  let index = conversations.firstIndex(where: { $0.id == conversationId }) else { break }
            let current = conversations[index]
            conversations[index] = current.with(
                peerLastDeliveredSeq: maxSeq(current.peerLastDeliveredSeq ?? "0", upToSeq)
            )
        case .presence(let userId, let online, _):
            guard userId != me else { break }
            if online {
                onlineUserIds.insert(userId)
            } else {
                onlineUserIds.remove(userId)
                peerCalls.removeValue(forKey: userId)
            }
        case .profileUpdated(let user):
            if user.id == me, let current = session {
                let updated = ServerSession(baseURL: current.baseURL, accessToken: current.accessToken,
                                            refreshToken: current.refreshToken, deviceId: current.deviceId,
                                            user: user)
                session = updated
                SessionStore.shared.saveSession(updated)
            }
            conversations = conversations.map { $0.replacingMember(user) }
        case .sessionUpdated(let updated):
            session = updated
            SessionStore.shared.saveSession(updated)
        case .callRing(let call):
            if call.initiatorId != me {
                // A deliberate re-invite into the same still-running room must
                // be allowed to ring even if this device declined it earlier.
                let invitedHere = call.participants.first(where: { $0.userId == me })?.state == "invited"
                if call.status == "ringing", invitedHere {
                    dismissedCallIds.remove(call.id)
                }
                #if !os(iOS)
                // Only an actual invitation is a notification. A `call.ring`
                // that merely announces an already-active room is not an
                // incoming call and must not duplicate the system UI.
                if call.status == "ringing", invitedHere {
                    let conversation = conversations.first(where: { $0.id == call.conversationId })
                    let caller = conversation?.members.first(where: { $0.id == call.initiatorId })?.displayName
                        ?? "Incoming call"
                    VeilNotifications.postCall(
                        title: caller,
                        body: call.mode == "video" ? "Incoming video call" : "Incoming voice call",
                        callId: call.id
                    )
                }
                #endif
            }
            applyCallState(call)
        case .callState(let call):
            applyCallState(call)
        case .callPresence(let presence):
            applyPeerCallPresence(presence)
        case .callSignal(let callId, let from, let data):
            guard from == "sfu" else { return }
            callController.handle(signal: data, callId: callId)
        case .sessionExpired:
            SessionStore.shared.saveSession(nil)
            session = nil
            conversations = []
            messages = [:]
            hasMore = [:]
            selectedId = nil
            draft = ""
            drafts.removeAll()
            pendingConversationId = nil
            searchText = ""
            searchUsers = []
            searchHits = []
            archiveStatus = nil
            peerTyping = []
            onlineUserIds = []
            realtimeConnected = false
            resetCallState()
            phase = .signedOut
            errorMessage = "Your session expired. Sign in again."
        case .realtimeConnected:
            realtimeConnected = true
            updatePresence()
            Task {
                await deliverPendingNotificationReplies()
                await refreshConversations()
                await refreshPeerCallPresence()
                if activeCall != nil {
                    await refreshOngoingCalls()
                    refreshCallSummary()
                    await syncActiveCallWithServer()
                } else if incomingCall == nil {
                    await restoreActiveCall()
                } else {
                    await refreshOngoingCalls()
                }
            }
        case .realtimeDisconnected:
            onlineUserIds = []
            realtimeConnected = false
            presenceHeartbeat?.cancel()
            presenceHeartbeat = nil
            presenceState = nil
        case .realtimeError(let message):
            onlineUserIds = []
            realtimeConnected = false
            if phase == .ready { errorMessage = message }
        default:
            break
        }
    }

    private func insert(_ message: Message) {
        let id = message.conversationId
        var list = messages[id] ?? []
        list.removeAll { $0.id == message.id || ($0.clientId != nil && $0.clientId == message.clientId) }
        list.append(message)
        messages[id] = list.sorted(by: messageOrder)
        guard let index = conversations.firstIndex(where: { $0.id == id }) else {
            Task { await refreshConversations() }
            return
        }
        let conversation = conversations[index]
        let mine = message.senderId == me
        let local = message.id.hasPrefix("local-")
        let unread = selectedId == id || mine ? 0 : conversation.unreadCount + 1
        let latest = local ? conversation.latestSeq : maxSeq(conversation.latestSeq, message.seq)
        conversations[index] = conversation.with(lastMessage: message, unreadCount: unread, latestSeq: latest)
        if let sender = message.senderId, sender != me, !local {
            markDelivered(id, seq: message.seq)
        }
        if selectedId == id, isAppActive { Task { await markRead(id) } }
    }

    private func removeMessage(_ message: Message) {
        guard var list = messages[message.conversationId] else { return }
        list.removeAll { $0.id == message.id }
        messages[message.conversationId] = list
        if let index = conversations.firstIndex(where: { $0.id == message.conversationId }),
           conversations[index].lastMessage?.id == message.id {
            conversations[index] = conversations[index].with(lastMessage: list.last)
        }
    }

    private func replaceMessage(_ message: Message) {
        guard var list = messages[message.conversationId],
              let index = list.firstIndex(where: { $0.id == message.id }) else { return }
        list[index] = message
        messages[message.conversationId] = list
        if let ci = conversations.firstIndex(where: { $0.id == message.conversationId }),
           conversations[ci].lastMessage?.id == message.id {
            conversations[ci] = conversations[ci].with(lastMessage: message)
        }
    }

    private func replace(_ conversation: Conversation) {
        if let index = conversations.firstIndex(where: { $0.id == conversation.id }) {
            conversations[index] = conversation
        } else {
            conversations.insert(conversation, at: 0)
        }
    }

    private func sort(_ list: [Conversation]) -> [Conversation] {
        list.sorted {
            let a = $0.lastMessage?.createdAt ?? $0.createdAt
            let b = $1.lastMessage?.createdAt ?? $1.createdAt
            return a > b
        }
    }

    private func messageOrder(_ a: Message, _ b: Message) -> Bool {
        (Int(a.seq) ?? 0) < (Int(b.seq) ?? 0)
    }

    private func merge(_ existing: [Message], _ incoming: [Message]) -> [Message] {
        var byId: [String: Message] = [:]
        for message in existing { byId[message.id] = message }
        for message in incoming { byId[message.id] = message }
        return Array(byId.values)
    }

    private func maxSeq(_ a: String, _ b: String) -> String {
        (Int(a) ?? 0) >= (Int(b) ?? 0) ? a : b
    }

    private func normalizedServerURL() -> String {
        VeilDefaults.hostedAPIURL
    }

    private func encode<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CoreFailure(code: "encode", message: "Could not encode request")
        }
        return object
    }
}


private struct ScreenSessionInfo: Decodable {
    let token: String
}

private enum CallShareError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}
