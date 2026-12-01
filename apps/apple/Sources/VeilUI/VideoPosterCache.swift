import Foundation
import AVFoundation
import CoreGraphics

/// First-frame posters for inline videos.
///
/// Generating a frame used to happen synchronously on the main actor, which
/// blocked scrolling whenever a video row came into view. The generator now
/// runs asynchronously, results are cached, and upcoming videos are warmed
/// while the reader sits in the conversation.
enum VideoPosterCache {
    private final class Box {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private static let cache = NSCache<NSString, Box>()

    static func cached(_ url: URL) -> CGImage? {
        cache.object(forKey: url.absoluteString as NSString)?.image
    }

    static func load(_ url: URL, seconds: Double = 1) async -> CGImage? {
        if let hit = cached(url) { return hit }
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 720)
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        guard let result = try? await generator.image(at: time) else { return nil }
        cache.setObject(Box(result.image), forKey: url.absoluteString as NSString)
        return result.image
    }

    /// Warms posters for the newest clips only. Poster extraction downloads
    /// video headers, so this stays deliberately bounded.
    static func prefetch(_ urls: [String], limit: Int = 12) {
        let unique = Array(Set(urls.filter { $0.hasPrefix("http") })).prefix(limit)
        guard !unique.isEmpty else { return }
        Task.detached(priority: .utility) {
            for text in unique {
                guard let url = URL(string: text), Self.cached(url) == nil else { continue }
                _ = await Self.load(url)
            }
        }
    }
}
