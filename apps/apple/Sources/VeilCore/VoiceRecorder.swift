import Foundation
import AVFoundation

/// Records a short AAC/M4A voice message. The Composer sends the original
/// recording; no transcoding or trimming is applied here.
@MainActor
public final class VoiceRecorder: ObservableObject {
    @Published public private(set) var isRecording = false
    @Published public private(set) var seconds = 0

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var output: URL?

    public init() {}

    public func requestPermission() async -> Bool {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if session.recordPermission == .granted { return true }
        return await withCheckedContinuation { continuation in
            session.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
        #else
        return true
        #endif
    }

    @discardableResult
    public func start() -> Bool {
        stop(discard: true)
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
        try? session.setActive(true)
        #endif
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("voice-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            // Speech only: ~60 KB per 15 s at 24 kHz mono 32 kbps.
            AVSampleRateKey: 24_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]
        do {
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            guard recorder.record() else { return false }
            self.recorder = recorder
            output = url
            isRecording = true
            seconds = 0
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.seconds += 1 }
            }
            return true
        } catch {
            try? FileManager.default.removeItem(at: url)
            return false
        }
    }

    public func stop(discard: Bool = false) -> URL? {
        timer?.invalidate()
        timer = nil
        isRecording = false
        recorder?.stop()
        recorder = nil
        let url = output
        output = nil
        seconds = 0
        if discard {
            if let url { try? FileManager.default.removeItem(at: url) }
            return nil
        }
        return url
    }

    public func cancel() { _ = stop(discard: true) }
}
