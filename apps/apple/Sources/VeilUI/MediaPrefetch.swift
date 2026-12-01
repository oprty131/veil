import Foundation
import VeilCore

/// Shared on-disk cache for chat photos.
///
/// `AsyncImage`/`URLSession` only cache inside the HTTP cache, so a picture had
/// to be downloaded again on every launch and started loading only when its row
/// was composed. Rows now read this file first, and the conversation prefetches
/// the next few photos in the background while the user reads.
enum MediaPrefetch {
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

    /// Downloads recent photos while the chat sits idle, so scrolling into them
    /// shows the picture instead of a spinner.
    static func prefetch(_ attachments: [Attachment], limit: Int = 90) {
        let queue = attachments
            .filter { $0.isImage && $0.url.hasPrefix("http") && cached(for: $0) == nil }
            .prefix(limit)
        guard !queue.isEmpty else { return }
        Task.detached(priority: .utility) {
            for attachment in queue {
                guard let url = URL(string: attachment.url) else { continue }
                var request = URLRequest(url: url)
                request.cachePolicy = .returnCacheDataElseLoad
                request.timeoutInterval = 20
                if let (data, response) = try? await URLSession.shared.data(for: request),
                   let http = response as? HTTPURLResponse,
                   (200..<300).contains(http.statusCode) {
                    save(data, for: attachment)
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
