import Foundation
import AVFoundation
import CoreGraphics
import ImageIO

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

    private static func diskURL(_ url: URL) -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        // Hash the path only: signed query parameters change every launch, but
        // the media path stays the same, so posters survive relaunches.
        var hash: UInt64 = 1469598103934665603
        for byte in url.path.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1099511628211
        }
        return caches
            .appendingPathComponent("VeilVideoPosters", isDirectory: true)
            .appendingPathComponent("poster-\(String(hash, radix: 16)).jpg")
    }

    private static func saveToDisk(_ image: CGImage, for url: URL) {
        guard let target = diskURL(url) else { return }
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        guard let destination = CGImageDestinationCreateWithURL(
            target as CFURL, "public.jpeg" as CFString, 1, nil
        ) else { return }
        CGImageDestinationAddImage(destination, image,
                                   [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        _ = CGImageDestinationFinalize(destination)
    }

    static func load(_ url: URL, seconds: Double = 1) async -> CGImage? {
        if let hit = cached(url) { return hit }
        if let disk = diskURL(url),
           let data = try? Data(contentsOf: disk),
           let source = CGImageSourceCreateWithData(data as CFData, nil),
           let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            cache.setObject(Box(decoded), forKey: url.absoluteString as NSString)
            return decoded
        }
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 720)
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        guard let result = try? await generator.image(at: time) else { return nil }
        cache.setObject(Box(result.image), forKey: url.absoluteString as NSString)
        saveToDisk(result.image, for: url)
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


/// Cached natural size for video cards. Probing used to happen only when a row
/// appeared, so scrolling into an uncached clip visibly resized the card. Sizes
/// are now prefetched for the loaded page and read synchronously during layout.
enum VideoSizeCache {
    private final class Box {
        let size: CGSize
        init(_ size: CGSize) { self.size = size }
    }

    private static let cache = NSCache<NSString, Box>()

    static func cached(_ url: URL) -> CGSize? {
        cache.object(forKey: url.absoluteString as NSString)?.size
    }

    static func store(_ size: CGSize, for url: URL) {
        cache.setObject(Box(size), forKey: url.absoluteString as NSString)
    }

    static func load(_ url: URL) async -> CGSize? {
        if let hit = cached(url) { return hit }
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform) else { return nil }
        let transformed = natural.applying(transform)
        let width = abs(transformed.width)
        let height = abs(transformed.height)
        guard width > 0, height > 0 else { return nil }
        let size = CGSize(width: width, height: height)
        store(size, for: url)
        return size
    }

    static func prefetch(_ urls: [String], limit: Int = 40) {
        let unique = Array(Set(urls.filter { $0.hasPrefix("http") || $0.hasPrefix("file://") })).prefix(limit)
        guard !unique.isEmpty else { return }
        Task.detached(priority: .utility) {
            for text in unique {
                guard let url = URL(string: text), Self.cached(url) == nil else { continue }
                _ = await Self.load(url)
            }
        }
    }
}
