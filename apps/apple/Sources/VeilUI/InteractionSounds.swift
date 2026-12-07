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
        play("call-join", volume: 0.55)
    }

    static func replyActivated() {
        play("reply-tick", volume: 0.34)
    }

    private static func play(_ name: String, volume: Float) {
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
