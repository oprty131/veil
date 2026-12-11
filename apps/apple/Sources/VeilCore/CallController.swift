import AVFoundation
import CoreMedia
import Foundation
import LiveKitWebRTC
#if os(iOS)
import ReplayKit
#endif

/// A small Pion-compatible WebRTC client.
///
/// Signaling uses the chat WebSocket via the Rust core. Media goes directly to
/// the Oracle SFU. Each participant has a publisher connection (client offer)
/// and a subscriber connection (server offer).
@MainActor
public final class CallController {
    public private(set) var remoteVideoTracks: [(String, LKRTCVideoTrack)] = []
    /// True once the subscriber actually receives audio from another
    /// participant. Used to restore the participant's colour only when media
    /// flows, not merely when they press Answer.
    public private(set) var hasRemoteAudio = false
    public private(set) var remoteScreenSharing = false
    public private(set) var localCameraTrack: LKRTCVideoTrack?
    /// True once the publisher ICE connection is established. Used to avoid
    /// rebuilding a perfectly healthy call.
    public var isMediaConnected: Bool { mediaConnected }

    private weak var model: AppModel?
    private var factory: LKRTCPeerConnectionFactory?
    private var pub: LKRTCPeerConnection?
    private var sub: LKRTCPeerConnection?
    private var pubDelegate: PeerDelegate?
    private var subDelegate: PeerDelegate?
    private var audioTrack: LKRTCAudioTrack?
    private var videoSource: LKRTCVideoSource?
    private var videoTrack: LKRTCVideoTrack?
    private var capturer: LKRTCCameraVideoCapturer?
    private var callId: String?
    private var sessionId: String?
    private var joined = false
    private var mediaConnected = false
    private var videoMode = false
    private var joinTimeout: Task<Void, Never>?
    private var connectTimeout: Task<Void, Never>?
    private var cameraPosition: AVCaptureDevice.Position = .front
    private var iceServers: [IceServer] = []
    private var pubRemoteSet = false
    private var subRemoteSet = false
    private var pendingCandidates: [String: [[String: Any]]] = [:]
    private var screenSource: LKRTCVideoSource?
    private var screenTrack: LKRTCVideoTrack?
    private var screenCapturer: LKRTCVideoCapturer?
    private var videoSender: LKRTCRtpSender?
    private var screenSender: LKRTCRtpSender?
    private var lastSentScreenFrame: TimeInterval = 0
    /// Incremented for every connection teardown. Old peer callbacks must never
    /// change the status of a newly rebuilt call.
    private var epoch = 0
    private var pubIceGraceTask: Task<Void, Never>?
    private var subIceGraceTask: Task<Void, Never>?
    private var lastIceState: [String: LKRTCIceConnectionState] = [:]
    private var p2p = false
    private var peerId: String?
    private var p2pOfferTask: Task<Void, Never>?
    private var lastP2pOfferAt: TimeInterval = 0
    private var subConnected = false
    private var subEverConnected = false
    private var remoteAudioTrackIds = Set<String>()
    /// Pion may rewrite forwarded track ids; media-state marks the next new
    /// video track as the screen share in that case.
    private var expectScreenTrack = false

    public init() {}

    public func connect(model: AppModel, callId: String, mode: String, iceServers: [IceServer] = [], p2p: Bool = false, peerId: String? = nil) async {
        // Do not signal `leave` before `join`: those requests travel over
        // separate tasks and a late `leave` could close the peer connection we
        // just rebuilt. The SFU replaces an existing peer on `join`.
        await disconnect(notifyServer: false)
        self.model = model
        self.callId = callId
        self.sessionId = UUID().uuidString.lowercased()
        videoMode = mode == "video"
        self.p2p = p2p
        self.peerId = peerId
        self.iceServers = iceServers
        joined = false
        mediaConnected = false
        subConnected = false
        subEverConnected = false
        pubRemoteSet = false
        subRemoteSet = false
        pendingCandidates.removeAll()
        remoteVideoTracks = []
        remoteScreenSharing = false
        expectScreenTrack = false
        localCameraTrack = nil
        model.updateCallStatus("connecting")
        do {
            try configureAudioSession()
            guard self.callId == callId else { throw CallError.notConnected }
            LKRTCInitializeSSL()
            let factory = LKRTCPeerConnectionFactory()
            self.factory = factory
            let constraints = LKRTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
            let audioSource = factory.audioSource(with: constraints)
            let audio = factory.audioTrack(with: audioSource, trackId: "veil-audio")
            audioTrack = audio

            let pub = try makePeer(factory, kind: "pub")
            let sub = try makePeer(factory, kind: "sub")
            self.pub = pub
            self.sub = sub
            pub.add(audio, streamIds: ["veil"])
            if videoMode {
                try await startCamera(factory: factory, pub: pub)
            }
            if p2p {
                joined = true
                startConnectTimeout(callId: callId)
                p2pOfferTask?.cancel()
                p2pOfferTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    guard let self, !Task.isCancelled, self.callId == callId else { return }
                    self.startP2POffer()
                }
            } else {
                send(["type": "join"])
                joinTimeout = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 20_000_000_000)
                    guard let self, !self.joined, self.callId == callId else { return }
                    self.model?.handleCallConnectionFailure("The media server did not answer.")
                    await self.disconnect()
                }
            }
        } catch {
            model.handleCallConnectionFailure(error.localizedDescription)
            await disconnect()
        }
    }

    public func handle(signal: [String: Any], callId: String) {
        guard self.callId == callId else { return }
        if !p2p, let session = signal["session"] as? String, !session.isEmpty,
           let current = sessionId, session != current {
            // An answer from the previous connection must never mutate the
            // peer connections that belong to the new call session.
            return
        }
        switch signal["type"] as? String {
        case "joined":
            // A retried/duplicated callback must not publish a second offer
            // while the first negotiation is still in flight.
            guard !joined else { return }
            joined = true
            joinTimeout?.cancel()
            joinTimeout = nil
            startConnectTimeout(callId: callId)
            publishOffer()
        case "offer":
            let pc = signal["pc"] as? String ?? ""
            guard pc == "sub" || (p2p && pc == "pub"), let sdp = signal["sdp"] as? String else { return }
            answerSubscriber(sdp)
        case "answer":
            let pc = signal["pc"] as? String ?? ""
            guard pc == "pub" || (p2p && pc == "sub"), let sdp = signal["sdp"] as? String else { return }
            setRemote(pub, type: .answer, sdp: sdp)
        case "candidate":
            guard let data = signal["candidate"] as? [String: Any] else { return }
            let wire = signal["pc"] as? String ?? "pub"
            let kind = p2p ? (wire == "sub" ? "pub" : "sub") : (wire == "sub" ? "sub" : "pub")
            let ready = kind == "sub" ? subRemoteSet : pubRemoteSet
            if ready {
                addCandidate(kind == "sub" ? sub : pub, data)
            } else {
                pendingCandidates[kind, default: []].append(data)
            }
        case "media-state":
            let sharing = signal["screen"] as? Bool ?? false
            remoteScreenSharing = sharing
            if sharing && !remoteVideoTracks.contains(where: { isScreenTrack($0.1) || $0.0 == "Screen share" }) {
                let clueCount = remoteVideoTracks.filter { !isScreenTrack($0.1) && $0.0 != "Screen share" }.count
                // Only relabel an existing track when there are at least two
                // non-screen video tracks (remote camera + new share). A single
                // remote camera must not be mistaken for a screen in audio mode.
                if clueCount >= 2,
                   let index = remoteVideoTracks.lastIndex(where: { !isScreenTrack($0.1) && $0.0 != "Screen share" }) {
                    let track = remoteVideoTracks[index].1
                    remoteVideoTracks[index] = ("Screen share", track)
                    expectScreenTrack = false
                    model?.bumpCallRevision()
                } else {
                    expectScreenTrack = true
                }
            } else {
                expectScreenTrack = sharing &&
                    !remoteVideoTracks.contains(where: { isScreenTrack($0.1) || $0.0 == "Screen share" })
            }
            if !sharing {
                remoteVideoTracks.removeAll { isScreenTrack($0.1) || $0.0 == "Screen share" }
            }
            model?.bumpCallRevision()
        default:
            break
        }
    }

    /// The SFU accepting `join` only means the signaling socket is paired. If
    /// ICE never reaches `connected`, the UI would sit on "Connecting" forever.
    /// Supervise the actual media connection and fail into the existing
    /// reconnect path instead of pretending the call is still starting.
    private func startConnectTimeout(callId: String) {
        guard !mediaConnected else { return }
        connectTimeout?.cancel()
        let expectedEpoch = epoch
        connectTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard let self, !Task.isCancelled,
                  self.epoch == expectedEpoch,
                  self.callId == callId,
                  !self.mediaConnected else { return }
            self.model?.handleCallConnectionFailure("The media connection could not be established.")
            await self.disconnect()
        }
    }

    public func setMicrophone(_ enabled: Bool) throws {        guard let audioTrack else { throw CallError.notConnected }
        audioTrack.isEnabled = enabled
    }

    public func setCamera(_ enabled: Bool) async throws {
        if enabled {
            if videoTrack == nil {
                guard let factory, let pub else { throw CallError.notConnected }
                try await startCamera(factory: factory, pub: pub)
                // A track added after the initial offer needs a fresh offer.
                publishOffer()
            }
            videoTrack?.isEnabled = true
        } else {
            videoTrack?.isEnabled = false
        }
    }

    public func setScreenShare(_ enabled: Bool) async throws {
        #if os(iOS)
        if enabled {
            guard let factory, let pub else { throw CallError.notConnected }
            if screenTrack == nil {
                let source = factory.videoSource()
                let track = factory.videoTrack(with: source, trackId: "veil-screen")
                let capturer = LKRTCVideoCapturer(delegate: source)
                screenSource = source
                screenTrack = track
                screenCapturer = capturer
                screenSender = pub.add(track, streamIds: ["veil"])
                applyEncodingParameters(sender: screenSender, profile: VeilPerformanceSettings.profile, screen: true)
                publishOffer()
            }
            screenTrack?.isEnabled = true
            startScreenCapture()
        } else {
            stopScreenCapture()
            screenTrack?.isEnabled = false
            if let sender = screenSender {
                _ = pub?.removeTrack(sender)
            }
            screenSender = nil
            screenTrack = nil
            screenSource = nil
            screenCapturer = nil
            publishOffer()
        }
        #else
        throw CallError.screenShareUnavailable
        #endif
    }

    #if os(iOS)
    private func startScreenCapture() {
        let recorder = RPScreenRecorder.shared()
        guard recorder.isAvailable else { return }
        recorder.isMicrophoneEnabled = false
        let profile = VeilPerformanceSettings.profile
        recorder.startCapture { [weak self] sample, type, error in
            guard error == nil, type == .video,
                  let self,
                  let source = self.screenSource,
                  let capturer = self.screenCapturer,
                  let pixel = CMSampleBufferGetImageBuffer(sample) else { return }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            let interval = 1.0 / Double(max(profile.screenFps, 1))
            guard self.lastSentScreenFrame == 0 || time - self.lastSentScreenFrame >= interval else { return }
            self.lastSentScreenFrame = time
            let buffer = LKRTCCVPixelBuffer(pixelBuffer: pixel)
            let frame = LKRTCVideoFrame(buffer: buffer, rotation: ._0,
                                        timeStampNs: Int64(time * 1_000_000_000))
            source.capturer(capturer, didCapture: frame)
        } completionHandler: { _ in }
    }

    private func stopScreenCapture() {
        RPScreenRecorder.shared().stopCapture { _ in }
    }
    #endif

    public func switchCamera() async {
        guard capturer != nil else { return }
        cameraPosition = cameraPosition == .front ? .back : .front
        await startCapture()
    }

    /// iOS can pause a camera session when the app is backgrounded or when a
    /// system permission sheet takes over the screen. The track survives but
    /// stops producing frames, which looks like a frozen local preview. Stop
    /// and restart the existing capturer so the video track keeps its renderer.
    public func refreshVideoCapture() async {
        guard let videoTrack, videoTrack.isEnabled, capturer != nil else { return }
        await startCapture()
    }

    private func applyEncodingParameters(sender: LKRTCRtpSender?, profile: VeilMediaProfile, screen: Bool) {
        guard let sender else { return }
        let params = sender.parameters
        if let encoding = params.encodings.first {
            encoding.maxBitrateBps = NSNumber(value: screen ? profile.screenBitrate : profile.maxBitrate)
            encoding.maxFramerate = NSNumber(value: screen ? profile.screenFps : profile.fps)
        }
        sender.parameters = params
    }

    /// Apply changed Settings without rebuilding the call. Camera resolution
    /// changes restart the capturer; bitrate/fps changes apply live.
    public func applyPerformanceSettings() async {
        let profile = VeilPerformanceSettings.profile
        applyEncodingParameters(sender: videoSender, profile: profile, screen: false)
        applyEncodingParameters(sender: screenSender, profile: profile, screen: true)
        if let videoTrack, videoTrack.isEnabled {
            await startCapture()
        }
    }

    public func disconnect(notifyServer: Bool = false) async {
        epoch += 1
        lastIceState.removeAll()
        p2pOfferTask?.cancel()
        p2pOfferTask = nil
        p2p = false
        peerId = nil
        lastP2pOfferAt = 0
        pubIceGraceTask?.cancel()
        pubIceGraceTask = nil
        subIceGraceTask?.cancel()
        subIceGraceTask = nil
        joinTimeout?.cancel()
        joinTimeout = nil
        connectTimeout?.cancel()
        connectTimeout = nil
        if notifyServer, let id = callId {
            send(["type": "leave"], callId: id)
        }
        callId = nil
        sessionId = nil
        joined = false
        mediaConnected = false
        subConnected = false
        subEverConnected = false
        pubRemoteSet = false
        subRemoteSet = false
        pendingCandidates.removeAll()
        await capturer?.stopCapture()
        capturer = nil
        pub?.close()
        sub?.close()
        pub = nil
        sub = nil
        pubDelegate = nil
        subDelegate = nil
        remoteAudioTrackIds.removeAll()
        hasRemoteAudio = false
        audioTrack = nil
        videoTrack = nil
        videoSource = nil
        videoSender = nil
        localCameraTrack = nil
        #if os(iOS)
        stopScreenCapture()
        #endif
        screenTrack = nil
        screenSource = nil
        screenCapturer = nil
        screenSender = nil
        lastSentScreenFrame = 0
        factory = nil
        remoteVideoTracks = []
        remoteScreenSharing = false
        expectScreenTrack = false
        model?.bumpCallRevision()
    }

    private func makePeer(_ factory: LKRTCPeerConnectionFactory, kind: String) throws -> LKRTCPeerConnection {
        let config = LKRTCConfiguration()
        if iceServers.isEmpty {
            config.iceServers = [LKRTCIceServer(urlStrings: ["stun:stun.l.google.com:19302"])]
        } else {
            config.iceServers = iceServers.map { server in
                LKRTCIceServer(urlStrings: server.urls, username: server.username, credential: server.credential)
            }
        }
        config.sdpSemantics = .unifiedPlan
        config.bundlePolicy = .maxBundle
        let constraints = LKRTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let delegate = PeerDelegate(controller: self, kind: kind, epoch: epoch)
        guard let pc = factory.peerConnection(with: config, constraints: constraints, delegate: delegate) else {
            throw CallError.notConnected
        }
        if kind == "pub" { pubDelegate = delegate } else { subDelegate = delegate }
        return pc
    }

    public func startP2POffer() {
        guard p2p, !pubRemoteSet, callId != nil else { return }
        let now = Date().timeIntervalSinceReferenceDate
        guard now - lastP2pOfferAt >= 2 else { return }
        lastP2pOfferAt = now
        publishOffer()
    }

    private func publishOffer() {
        guard let pub, let model else { return }
        let expectedEpoch = epoch
        let constraints = LKRTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        pub.offer(for: constraints) { [weak self] sdp, error in
            Task { @MainActor in
                guard let self, self.epoch == expectedEpoch, self.pub === pub else { return }
                guard let sdp else {
                    model.handleCallConnectionFailure(error?.localizedDescription ?? "Could not create the call offer.")
                    return
                }
                pub.setLocalDescription(sdp) { [weak self] error in
                    Task { @MainActor in
                        guard let self, self.epoch == expectedEpoch, self.pub === pub else { return }
                        if let error {
                            model.handleCallConnectionFailure(error.localizedDescription)
                            return
                        }
                        self.send(["type": "offer", "pc": "pub", "sdp": sdp.sdp])
                    }
                }
            }
        }
    }

    private func answerSubscriber(_ sdp: String) {
        guard let sub, let model else { return }
        let expectedEpoch = epoch
        let description = LKRTCSessionDescription(type: .offer, sdp: sdp)
        sub.setRemoteDescription(description) { [weak self] error in
            Task { @MainActor in
                guard let self, self.epoch == expectedEpoch, self.sub === sub else { return }
                if let error {
                    model.handleCallConnectionFailure(error.localizedDescription)
                    return
                }
                self.subRemoteSet = true
                self.flushCandidates("sub")
                let constraints = LKRTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
                sub.answer(for: constraints) { [weak self] answer, error in
                    Task { @MainActor in
                        guard let self, self.epoch == expectedEpoch, self.sub === sub else { return }
                        guard let answer else {
                            model.handleCallConnectionFailure(error?.localizedDescription ?? "Could not create the call answer.")
                            return
                        }
                        sub.setLocalDescription(answer) { [weak self] error in
                            Task { @MainActor in
                                guard let self, self.epoch == expectedEpoch, self.sub === sub else { return }
                                if let error {
                                    model.handleCallConnectionFailure(error.localizedDescription)
                                } else {
                                    self.send(["type": "answer", "pc": "sub", "sdp": answer.sdp])
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func setRemote(_ pc: LKRTCPeerConnection?, type: LKRTCSdpType, sdp: String) {
        guard let pc else { return }
        let expectedEpoch = epoch
        pc.setRemoteDescription(LKRTCSessionDescription(type: type, sdp: sdp)) { [weak self] error in
            Task { @MainActor in
                guard let self, self.epoch == expectedEpoch,
                      (self.pub === pc || self.sub === pc) else { return }
                if let error {
                    self.model?.handleCallConnectionFailure(error.localizedDescription)
                } else {
                    if self.pub === pc { self.pubRemoteSet = true; self.flushCandidates("pub") }
                    if self.sub === pc { self.subRemoteSet = true; self.flushCandidates("sub") }
                }
            }
        }
    }

    private func flushCandidates(_ kind: String) {
        let queued = pendingCandidates.removeValue(forKey: kind) ?? []
        let pc = kind == "sub" ? sub : pub
        for data in queued { addCandidate(pc, data) }
    }

    private func addCandidate(_ pc: LKRTCPeerConnection?, _ data: [String: Any]) {
        guard let pc,
              let sdp = data["candidate"] as? String,
              !sdp.isEmpty else { return }
        let mid = data["sdpMid"] as? String
        let index = Int32(data["sdpMLineIndex"] as? Int ?? 0)
        pc.add(LKRTCIceCandidate(sdp: sdp, sdpMLineIndex: index, sdpMid: mid)) { _ in }
    }

    fileprivate func sendCandidate(kind: String, _ candidate: LKRTCIceCandidate, epoch: Int) {
        guard epoch == self.epoch else { return }
        send([
            "type": "candidate",
            "pc": kind,
            "candidate": [
                "candidate": candidate.sdp,
                "sdpMid": candidate.sdpMid ?? "",
                "sdpMLineIndex": Int(candidate.sdpMLineIndex),
            ],
        ])
    }

    private func send(_ data: [String: Any], callId: String? = nil) {
        guard let id = callId ?? self.callId else { return }
        let target = p2p ? (peerId ?? "") : "sfu"
        if target.isEmpty { return }
        var payload = data
        if !p2p, let sessionId, !sessionId.isEmpty {
            payload["session"] = sessionId
        }
        model?.sendCallSignal(payload, callId: id, to: target)
    }

    fileprivate func isScreenTrack(_ track: LKRTCVideoTrack) -> Bool {
        track.trackId.lowercased().contains("screen")
    }

    fileprivate func addRemote(_ track: LKRTCVideoTrack, epoch: Int) {
        guard epoch == self.epoch else { return }
        if remoteVideoTracks.contains(where: { $0.1.trackId == track.trackId }) { return }
        let screen = isScreenTrack(track) ||
            (expectScreenTrack && !remoteVideoTracks.contains(where: { isScreenTrack($0.1) || $0.0 == "Screen share" }))
        if screen {
            expectScreenTrack = false
            remoteScreenSharing = true
        }
        remoteVideoTracks.append((screen ? "Screen share" : "Guest", track))
        model?.bumpCallRevision()
    }

    fileprivate func removeRemote(_ track: LKRTCVideoTrack, epoch: Int) {
        guard epoch == self.epoch else { return }
        let removed = remoteVideoTracks.filter { $0.1.trackId == track.trackId }
        remoteVideoTracks.removeAll { $0.1.trackId == track.trackId }
        if removed.contains(where: { isScreenTrack($0.1) || $0.0 == "Screen share" }),
           !remoteVideoTracks.contains(where: { isScreenTrack($0.1) || $0.0 == "Screen share" }) {
            remoteScreenSharing = false
            expectScreenTrack = false
        }
        model?.bumpCallRevision()
    }

    fileprivate func addRemoteAudio(_ track: LKRTCMediaStreamTrack, epoch: Int) {
        guard epoch == self.epoch else { return }
        guard remoteAudioTrackIds.insert(track.trackId).inserted else { return }
        hasRemoteAudio = true
        model?.bumpCallRevision()
    }

    fileprivate func removeRemoteAudio(_ track: LKRTCMediaStreamTrack, epoch: Int) {
        guard epoch == self.epoch else { return }
        remoteAudioTrackIds.remove(track.trackId)
        hasRemoteAudio = !remoteAudioTrackIds.isEmpty
        model?.bumpCallRevision()
    }

    private func requestCameraAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    continuation.resume(returning: granted)
                }
            }
        default:
            return false
        }
    }

    private func startCamera(factory: LKRTCPeerConnectionFactory, pub: LKRTCPeerConnection) async throws {
        // AVFoundation does not show the system camera prompt just because a
        // capture session starts. Without this explicit request the first
        // video call can fail before the user ever sees a permission dialog.
        guard await requestCameraAccess() else {
            throw CallError.cameraDenied
        }
        // A hang-up or a newer connection can land while the permission sheet
        // is open. Do not attach a camera to a dead peer.
        guard self.callId != nil else { throw CallError.notConnected }
        let source = factory.videoSource()
        let track = factory.videoTrack(with: source, trackId: "veil-video")
        videoSource = source
        videoTrack = track
        localCameraTrack = track
        videoSender = pub.add(track, streamIds: ["veil"])
        applyEncodingParameters(sender: videoSender, profile: VeilPerformanceSettings.profile, screen: false)
        capturer = LKRTCCameraVideoCapturer(delegate: source)
        await startCapture()
        model?.bumpCallRevision()
    }

    private func startCapture() async {
        guard let capturer else { return }
        let devices = LKRTCCameraVideoCapturer.captureDevices()
        // WebRTC normally enumerates the cameras, but iOS 18 occasionally
        // returns an empty list until AVFoundation has been touched. Use the
        // native front camera as a fallback instead of leaving a black track.
        let fallback = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: cameraPosition)
        guard let device = devices.first(where: { $0.position == cameraPosition })
            ?? devices.first
            ?? fallback else {
            model?.reportCallError("The camera is unavailable. Close other camera apps and try again.")
            return
        }
        let profile = VeilPerformanceSettings.profile
        var formats = LKRTCCameraVideoCapturer.supportedFormats(for: device)
        if formats.isEmpty { formats = device.formats }
        let format = formats
            .filter {
                let size = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
                return size.width <= profile.maxWidth && size.height <= profile.maxHeight
            }
            .max { lhs, rhs in
                let a = CMVideoFormatDescriptionGetDimensions(lhs.formatDescription)
                let b = CMVideoFormatDescriptionGetDimensions(rhs.formatDescription)
                return a.width * a.height < b.width * b.height
            } ?? formats.first
        guard let format else {
            model?.reportCallError("This camera has no supported video format.")
            return
        }
        let fps = min(profile.fps, Int(format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 30))
        await capturer.stopCapture()
        capturer.startCapture(with: device, format: format, fps: fps) { [weak self] error in
            if let error {
                Task { @MainActor in
                    self?.model?.reportCallError("Camera error: " + error.localizedDescription)
                }
            }
        }
    }

    private func configureAudioSession() throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth])
        try session.setActive(true)
        #endif
    }

    fileprivate func iceStateChanged(_ kind: String, _ state: LKRTCIceConnectionState, epoch: Int) {
        guard epoch == self.epoch, self.callId != nil else { return }
        lastIceState[kind] = state
        switch state {
        case .connected, .completed:
            // Only the publisher connection proves that our media is flowing.
            // The subscriber can come up a moment earlier.
            if kind == "pub" {
                mediaConnected = true
                connectTimeout?.cancel()
                connectTimeout = nil
                pubIceGraceTask?.cancel()
                pubIceGraceTask = nil
                model?.updateCallStatus("connected")
            } else {
                subConnected = true
                subEverConnected = true
                subIceGraceTask?.cancel()
                subIceGraceTask = nil
            }
        case .disconnected:
            // ICE frequently reports a transient `disconnected` during a
            // healthy call (network switch, renegotiation, a bundle change).
            // Do not flip the whole call to "Reconnecting" on that signal:
            // wait for the grace window and only rebuild if it did not recover.
            if kind == "pub" {
                scheduleIceGrace(kind: kind, delay: 6)
            } else {
                let wasConnected = subEverConnected && subConnected
                subConnected = false
                // No remote tracks means there is nothing for the subscriber
                // to establish. Rebuilding in that state was the source of the
                // endless "Connecting…" loop when a peer had no media.
                if wasConnected { scheduleIceGrace(kind: kind, delay: 8) }
            }
        case .failed:
            // A failed peer will not recover on its own. Give it a short grace
            // so a simultaneous state callback does not start two rebuilds.
            if kind == "pub" {
                scheduleIceGrace(kind: kind, delay: 1.2)
            } else {
                let wasConnected = subEverConnected && subConnected
                subConnected = false
                if wasConnected { scheduleIceGrace(kind: kind, delay: 6) }
            }
        default:
            break
        }
    }

    private func scheduleIceGrace(kind: String, delay: Double) {
        let expectedEpoch = epoch
        if kind == "pub" {
            pubIceGraceTask?.cancel()
            pubIceGraceTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard let self, !Task.isCancelled, self.epoch == expectedEpoch,
                      self.callId != nil else { return }
                let state = self.lastIceState[kind]
                guard state == .disconnected || state == .failed else { return }
                self.model?.handleCallConnectionFailure("The media connection dropped.")
                await self.disconnect()
            }
        } else {
            subIceGraceTask?.cancel()
            subIceGraceTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard let self, !Task.isCancelled, self.epoch == expectedEpoch,
                      self.callId != nil else { return }
                let state = self.lastIceState[kind]
                guard state == .disconnected || state == .failed else { return }
                guard self.subConnected == false else { return }
                // The remote side may simply have left; with no tracks left to
                // recover, rebuilding would tear down a healthy call.
                guard !self.remoteVideoTracks.isEmpty || self.hasRemoteAudio else { return }
                self.model?.handleCallConnectionFailure("The media connection dropped.")
                await self.disconnect()
            }
        }
    }
}

private enum CallError: LocalizedError {
    case notConnected
    case noCamera
    case cameraDenied
    case screenShareUnavailable

    var errorDescription: String? {
        switch self {
        case .notConnected: return "The call is not connected."
        case .noCamera: return "This call has no camera track."
        case .cameraDenied: return "Camera access is off. Enable Camera for Veil in Settings and try again."
        case .screenShareUnavailable: return "Screen sharing is not available on this build yet."
        }
    }
}

private final class PeerDelegate: NSObject, LKRTCPeerConnectionDelegate, @unchecked Sendable {
    private weak var controller: CallController?
    private let kind: String
    private let epoch: Int

    init(controller: CallController, kind: String, epoch: Int) {
        self.controller = controller
        self.kind = kind
        self.epoch = epoch
    }

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didChange stateChanged: LKRTCSignalingState) {}

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didAdd stream: LKRTCMediaStream) {
        for track in stream.videoTracks {
            Task { @MainActor [weak controller] in controller?.addRemote(track, epoch: self.epoch) }
        }
        for track in stream.audioTracks {
            Task { @MainActor [weak controller] in controller?.addRemoteAudio(track, epoch: self.epoch) }
        }
    }

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didRemove stream: LKRTCMediaStream) {}

    func peerConnectionShouldNegotiate(_ peerConnection: LKRTCPeerConnection) {}

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didChange newState: LKRTCIceConnectionState) {
        Task { @MainActor [weak controller] in controller?.iceStateChanged(kind, newState, epoch: self.epoch) }
    }

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didChange newState: LKRTCIceGatheringState) {}

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didGenerate candidate: LKRTCIceCandidate) {
        Task { @MainActor [weak controller] in
            controller?.sendCandidate(kind: self.kind, candidate, epoch: self.epoch)
        }
    }

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didRemove candidates: [LKRTCIceCandidate]) {}

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didOpen dataChannel: LKRTCDataChannel) {}

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didAdd receiver: LKRTCRtpReceiver, streams: [LKRTCMediaStream]) {
        guard let track = receiver.track else { return }
        Task { @MainActor [weak controller] in
            if let video = track as? LKRTCVideoTrack {
                controller?.addRemote(video, epoch: self.epoch)
            } else {
                controller?.addRemoteAudio(track, epoch: self.epoch)
            }
        }
    }

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didRemove receiver: LKRTCRtpReceiver) {
        guard let track = receiver.track else { return }
        Task { @MainActor [weak controller] in
            if let video = track as? LKRTCVideoTrack {
                controller?.removeRemote(video, epoch: self.epoch)
            } else {
                controller?.removeRemoteAudio(track, epoch: self.epoch)
            }
        }
    }
}
