import Foundation
import AVFoundation
import AudioToolbox

/// TikTok-style send pop. The asset is bundled with VeilUI so it also works in
/// the unsigned sideload build, where no app-group container is available.
private final class MessageSoundBundleToken {}

enum MessageSounds {
    private static var player: AVAudioPlayer?

    private static var resourceURL: URL? {
        var bundles: [Bundle] = []
        #if SWIFT_PACKAGE
        bundles.append(Bundle.module)
        #endif
        bundles.append(Bundle(for: MessageSoundBundleToken.self))
        bundles.append(Bundle.main)
        for bundle in bundles {
            if let url = bundle.url(forResource: "message-pop", withExtension: "wav") {
                return url
            }
        }
        return nil
    }

    static func sent() {
        #if os(iOS)
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        #endif
        if let player {
            player.currentTime = 0
            player.play()
            return
        }
        guard let url = resourceURL else {
            #if os(iOS)
            AudioServicesPlaySystemSound(1104)
            #endif
            return
        }
        guard let created = try? AVAudioPlayer(contentsOf: url) else { return }
        created.volume = 0.55
        created.prepareToPlay()
        player = created
        created.play()
    }
}
