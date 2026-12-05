import Foundation
import AVFoundation
import AudioToolbox

/// TikTok-style send pop. The asset is bundled with VeilUI so it also works in
/// the unsigned sideload build, where no app-group container is available.
enum MessageSounds {
    private static var player: AVAudioPlayer?

    static func sent() {
        if let player {
            player.currentTime = 0
            player.play()
            return
        }
        guard let url = Bundle.module.url(forResource: "message-pop", withExtension: "wav") else {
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
