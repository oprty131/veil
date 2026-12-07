import Foundation
import AVFoundation
#if os(iOS)
import UIKit
#endif

#if os(iOS)
/// Deliberately light, one-shot feedback. `prepare()` is called immediately
/// before impact so the first send does not feel delayed.
enum InteractionHaptics {
    static func messageSent() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.prepare()
        generator.impactOccurred(intensity: 0.65)
    }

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

    static func joined() {
        play("call-join", volume: 0.50)
    }

    static func replyActivated() {
        play("reply-tick", volume: 0.52)
    }

    private static func play(_ name: String, volume: Float) {
        // A default iOS audio session obeys the ring/silent switch, which made
        // the reply tick appear completely broken on silenced phones. Use a
        // short playback session that mixes with whatever the user is already
        // listening to; AVFoundation restores the call session when a call
        // starts or ends.
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord {
            try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? session.setActive(true)
        }
        #endif
        let player: AVAudioPlayer
        if let cached = players[name] {
            player = cached
        } else {
            guard let url = resourceURL(name), let created = try? AVAudioPlayer(contentsOf: url) else { return }
            created.prepareToPlay()
            players[name] = created
            player = created
        }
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
