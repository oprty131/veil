#if os(iOS)
import AVFoundation
import CallKit
import Foundation

/// Bridges Veil calls into the system Phone app.
///
/// `includesCallsInRecents` puts every Veil call in Phone > Recents. Tapping a
/// recents entry (or asking Siri to call a contact on Veil) launches the app
/// with an `INStartCallIntent`. Incoming rings are reported with
/// `reportNewIncomingCall`, so the lock-screen Accept/Decline UI is the real
/// system one instead of an in-app alert.
@MainActor
public final class CallKitManager: NSObject, CXProviderDelegate {
    public static let shared = CallKitManager()

    public weak var model: AppModel?

    private let provider: CXProvider
    private let controller = CXCallController()
    private var callUUIDs: [String: UUID] = [:]
    private var reportedIncoming: Set<String> = []
    private var activeCallId: String?

    override private init() {
        let configuration = CXProviderConfiguration(localizedName: "Veil")
        configuration.supportsVideo = true
        configuration.maximumCallGroups = 1
        configuration.maximumCallsPerCallGroup = 1
        configuration.supportedHandleTypes = [.generic]
        // Makes every Veil call appear in the native Phone > Recents log.
        configuration.includesCallsInRecents = true
        provider = CXProvider(configuration: configuration)
        super.init()
        provider.setDelegate(self, queue: .main)
    }

    /// `callId` is the Veil call UUID. CallKit needs a stable UUID for the
    /// lifetime of the call so accept/decline actions route correctly.
    private func uuid(for callId: String) -> UUID {
        if let existing = callUUIDs[callId] { return existing }
        let value = UUID(uuidString: callId) ?? UUID()
        callUUIDs[callId] = value
        return value
    }

    private func callId(for uuid: UUID) -> String? {
        callUUIDs.first(where: { $0.value == uuid })?.key
    }

    public func startOutgoing(callId: String, handle: String, video: Bool) {
        let uuid = uuid(for: callId)
        activeCallId = callId
        let action = CXStartCallAction(call: uuid, handle: CXHandle(type: .generic, value: handle))
        action.isVideo = video
        controller.request(CXTransaction(action: action)) { error in
            if let error {
                NSLog("Veil CallKit start failed: %@", error.localizedDescription)
            }
        }
    }

    public func reportIncoming(callId: String, handle: String, video: Bool) {
        guard !reportedIncoming.contains(callId) else { return }
        reportedIncoming.insert(callId)
        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: handle)
        update.localizedCallerName = handle
        update.hasVideo = video
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false
        provider.reportNewIncomingCall(with: uuid(for: callId), update: update) { [weak self] error in
            guard let error else { return }
            Task { @MainActor in
                self?.reportedIncoming.remove(callId)
                NSLog("Veil CallKit incoming failed: %@", error.localizedDescription)
            }
        }
    }

    /// When the user answers from Veil's own in-call UI, retire the system
    /// ringing card without starting a second outgoing call.
    public func answeredInApp(callId: String) {
        guard reportedIncoming.remove(callId) != nil, let uuid = callUUIDs[callId] else { return }
        provider.reportCall(with: uuid, endedAt: nil, reason: .answeredElsewhere)
    }

    public func end(callId: String) {
        reportedIncoming.remove(callId)
        guard let uuid = callUUIDs[callId] else { return }
        controller.request(CXTransaction(action: CXEndCallAction(call: uuid))) { error in
            if let error {
                NSLog("Veil CallKit end failed: %@", error.localizedDescription)
            }
        }
        callUUIDs[callId] = nil
        if activeCallId == callId { activeCallId = nil }
    }

    public func endAll() {
        for callId in Array(callUUIDs.keys) { end(callId: callId) }
        reportedIncoming.removeAll()
        activeCallId = nil
    }

    // MARK: - CXProviderDelegate

    public func providerDidReset(_ provider: CXProvider) {
        callUUIDs.removeAll()
        reportedIncoming.removeAll()
        activeCallId = nil
        #if DEBUG
        // XCUITests inject a call without registering it with CallKit; the
        // simulator resets the provider on launch, which would otherwise wipe
        // the fixture before the screenshot is taken.
        if ProcessInfo.processInfo.environment["VEIL_UITEST"] == "1" { return }
        #endif
        // A provider reset only invalidates CallKit's local UUID map. The
        // backend call and WebRTC media may still be healthy, so reconcile
        // instead of tearing the in-app call down. If the room really ended,
        // refreshCallSummary/appBecameActive will dismiss it.
        Task { @MainActor [weak self] in
            self?.model?.appBecameActive()
        }
    }

    public func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        action.fulfill()
        activeCallId = callId(for: action.callUUID)
        configureAudio()
    }

    public func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        let target = callId(for: action.callUUID)
        if let target { reportedIncoming.remove(target) }
        action.fulfill()
        configureAudio()
        Task { @MainActor [weak self] in
            guard let self, let model = self.model else { return }
            if let target, let incoming = model.incomingCall, incoming.id == target {
                await model.acceptCall()
            } else if model.incomingCall != nil {
                await model.acceptCall()
            }
        }
    }

    public func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        let target = callId(for: action.callUUID)
        action.fulfill()
        callUUIDs[target ?? ""] = nil
        reportedIncoming.remove(target ?? "")
        if activeCallId == target { activeCallId = nil }
        Task { @MainActor [weak self] in
            guard let self, let model = self.model else { return }
            if let target, let incoming = model.incomingCall, incoming.id == target {
                await model.declineCall()
            } else {
                await model.endCall()
            }
        }
    }

    public func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        action.fulfill()
        Task { @MainActor [weak self] in
            guard let self, let model = self.model else { return }
            if model.micEnabled == action.isMuted { model.toggleMicrophone() }
        }
    }

    public func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        configureAudio()
    }

    public func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
    }

    public func provider(_ provider: CXProvider, timedOutPerforming action: CXAction) {
        action.fail()
    }

    private func configureAudio() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth])
        try? session.setActive(true)
    }
}
#endif
