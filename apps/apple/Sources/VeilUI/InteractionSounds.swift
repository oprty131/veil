import Foundation
import AVFoundation
#if os(iOS)
import UIKit
#endif

#if os(iOS)
/// Deliberately light, one-shot feedback. `prepare()` is called immediately
/// before impact so the cue arrives with the gesture, not a frame later.
/// Sending a normal message is silent and has no haptic/sound cue.
enum InteractionHaptics {
    static func replyActivated() {
        let generator = UIImpactFeedbackGenerator(style: .rigid)
        generator.prepare()
        generator.impactOccurred(intensity: 0.55)
    }
}
#endif

private final class InteractionSoundBundleToken {}

/// Two tiny, deliberate cues:
/// - one when a participant actually joins a live call
/// - one when a reply drag crosses its activation threshold
/// Ordinary message sending is completely silent.
enum InteractionSounds {
    private static var players: [String: AVAudioPlayer] = [:]
    private static var sessionPrepared = false

    /// Warm the tiny WAVs before the first gesture so threshold activation
    /// never stalls while AVAudioPlayer reads from the bundle.
    static func prepare() {
        _ = player(named: "reply-tick")
        _ = player(named: "call-join")
    }

    static func joined() {
        play("call-join", volume: 0.50)
    }

    static func replyActivated() {
        play("reply-tick", volume: 0.52)
    }

    private static func player(named name: String) -> AVAudioPlayer? {
        if let cached = players[name] { return cached }
        guard let url = resourceURL(name), let created = try? AVAudioPlayer(contentsOf: url) else { return nil }
        created.prepareToPlay()
        players[name] = created
        return created
    }

    private static func play(_ name: String, volume: Float) {
        // The default iOS audio session obeys the ring/silent switch, which
        // made the reply tick appear broken on silenced phones. Configure a
        // mixing playback session once, not on every cue. A call switches the
        // category to `.playAndRecord`; the next cue rebuilds the playback
        // session after the call ends.
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if session.category == .playAndRecord {
            sessionPrepared = false
        } else if !sessionPrepared || session.category != .playback {
            try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? session.setActive(true)
            sessionPrepared = true
        }
        #endif
        guard let player = player(named: name) else { return }
        player.volume = volume
        player.currentTime = 0
        player.play()
    }

    private static func resourceURL(_ name: String) -> URL? {
        var bundles: [Bundle] = []
        #if SWIFT_PACKAGE
        bundles.append(Bundle.module)
        #endif
        bundles.append(Bundle(for: InteractionSoundBundleToken.self))
        bundles.append(Bundle.main)
        for bundle in bundles {
            if let url = bundle.url(forResource: name, withExtension: "wav") {
                return url
            }
        }
        return nil
    }
}
