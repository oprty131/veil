import Accelerate
import CoreImage
import CoreMedia
import Foundation
import LiveKitWebRTC
import QuartzCore
import ReplayKit
import UIKit

/// Whole-screen broadcast for sideloaded Veil builds.
///
/// This target deliberately has no App Group. ReplayKit starts it, it reads a
/// one-time session token written to a named pasteboard by the main app, and
/// then it talks to the Veil API + Pion SFU directly as a screen-share peer.
@objc(SampleHandler)
final class SampleHandler: RPBroadcastSampleHandler {
    private let queue = DispatchQueue(label: "app.veil.broadcast", qos: .userInitiated)
    private let lock = NSLock()

    private var apiBase: String?
    private var sessionToken: String?
    private var mediaSession: String = ""
    private var lastEventId: Int64 = 0
    private var pollTimer: DispatchSourceTimer?

    private var factory: LKRTCPeerConnectionFactory?
    private var peer: LKRTCPeerConnection?
    private var videoSource: LKRTCVideoSource?
    private var videoTrack: LKRTCVideoTrack?
    private var capturer: LKRTCVideoCapturer?
    private var pendingCandidates: [[String: Any]] = []
    private var remoteDescriptionSet = false
    private var started = false
    private var failed = false
    private var stopped = false

    private var frameBusy = false
    private var lastFrameTime: CFTimeInterval = 0
    private var screenQuality = "auto"
    private var screenMaxDimension = 1920
    private var screenFps = 24
    private var screenBitrate = 2_500_000
    private var screenSender: LKRTCRtpSender?
    private lazy var ciContext = CIContext(options: [.useSoftwareRenderer: false])

    // MARK: - ReplayKit lifecycle

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        queue.async { [weak self] in self?.resolveHandoff() }
    }

    /// The main app exposes the session over loopback while a call is active.
    /// A named pasteboard remains as a fallback for older builds / races.
    private func resolveHandoff() {
        guard let url = URL(string: "http://127.0.0.1:47653/session") else {
            fallbackHandoff()
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.5
        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            guard let self else { return }
            guard let data,
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let token = object["token"] as? String,
                  let api = object["api"] as? String else {
                self.queue.async { self.fallbackHandoff() }
                return
            }
            let quality = object["quality"] as? String ?? "auto"
            self.queue.async { self.applyHandoff(token: token, api: api, quality: quality) }
        }.resume()
    }

    private func fallbackHandoff() {
        guard let handoff = UIPasteboard(name: UIPasteboard.Name("app.veil.screen-share"), create: false)?.string,
              !handoff.isEmpty else {
            finish("Open Veil, start a call, and tap Share Screen again.")
            return
        }
        let parts = handoff.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            finish("The screen-share handoff was invalid. Tap Share Screen again.")
            return
        }
        applyHandoff(
            token: String(parts[0]),
            api: String(parts[1]),
            quality: parts.count > 2 ? String(parts[2]) : "auto"
        )
    }

    private func applyHandoff(token: String, api: String, quality: String) {
        sessionToken = token
        apiBase = api.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        screenQuality = quality
        switch quality {
        case "standard":
            screenMaxDimension = 1280; screenFps = 24; screenBitrate = 1_500_000
        case "maximum":
            screenMaxDimension = 2560; screenFps = 30; screenBitrate = 8_000_000
        case "high":
            screenMaxDimension = 1920; screenFps = 30; screenBitrate = 6_000_000
        default:
            screenMaxDimension = 1920; screenFps = 30; screenBitrate = 6_000_000
        }
        // The token is single-use configuration, not something to leave in a
        // system-wide pasteboard after the broadcast starts.
        UIPasteboard(name: UIPasteboard.Name("app.veil.screen-share"), create: false)?.string = nil
        loadSessionAndConnect()
    }

    override func broadcastFinished() {
        stopEverything()
        endSession()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video, started else { return }
        lock.lock()
        if frameBusy {
            lock.unlock()
            return
        }
        frameBusy = true
        lock.unlock()
        queue.async { [weak self] in
            guard let self else { return }
            autoreleasepool { self.capture(sampleBuffer) }
            self.lock.lock()
            self.frameBusy = false
            self.lock.unlock()
        }
    }

    // MARK: - Session + signaling

    private func loadSessionAndConnect() {
        guard let apiBase, let sessionToken,
              let url = URL(string: "\(apiBase)/v1/screen-sessions/\(sessionToken)") else {
            finish("The screen-share session is missing.")
            return
        }
        URLSession.shared.dataTask(with: url) { [weak self] data, response, error in
            guard let self else { return }
            guard let data,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                self.queue.async { self.finish("The screen-share session expired. Tap Share Screen again.") }
                return
            }
            let servers = (object["iceServers"] as? [[String: Any]] ?? []).compactMap { item -> LKRTCIceServer? in
                let urls = item["urls"] as? [String] ?? (item["url"] as? String).map { [$0] } ?? []
                guard !urls.isEmpty else { return nil }
                return LKRTCIceServer(
                    urlStrings: urls,
                    username: item["username"] as? String,
                    credential: item["credential"] as? String
                )
            }
            self.queue.async { self.startWebRTC(servers: servers) }
        }.resume()
    }

    private func startWebRTC(servers: [LKRTCIceServer]) {
        guard !failed else { return }
        LKRTCInitializeSSL()
        let factory = LKRTCPeerConnectionFactory()
        self.factory = factory
        let config = LKRTCConfiguration()
        config.iceServers = servers
        config.sdpSemantics = .unifiedPlan
        config.bundlePolicy = .maxBundle
        let constraints = LKRTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let peer = factory.peerConnection(with: config, constraints: constraints, delegate: self) else {
            finish("WebRTC could not start in the broadcast extension.")
            return
        }
        self.peer = peer
        let source = factory.videoSource()
        let track = factory.videoTrack(with: source, trackId: "veil-screen")
        let capturer = LKRTCVideoCapturer(delegate: source)
        self.videoSource = source
        self.videoTrack = track
        self.screenSender = peer.add(track, streamIds: ["veil"])
        if let sender = screenSender {
            let params = sender.parameters
            if let encoding = params.encodings.first {
                encoding.maxBitrateBps = NSNumber(value: screenBitrate)
                encoding.maxFramerate = NSNumber(value: screenFps)
            }
            sender.parameters = params
        }
        self.capturer = capturer
        mediaSession = UUID().uuidString.lowercased()
        started = true
        sendSignal(["type": "join"])
        startPolling()
    }

    private func startPolling() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.3, repeating: 0.35)
        timer.setEventHandler { [weak self] in self?.poll() }
        pollTimer = timer
        timer.resume()
    }

    private func poll() {
        guard !failed, let apiBase, let sessionToken,
              let url = URL(string: "\(apiBase)/v1/screen-sessions/\(sessionToken)/events?after=\(lastEventId)") else {
            return
        }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let self, let data,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            if let status = object["status"] as? String, status == "ended" {
                self.queue.async { self.finish("Screen sharing was stopped.") }
                return
            }
            let events = object["events"] as? [[String: Any]] ?? []
            self.queue.async {
                for event in events {
                    if let raw = event["id"] as? String, let value = Int64(raw) { self.lastEventId = max(self.lastEventId, value) }
                    if let raw = event["id"] as? NSNumber { self.lastEventId = max(self.lastEventId, raw.int64Value) }
                    if let data = event["data"] as? [String: Any] { self.handle(signal: data) }
                }
            }
        }.resume()
    }

    private func sendSignal(_ input: [String: Any]) {
        guard let apiBase, let sessionToken,
              let url = URL(string: "\(apiBase)/v1/screen-sessions/\(sessionToken)/signal") else { return }
        var data = input
        if !mediaSession.isEmpty { data["session"] = mediaSession }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["data": data])
        URLSession.shared.dataTask(with: request) { [weak self] _, response, _ in
            guard let self, let http = response as? HTTPURLResponse,
                  !(200..<300).contains(http.statusCode) else { return }
            self.queue.async { self.finish("The media server rejected screen sharing.") }
        }.resume()
    }

    private func handle(signal: [String: Any]) {
        switch signal["type"] as? String {
        case "joined":
            sendSignal(["type": "media-state", "screen": true])
            publishOffer()
        case "answer":
            guard signal["pc"] as? String == "pub", let sdp = signal["sdp"] as? String else { return }
            setRemote(type: .answer, sdp: sdp)
        case "candidate":
            guard signal["pc"] as? String == "pub", let candidate = signal["candidate"] as? [String: Any] else { return }
            if remoteDescriptionSet {
                add(candidate)
            } else {
                pendingCandidates.append(candidate)
            }
        default:
            // The SFU also offers a subscriber connection. The extension only
            // publishes, so ignoring it keeps memory below the 50 MB cap.
            break
        }
    }

    private func publishOffer() {
        guard let peer else { return }
        let constraints = LKRTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        peer.offer(for: constraints) { [weak self] sdp, error in
            guard let self else { return }
            guard let sdp else {
                self.queue.async { self.finish(error?.localizedDescription ?? "Could not create the screen offer.") }
                return
            }
            peer.setLocalDescription(sdp) { [weak self] error in
                guard let self else { return }
                self.queue.async {
                    if let error {
                        self.finish(error.localizedDescription)
                    } else {
                        self.sendSignal(["type": "offer", "pc": "pub", "sdp": sdp.sdp])
                    }
                }
            }
        }
    }

    private func setRemote(type: LKRTCSdpType, sdp: String) {
        guard let peer else { return }
        peer.setRemoteDescription(LKRTCSessionDescription(type: type, sdp: sdp)) { [weak self] error in
            guard let self else { return }
            self.queue.async {
                if let error {
                    self.finish(error.localizedDescription)
                    return
                }
                self.remoteDescriptionSet = true
                for candidate in self.pendingCandidates { self.add(candidate) }
                self.pendingCandidates.removeAll()
            }
        }
    }

    private func add(_ data: [String: Any]) {
        guard let peer, let sdp = data["candidate"] as? String, !sdp.isEmpty else { return }
        let value = LKRTCIceCandidate(
            sdp: sdp,
            sdpMLineIndex: Int32(data["sdpMLineIndex"] as? Int ?? 0),
            sdpMid: data["sdpMid"] as? String
        )
        peer.add(value) { _ in }
    }

    // MARK: - Video path (tight memory budget)

    private func capture(_ sampleBuffer: CMSampleBuffer) {
        guard !failed, started, let source = videoSource, let capturer,
              let pixel = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let now = CACurrentMediaTime()
        // Respect the selected screen-sharing profile while staying inside the
        // extension's 50 MB memory budget.
        if now - lastFrameTime < (1.0 / Double(screenFps)) { return }
        lastFrameTime = now
        guard let scaled = scale(pixel, maxDimension: screenMaxDimension) else { return }
        let buffer = LKRTCCVPixelBuffer(pixelBuffer: scaled)
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        let frame = LKRTCVideoFrame(buffer: buffer, rotation: ._0, timeStampNs: Int64(time * 1_000_000_000))
        source.capturer(capturer, didCapture: frame)
    }

    private func scale(_ pixelBuffer: CVPixelBuffer, maxDimension: Int = 1920) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 1, height > 1 else { return nil }
        let factor = min(1.0, CGFloat(maxDimension) / CGFloat(max(width, height)))
        let targetWidth = max(2, Int((CGFloat(width) * factor).rounded()) & ~1)
        let targetHeight = max(2, Int((CGFloat(height) * factor).rounded()) & ~1)
        var output: CVPixelBuffer?
        let attributes: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        ]
        guard CVPixelBufferCreate(kCFAllocatorDefault, targetWidth, targetHeight,
                                  kCVPixelFormatType_32BGRA, attributes as CFDictionary, &output) == kCVReturnSuccess,
              let output else { return nil }

        if CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA {
            CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
            CVPixelBufferLockBaseAddress(output, [])
            defer {
                CVPixelBufferUnlockBaseAddress(output, [])
                CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly)
            }
            guard let sourceBase = CVPixelBufferGetBaseAddress(pixelBuffer),
                  let targetBase = CVPixelBufferGetBaseAddress(output) else { return nil }
            var source = vImage_Buffer(
                data: sourceBase,
                height: vImagePixelCount(height),
                width: vImagePixelCount(width),
                rowBytes: CVPixelBufferGetBytesPerRow(pixelBuffer)
            )
            var target = vImage_Buffer(
                data: targetBase,
                height: vImagePixelCount(targetHeight),
                width: vImagePixelCount(targetWidth),
                rowBytes: CVPixelBufferGetBytesPerRow(output)
            )
            let result = vImageScale_ARGB8888(&source, &target, nil, vImage_Flags(kvImageHighQualityResampling))
            return result == kvImageNoError ? output : nil
        }

        // ReplayKit occasionally hands us a YUV buffer. Core Image converts
        // and downscales that path without us retaining the source frame.
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let transform = CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y)
            .scaledBy(x: CGFloat(targetWidth) / extent.width, y: CGFloat(targetHeight) / extent.height)
        let scaled = image.transformed(by: transform)
        let bounds = CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight)
        ciContext.render(scaled, to: output, bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())
        return output
    }

    // MARK: - Teardown

    private func stopEverything() {
        // Even a failed share must tell the SFU to drop this publisher. The old
        // `!failed` guard meant a late failure left the other participant
        // staring at a frozen screen after the broadcast had died.
        if started, !stopped {
            stopped = true
            sendSignal(["type": "media-state", "screen": false])
            sendSignal(["type": "leave"])
        }
        failed = true
        pollTimer?.cancel()
        pollTimer = nil
        queue.async { [weak self] in
            guard let self else { return }
            self.peer?.close()
            self.peer = nil
            self.videoTrack = nil
            self.videoSource = nil
            self.capturer = nil
            self.factory = nil
            self.started = false
        }
    }

    private func endSession() {
        guard let apiBase, let sessionToken,
              let url = URL(string: "\(apiBase)/v1/screen-sessions/\(sessionToken)/end") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        URLSession.shared.dataTask(with: request).resume()
    }

    private func finish(_ message: String) {
        guard !failed else { return }
        failed = true
        stopEverything()
        endSession()
        let error = NSError(domain: "app.veil.broadcast", code: 1,
                            userInfo: [NSLocalizedDescriptionKey: message])
        finishBroadcastWithError(error)
    }
}

extension SampleHandler: LKRTCPeerConnectionDelegate {
    func peerConnection(_ peerConnection: LKRTCPeerConnection, didChange stateChanged: LKRTCSignalingState) {}

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didAdd stream: LKRTCMediaStream) {}

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didRemove stream: LKRTCMediaStream) {}

    func peerConnectionShouldNegotiate(_ peerConnection: LKRTCPeerConnection) {}

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didChange newState: LKRTCIceConnectionState) {
        if newState == .failed {
            queue.async { [weak self] in self?.finish("The screen-share media connection failed.") }
        }
    }

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didChange newState: LKRTCIceGatheringState) {}

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didGenerate candidate: LKRTCIceCandidate) {
        queue.async { [weak self] in
            self?.sendSignal([
                "type": "candidate",
                "pc": "pub",
                "candidate": [
                    "candidate": candidate.sdp,
                    "sdpMid": candidate.sdpMid ?? "",
                    "sdpMLineIndex": Int(candidate.sdpMLineIndex),
                ],
            ])
        }
    }

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didRemove candidates: [LKRTCIceCandidate]) {}

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didOpen dataChannel: LKRTCDataChannel) {}

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didAdd receiver: LKRTCRtpReceiver, streams: [LKRTCMediaStream]) {}

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didRemove receiver: LKRTCRtpReceiver) {}
}

