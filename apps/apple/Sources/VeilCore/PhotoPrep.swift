import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Downscales photos before they are uploaded.
///
/// Camera files are 3–12 MB; the blueprint targets ~150–250 KB per photo.
/// The longest side is capped at 1600 px and re-encoded as JPEG at quality
/// 0.82. Animated images (GIF/WebP) keep every frame, and anything ImageIO
/// cannot decode, or that is already small, is left untouched.
public enum PhotoPrep {
    public static let maxPixelSize = 1600
    private static let smallEnough = 400 * 1024

    /// Returns a new JPEG in the same directory, or nil when the original
    /// should be uploaded as-is. Never deletes the source: the composer may
    /// still be using it for the local preview.
    public static func compressedImage(at url: URL) -> URL? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        // Animated images must keep their frames.
        guard CGImageSourceGetCount(source) <= 1 else { return nil }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let originalAttributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let originalBytes = (originalAttributes?[.size] as? NSNumber)?.intValue ?? 0

        if width > 0, height > 0, max(width, height) <= maxPixelSize,
           originalBytes > 0, originalBytes <= smallEnough {
            return nil
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }

        let base = url.deletingPathExtension().lastPathComponent
        let target = url.deletingLastPathComponent()
            .appendingPathComponent("\(base)-\(UUID().uuidString.lowercased()).jpg")
        guard let destination = CGImageDestinationCreateWithURL(
            target as CFURL, UTType.jpeg.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(
            destination,
            thumbnail,
            [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: target)
            return nil
        }
        let newAttributes = try? FileManager.default.attributesOfItem(atPath: target.path)
        let newBytes = (newAttributes?[.size] as? NSNumber)?.intValue ?? 0
        if newBytes <= 0 || (originalBytes > 0 && newBytes >= originalBytes) {
            try? FileManager.default.removeItem(at: target)
            return nil
        }
        return target
    }
}
