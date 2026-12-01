import SwiftUI
import VeilCore
#if os(macOS)
import AppKit
private typealias GalleryImage = NSImage
#else
import UIKit
private typealias GalleryImage = UIImage
#endif

/// Identifiable request for the full-screen multi-image gallery.
struct GalleryRequest: Identifiable {
    let id = UUID()
    let attachments: [Attachment]
    let startIndex: Int
    let clientId: String?
}

/// Full-screen, swipeable gallery for every photo/video in one message.
/// Tapping any grid cell opens the gallery at that attachment; swiping moves
/// through the rest instead of showing each image in isolation.
struct MediaGallery: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let attachments: [Attachment]
    let clientId: String?
    @State private var index: Int

    init(attachments: [Attachment], startIndex: Int, clientId: String?) {
        self.attachments = attachments
        self.clientId = clientId
        self._index = State(initialValue: min(max(startIndex, 0), max(attachments.count - 1, 0)))
    }

    private var current: Attachment? {
        guard attachments.indices.contains(index) else { return nil }
        return attachments[index]
    }

    private var currentRemote: URL? {
        guard let current, let url = URL(string: current.url),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        return url
    }

    private var currentShare: URL? {
        guard let current else { return nil }
        if let local = model.localPreviews[current.id],
           FileManager.default.fileExists(atPath: local.path) {
            return local
        }
        if let cached = MediaPrefetch.cached(for: current) {
            return cached
        }
        return currentRemote ?? URL(string: current.url)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            #if os(iOS)
            TabView(selection: $index) {
                ForEach(Array(attachments.enumerated()), id: \.element.id) { offset, attachment in
                    GalleryPage(attachment: attachment)
                        .tag(offset)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            #else
            if let current {
                GalleryPage(attachment: current)
            }
            #endif

            VStack {
                HStack(spacing: 10) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(.black.opacity(0.5), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close gallery")
                    Spacer()
                    if let share = currentShare {
                        ShareSheetButton(items: [share]) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(.black.opacity(0.5), in: Circle())
                        }
                        if let currentRemote {
                            Button { PlatformLink.open(currentRemote) } label: {
                                Image(systemName: "safari")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 38, height: 38)
                                    .background(.black.opacity(0.5), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Open image in browser")
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)

                Spacer()

                if attachments.count > 1 {
                    Text("\(index + 1) / \(attachments.count)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.45), in: Capsule())
                        .padding(.bottom, 20)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct GalleryPage: View {
    @EnvironmentObject private var model: AppModel
    let attachment: Attachment
    @State private var image: GalleryImage?
    @State private var failed = false

    var body: some View {
        GeometryReader { box in
            ZStack {
                if let image {
                    #if os(macOS)
                    Image(nsImage: image).resizable().scaledToFit()
                    #else
                    Image(uiImage: image).resizable().scaledToFit()
                    #endif
                } else if failed {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                        Text("Could not load this attachment")
                    }
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(.white.opacity(0.75))
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(width: box.size.width, height: box.size.height)
        }
        .task(id: attachment.id) { await load() }
    }

    private func load() async {
        if attachment.isVideo {
            // A still frame is enough while the gallery is open; tapping the
            // in-chat card still opens the video player.
            if let url = URL(string: attachment.url),
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https",
               let cg = await VideoPosterCache.load(url) {
                image = Self.platformImage(cg)
            } else {
                failed = true
            }
            return
        }
        guard attachment.isImage else { failed = true; return }

        var data: Data?
        if let cached = model.localPreviews[attachment.id] {
            data = try? Data(contentsOf: cached)
        } else if let local = MediaPrefetch.cached(for: attachment) {
            data = try? Data(contentsOf: local)
        } else if let url = URL(string: attachment.url),
                  let scheme = url.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https") {
            let fetched = try? await URLSession.shared.data(from: url)
            data = fetched?.0
        } else if let local = await model.mediaURL(for: attachment) {
            data = try? Data(contentsOf: local)
        }
        guard let data, let cg = MediaPrefetch.thumbnail(from: data, maxPixel: 2400) else {
            failed = true
            return
        }
        image = Self.platformImage(cg)
    }

    private static func platformImage(_ cgImage: CGImage) -> GalleryImage {
        #if os(macOS)
        return NSImage(cgImage: cgImage, size: .zero)
        #else
        return UIImage(cgImage: cgImage)
        #endif
    }
}
