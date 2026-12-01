import SwiftUI
import VeilCore
#if os(macOS)
import AppKit
private typealias ThumbImage = NSImage
#else
import UIKit
private typealias ThumbImage = UIImage
#endif

/// Small preview used in reply banners and reply quotes.
///
/// Replying to one photo/video inside a multi-attachment message should show
/// that exact attachment, not a generic "Photo" label. This loads from the
/// decoded cache first, then the local file or signed URL.
struct AttachmentThumbnail: View {
    let attachment: Attachment
    var size: CGFloat = 40

    @State private var image: ThumbImage?
    @State private var poster: CGImage?

    private var icon: String {
        if attachment.isVideo { return "film" }
        if attachment.isImage { return "photo" }
        return "doc"
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(VeilTheme.violet.opacity(0.14))
            if let image {
                #if os(macOS)
                Image(nsImage: image).resizable().scaledToFill()
                #else
                Image(uiImage: image).resizable().scaledToFill()
                #endif
            } else if let poster {
                Image(decorative: poster, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: icon)
                    .font(.system(size: size * 0.34, weight: .medium))
                    .foregroundStyle(VeilTheme.violet)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(VeilTheme.border))
        .task(id: attachment.id) { await load() }
    }

    private func load() async {
        if attachment.isVideo {
            guard let url = URL(string: attachment.url),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { return }
            poster = await VideoPosterCache.load(url)
            return
        }
        guard attachment.isImage else { return }
        if let cached = MediaPrefetch.cachedImage(for: attachment) {
            image = Self.platformImage(cached)
            return
        }
        let data: Data?
        if let local = MediaPrefetch.cached(for: attachment) {
            data = try? Data(contentsOf: local)
        } else if let url = URL(string: attachment.url),
                  let scheme = url.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https") {
            let fetched = try? await URLSession.shared.data(from: url)
            data = fetched?.0
        } else if let url = URL(string: attachment.url), url.isFileURL {
            data = try? Data(contentsOf: url)
        } else {
            data = nil
        }
        guard let data, let cgImage = MediaPrefetch.thumbnail(from: data, maxPixel: 240) else { return }
        MediaPrefetch.storeImage(cgImage, for: attachment)
        image = Self.platformImage(cgImage)
    }

    private static func platformImage(_ cgImage: CGImage) -> ThumbImage {
        #if os(macOS)
        return NSImage(cgImage: cgImage, size: .zero)
        #else
        return UIImage(cgImage: cgImage)
        #endif
    }
}
