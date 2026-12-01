import Foundation
import CoreGraphics
import ImageIO
import VeilCore

/// Shared on-disk and in-memory cache for chat photos.
///
/// `AsyncImage`/`URLSession` only cache inside the HTTP cache, so a picture had
/// to be downloaded again on every launch and started loading only when its row
/// was composed. Rows now read this cache first, and the conversation
/// prefetches photos ahead of the viewport while the user reads.
enum MediaPrefetch {
    private final class ImageBox {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private static let images: NSCache<NSString, ImageBox> = {
        let cache = NSCache<NSString, ImageBox>()
        // Decoded bitmaps are the expensive part of scrolling. Keep a bounded
        // window so revisiting rows paints instantly without risking a
        // memory-warning kill on older devices.
        cache.totalCostLimit = 96 * 1024 * 1024
        cache.countLimit = 120
        return cache
    }()

    static func cachedImage(for attachment: Attachment) -> CGImage? {
        images.object(forKey: attachment.id as NSString)?.image
    }

    static func storeImage(_ image: CGImage, for attachment: Attachment) {
        images.setObject(
            ImageBox(image),
            forKey: attachment.id as NSString,
            cost: image.bytesPerRow * image.height
        )
    }

    /// Decode a bounded thumbnail instead of the full camera image. At 1000 px
    /// this is still sharp inside the largest chat card (316 pt @3x) and keeps
    /// per-row decode cost and texture memory low.
    static func thumbnail(from data: Data, maxPixel: Int = 1000) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func fileURL(for attachment: Attachment) -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let safe = attachment.filename.replacingOccurrences(of: "/", with: "-")
        return caches
            .appendingPathComponent("VeilImages", isDirectory: true)
            .appendingPathComponent(attachment.id + "-" + safe)
    }

    static func cached(for attachment: Attachment) -> URL? {
        guard let url = fileURL(for: attachment),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    @discardableResult
    static func save(_ data: Data, for attachment: Attachment) -> URL? {
        guard let url = fileURL(for: attachment) else { return nil }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// Downloads and decodes photos ahead of the reader. The on-disk queue is
    /// drained first so scrolling up into older pages does not start a decode
    /// at first paint, then a bounded number of downloads are turned into
    /// thumbnails as well.
    static func prefetch(_ attachments: [Attachment], limit: Int = 90) {
        // Only the cheap kind check runs on the caller (main) thread; file and
        // cache probing happens on the utility task.
        let queue = attachments.filter { $0.isImage }.prefix(limit)
        guard !queue.isEmpty else { return }
        Task.detached(priority: .utility) {
            var decoded = 0
            for attachment in queue {
                if Self.cachedImage(for: attachment) != nil { continue }
                if let file = Self.cached(for: attachment) {
                    guard decoded < 32,
                          let data = try? Data(contentsOf: file),
                          let image = Self.thumbnail(from: data) else { continue }
                    Self.storeImage(image, for: attachment)
                    decoded += 1
                    continue
                }
                guard let url = URL(string: attachment.url),
                      let scheme = url.scheme?.lowercased(),
                      scheme == "http" || scheme == "https" else { continue }
                var request = URLRequest(url: url)
                request.cachePolicy = .returnCacheDataElseLoad
                request.timeoutInterval = 20
                if let (data, response) = try? await URLSession.shared.data(for: request),
                   let http = response as? HTTPURLResponse,
                   (200..<300).contains(http.statusCode) {
                    Self.save(data, for: attachment)
                    if decoded < 32, let image = Self.thumbnail(from: data) {
                        Self.storeImage(image, for: attachment)
                        decoded += 1
                    }
                }
            }
        }
    }

    /// Warms the shared HTTP cache for avatars. AsyncImage reads the same cache.
    static func prefetchAvatars(_ urls: [String]) {
        let unique = Array(Set(urls.filter { $0.hasPrefix("http") }))
        guard !unique.isEmpty else { return }
        Task.detached(priority: .utility) {
            for text in unique {
                guard let url = URL(string: text) else { continue }
                var request = URLRequest(url: url)
                request.cachePolicy = .returnCacheDataElseLoad
                request.timeoutInterval = 15
                _ = try? await URLSession.shared.data(for: request)
            }
        }
    }
}
