import Foundation
#if os(iOS)
import AudioToolbox
#endif

/// Sending a message should feel tactile, never noisy. The old bundled
/// "message-pop" cue was the single most distracting sound in the app; keep the
/// short vibration (which also fires in silent mode) and drop audio entirely.
enum MessageSounds {
    static func sent() {
        #if os(iOS)
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        #endif
    }
}
