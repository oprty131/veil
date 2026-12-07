import Foundation

public enum VeilCallQuality: String, CaseIterable, Sendable {
    case automatic
    case standard
    case high
    case maximum

    public var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .standard: return "Standard"
        case .high: return "High"
        case .maximum: return "Maximum"
        }
    }
}

public enum VeilPerformanceMode: String, CaseIterable, Sendable {
    case performance
    case balanced
    case quality

    public var title: String {
        switch self {
        case .performance: return "Performance"
        case .balanced: return "Balanced"
        case .quality: return "Quality"
        }
    }
}

public struct VeilMediaProfile: Sendable {
    public let maxWidth: Int
    public let maxHeight: Int
    public let fps: Int
    public let maxBitrate: Int
    public let screenMaxDimension: Int
    public let screenFps: Int
    public let screenBitrate: Int
    public let screenQualityToken: String
}

/// One source of truth for both the app and the Broadcast Upload Extension.
public enum VeilPerformanceSettings {
    public static let callQualityKey = "veil.perf.callQuality"
    public static let screenQualityKey = "veil.perf.screenQuality"
    public static let modeKey = "veil.perf.mode"

    public static var callQuality: VeilCallQuality {
        VeilCallQuality(rawValue: UserDefaults.standard.string(forKey: callQualityKey) ?? "") ?? .automatic
    }

    public static var screenQuality: VeilCallQuality {
        VeilCallQuality(rawValue: UserDefaults.standard.string(forKey: screenQualityKey) ?? "") ?? .automatic
    }

    public static var mode: VeilPerformanceMode {
        VeilPerformanceMode(rawValue: UserDefaults.standard.string(forKey: modeKey) ?? "") ?? .balanced
    }

    public static var profile: VeilMediaProfile {
        let call = callQuality
        let screen = screenQuality
        let mode = mode
        var width: Int
        var height: Int
        var fps: Int
        var bitrate: Int
        switch call {
        case .automatic, .high:
            width = 1280; height = 720; fps = 30; bitrate = 1_800_000
        case .standard:
            width = 640; height = 360; fps = 24; bitrate = 650_000
        case .maximum:
            width = 1280; height = 720; fps = 30; bitrate = 2_500_000
        }
        var screenDimension: Int
        var screenFps: Int
        var screenBitrate: Int
        switch screen {
        case .automatic, .high:
            screenDimension = 1920; screenFps = 24; screenBitrate = 2_500_000
        case .standard:
            screenDimension = 1280; screenFps = 15; screenBitrate = 1_000_000
        case .maximum:
            screenDimension = 2560; screenFps = 30; screenBitrate = 5_000_000
        }
        switch mode {
        case .performance:
            width = max(320, width * 3 / 4); height = max(180, height * 3 / 4)
            fps = min(fps, 24); bitrate = bitrate * 2 / 3
            screenDimension = min(screenDimension, 1600)
            screenFps = min(screenFps, 18)
            screenBitrate = screenBitrate * 2 / 3
        case .quality:
            bitrate = bitrate * 5 / 4
            screenBitrate = screenBitrate * 5 / 4
        case .balanced:
            break
        }
        let token = screen == .automatic ? "auto" : screen.rawValue
        return VeilMediaProfile(
            maxWidth: width,
            maxHeight: height,
            fps: fps,
            maxBitrate: bitrate,
            screenMaxDimension: screenDimension,
            screenFps: screenFps,
            screenBitrate: screenBitrate,
            screenQualityToken: token
        )
    }
}
