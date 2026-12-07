import SwiftUI
import AVKit
import ImageIO
import VeilCore
#if os(macOS)
import AppKit
private typealias MediaImage = NSImage
#else
import UIKit
private typealias MediaImage = UIImage
#endif

struct MediaAttachmentView: View {
    @EnvironmentObject private var model: AppModel
    let attachment: Attachment
    var sizeOverride: CGSize? = nil
    var fill: Bool = false
    var clientId: String? = nil
    /// When set, tapping the media opens a shared gallery instead of this
    /// attachment's own single-image viewer.
    var onOpen: (() -> Void)? = nil
    @State private var localURL: URL?
    @State private var image: MediaImage?
    @State private var displayURL: URL?
    @State private var showViewer = false
    @State private var failed = false
    @State private var probedSize: CGSize?

    /// Discord-like media card: fill most of the chat width, never a full
    /// portrait screen. iOS previously rendered videos at their natural size,
    /// so a phone clip filled the whole window.
    private var sizeProbeURL: URL? {
        if let preview = model.localPreviews[attachment.id] { return preview }
        if let remote = remotePlaybackURL { return remote }
        if let local = URL(string: attachment.url), local.isFileURL { return local }
        return nil
    }

    private var cachedProbedSize: CGSize? {
        guard attachment.isVideo, attachment.width == nil,
              let url = sizeProbeURL, let size = VideoSizeCache.cached(url) else { return nil }
        return fitted(size)
    }

    private var cardSize: CGSize {
        // A grid cell already knows its exact square; never re-fit that.
        if let sizeOverride { return sizeOverride }
        // Prefetched sizes are available before the first frame, so a clip's
        // card never changes size while scrolling.
        if let cachedProbedSize { return cachedProbedSize }
        if let probedSize { return fitted(probedSize) }
        return mediaSize
    }

    private var maxCardWidth: CGFloat {
        #if os(macOS)
        380
        #else
        // The bubble also owns horizontal padding and shares the row with an
        // avatar and margins. Budget those explicitly so media can never push
        // a short screen wider than the viewport.
        min(316.0, max(172.0, UIScreen.main.bounds.width - 116))
        #endif
    }

    /// Clamps any aspect ratio into the card bounds. Local photos report their
    /// *pixel* size (e.g. 4032×3024); using that directly made the bubble grow
    /// huge for a moment while an upload was in flight.
    private func fitted(_ size: CGSize) -> CGSize {
        MediaCardLayout.fit(size, maxWidth: maxCardWidth, maxHeight: 330)
    }

    private var mediaSize: CGSize {
        guard let width = attachment.width, let height = attachment.height, width > 0, height > 0 else {
            return fitted(CGSize(width: maxCardWidth, height: maxCardWidth * 9 / 16))
        }
        return fitted(CGSize(width: CGFloat(width), height: CGFloat(height)))
    }

    var body: some View {
        Group {
            if failed {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                    Text("Could not load attachment")
                }
                .font(.system(.caption, design: .rounded))
                .foregroundStyle(VeilTheme.danger)
                .padding(10)
                .background(VeilTheme.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
            } else if let localURL {
                media(at: localURL)
            } else {
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small)
                    Text("Loading \(attachment.kind)…")
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                }
                .padding(12)
                .background(VeilTheme.elevated.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .task(id: attachment.id) {
            failed = false
            // Probe the clip's real aspect ratio off the main actor. When the
            // conversation prefetched this URL the size is already cached and
            // the card is laid out correctly from its very first frame.
            if attachment.isVideo, attachment.width == nil,
               let probeURL = sizeProbeURL, VideoSizeCache.cached(probeURL) == nil,
               let size = await VideoSizeCache.load(probeURL) {
                probedSize = size
            }
            // The sender's own media: the server message carries the signed
            // remote URL, but we kept the staged local file, so render that
            // immediately instead of showing an empty card while it downloads.
            if let preview = model.localPreviews[attachment.id],
               preview.isFileURL,
               FileManager.default.fileExists(atPath: preview.path) {
                localURL = preview
                displayURL = preview
                if attachment.isImage {
                    image = await Self.decodeFile(preview, for: attachment)
                    noteImageSize(image)
                }
                return
            }
            // Attachments that are still uploading point at a local file. Never
            // send those through the server download path: that was the 404
            // ("Request failed (404)") users saw while an upload finished.
            if let local = URL(string: attachment.url), local.isFileURL,
               FileManager.default.fileExists(atPath: local.path) {
                localURL = local
                displayURL = local
                if attachment.isImage {
                    image = await Self.decodeFile(local, for: attachment)
                    noteImageSize(image)
                }
                return
            }
            // Photos already on disk render instantly, even before the network
            // is touched (reopening a chat used to refetch every image).
            if attachment.isImage, let cached = MediaPrefetch.cached(for: attachment),
               let cachedImage = await Self.decodeFile(cached, for: attachment) {
                image = cachedImage
                noteImageSize(cachedImage)
                localURL = cached
                displayURL = cached
                return
            }
            if attachment.isVideo, let remote = remotePlaybackURL {
                // Video starts immediately over HTTP range requests instead of
                // waiting for the Rust core to download the whole file first.
                localURL = remote
                displayURL = remote
            } else if attachment.isImage, let remote = remotePlaybackURL {
                await loadRemoteImage(remote)
            } else if attachment.kind == "file", let remote = remotePlaybackURL {
                // A file card does not need the core cache. Using the signed
                // URL avoids "No such file or directory" when the cache was
                // pruned between sessions.
                localURL = remote
                displayURL = remote
            } else {
                await load()
            }
        }
        .overlay {
            if let clientId, let state = model.uploads[attachment.id] {
                ZStack {
                    Color.black.opacity(0.38)
                    if state.failed != nil {
                        VStack(spacing: 2) {
                            Text("Upload failed")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                            Text("Tap to retry")
                                .font(.system(size: 9, design: .rounded))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { model.retryAttachment(clientId, attachment.id) }
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    Button {
                        model.cancelAttachment(clientId, attachment.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(.black.opacity(0.6), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(4)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .veilImageCover(isPresented: $showViewer) {
            viewer
        }
    }



    /// Image decoding is expensive; keep it off the main actor so scrolling
    /// does not hitch while photos are prepared for display. Images are also
    /// downsampled to a display size and kept in an in-memory cache: loading a
    /// 4032 px camera photo at full resolution used to blow up texture memory
    /// on long media threads and every newly visible row decoded again.
    private static func decodeFile(_ url: URL, for attachment: Attachment) async -> MediaImage? {
        if let cached = MediaPrefetch.cachedImage(for: attachment) {
            return Self.platformImage(cached)
        }
        return await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = Self.thumbnail(from: source) else { return nil }
            MediaPrefetch.storeImage(image, for: attachment)
            return Self.platformImage(image)
        }.value
    }

    private static func decodeData(_ data: Data, for attachment: Attachment) async -> MediaImage? {
        if let cached = MediaPrefetch.cachedImage(for: attachment) {
            return Self.platformImage(cached)
        }
        return await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = Self.thumbnail(from: source) else { return nil }
            MediaPrefetch.storeImage(image, for: attachment)
            return Self.platformImage(image)
        }.value
    }

    private static func thumbnail(from source: CGImageSource) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1000,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func platformImage(_ cgImage: CGImage) -> MediaImage {
        #if os(macOS)
        return NSImage(cgImage: cgImage, size: .zero)
        #else
        return UIImage(cgImage: cgImage)
        #endif
    }

    @ViewBuilder private var viewer: some View {
        if let image, let display = displayURL ?? localURL {
            // Share the cached local file when there is one; use the signed
            // remote URL for "Open in browser". Passing the cache path to the
            // browser button made it do nothing for received photos.
            ImageLightbox(filename: attachment.filename,
                          imageURL: localShareURL(fallback: display),
                          openURL: remotePlaybackURL,
                          image: image)
        }
    }

    private func localShareURL(fallback: URL) -> URL {
        if let localURL, localURL.isFileURL,
           FileManager.default.fileExists(atPath: localURL.path) {
            return localURL
        }
        return fallback
    }

    @ViewBuilder private func media(at url: URL) -> some View {
        if attachment.isImage {
            if let image {
                imageView(image, fill: fill)
                    .frame(width: cardSize.width, height: cardSize.height)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .onTapGesture {
                        if let onOpen { onOpen() } else { showViewer = true }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(6)
                            .background(.black.opacity(0.38), in: Circle())
                            .padding(7)
                    }
                    .accessibilityLabel("Open \(attachment.filename)")
            } else {
                imageLoading
            }
        } else if attachment.isVideo {
            VStack(alignment: .leading, spacing: 6) {
                VeilVideoPlayer(url: url, mime: attachment.mime, remoteURL: remotePlaybackURL, size: cardSize)
            }
        } else if attachment.isAudio {
            VeilAudioPlayer(url: url)
        } else {
            fileCard(at: url)
        }
    }

    private var imageLoading: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(VeilTheme.elevated.opacity(0.65))
                .frame(width: cardSize.width, height: cardSize.height)
            ProgressView().tint(VeilTheme.violet)
        }
    }

    @ViewBuilder private func imageView(_ image: MediaImage, fill: Bool = false) -> some View {
        #if os(macOS)
        Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: fill ? .fill : .fit)
        #else
        Image(uiImage: image)
            .resizable()
            .aspectRatio(contentMode: fill ? .fill : .fit)
        #endif
    }

    private func fileCard(at url: URL) -> some View {
        HStack(spacing: 10) {
            Image(systemName: attachment.isAudio ? "waveform" : "doc.fill")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(VeilTheme.violet)
                .frame(width: 34, height: 34)
                .background(VeilTheme.violet.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(attachment.kind == "file" ? attachment.filename : "Voice message")
                    .font(.system(.caption, design: .rounded, weight: .medium))
                    .foregroundStyle(VeilTheme.text)
                    .lineLimit(1)
                Text(VeilFormat.bytes(attachment.bytes))
                    .font(.system(size: 9, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
            }
            Spacer(minLength: 10)
            ShareLink(item: {
                if url.isFileURL, FileManager.default.fileExists(atPath: url.path) { return url }
                return remotePlaybackURL ?? url
            }()) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(VeilTheme.muted)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(VeilTheme.elevated.opacity(0.7), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(VeilTheme.border))
        .frame(maxWidth: 380)
        .contentShape(RoundedRectangle(cornerRadius: 11))
        .onTapGesture {
            if let remote = remotePlaybackURL { PlatformLink.open(remote) }
        }
    }

    private func noteImageSize(_ image: MediaImage?) {
        guard let image, !attachment.isVideo else { return }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return }
        // If an old upload omitted dimensions, derive the card from the
        // decoded pixels instead of falling back to a fixed 16:9 box.
        if attachment.width == nil || attachment.height == nil {
            probedSize = size
        }
    }

    private var remotePlaybackURL: URL? {
        guard let url = URL(string: attachment.url),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        return url
    }

    private func loadRemoteImage(_ remote: URL) async {
        var request = URLRequest(url: remote)
        request.cachePolicy = .returnCacheDataElseLoad
        request.timeoutInterval = 20
        for attempt in 0..<2 {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let decoded = await Self.decodeData(data, for: attachment) else { throw URLError(.cannotDecodeContentData) }
                image = decoded
                noteImageSize(decoded)
                displayURL = remote
                if let cached = cacheImage(data) {
                    localURL = cached
                } else {
                    localURL = remote
                }
                return
            } catch {
                // Cloudflare returns 502 while the origin gateway reconnects;
                // one short retry is usually enough and keeps the row from
                // flashing an error.
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                }
            }
        }
        await load()
    }

    private func cacheImage(_ data: Data) -> URL? {
        MediaPrefetch.save(data, for: attachment)
    }

    private func load() async {
        failed = false
        guard let url = await model.mediaURL(for: attachment) else {
            failed = true
            return
        }
        localURL = url
        displayURL = url
        if attachment.isImage {
            image = await Self.decodeFile(url, for: attachment)
            noteImageSize(image)
            if image == nil { failed = true }
        }
    }
}


private struct VeilAudioPlayer: View {
    let url: URL
    @State private var player: AVAudioPlayer?
    @State private var playing = false
    @State private var position = 0.0
    @State private var duration = 1.0
    @State private var dragging = false
    @State private var ticker: Task<Void, Never>?
    private var bars: [CGFloat] { VoiceBars.heights(seed: url.lastPathComponent) }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: toggle) {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color(hex: 0x0B0714))
                    .frame(width: 36, height: 36)
                    .background(VeilTheme.violet, in: Circle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 3) {
                VoiceWaveform(bars: bars, progress: duration > 0 ? position / duration : 0) { fraction in
                    seek(fraction)
                }
                .frame(height: 26)
                HStack(spacing: 0) {
                    Text(VeilFormat.duration(milliseconds: Int(position * 1000)))
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(VeilTheme.text.opacity(0.9))
                    Spacer(minLength: 8)
                    Text(VeilFormat.duration(milliseconds: Int(duration * 1000)))
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: 236)
        .background(Color.black.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onAppear(perform: prepare)
        .onDisappear {
            ticker?.cancel()
            ticker = nil
            player?.stop()
        }
    }

    private func prepare() {
        guard player == nil else { return }
        player = try? AVAudioPlayer(contentsOf: url)
        player?.prepareToPlay()
        duration = max(player?.duration ?? 1, 0.1)
    }

    private func toggle() {
        prepare()
        if playing {
            player?.pause()
            playing = false
            ticker?.cancel()
            ticker = nil
        } else {
            if player?.currentTime ?? 0 >= duration - 0.05 { player?.currentTime = 0 }
            player?.play()
            playing = true
            ticker?.cancel()
            ticker = Task { @MainActor in
                // Only the one playing voice note ticks. A timer per visible
                // row was making long voice-heavy threads scroll poorly.
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    guard !dragging, let player else { continue }
                    position = player.currentTime
                    if !player.isPlaying {
                        playing = false
                        break
                    }
                }
            }
        }
    }

    private func seek(_ fraction: Double) {
        prepare()
        let clamped = min(max(fraction, 0), 1)
        position = clamped * duration
        player?.currentTime = position
    }
}

/// Stable pseudo-random bars so a clip always draws the same waveform.
enum VoiceBars {
    static func heights(seed: String, count: Int = 34) -> [CGFloat] {
        var state = UInt64(bitPattern: Int64(seed.hashValue | 1))
        return (0..<count).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let value = Double((state >> 33) & 0x7fff) / 32767.0
            return CGFloat(0.28 + value * 0.72)
        }
    }
}

struct VoiceWaveform: View {
    let bars: [CGFloat]
    let progress: Double
    var onSeek: ((Double) -> Void)? = nil
    @State private var width: CGFloat = 1

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                guard !bars.isEmpty else { return }
                let gap: CGFloat = 2.5
                let barWidth = max(1.5, (size.width - gap * CGFloat(bars.count - 1)) / CGFloat(bars.count))
                for (index, value) in bars.enumerated() {
                    let height = size.height * value
                    let x = CGFloat(index) * (barWidth + gap)
                    let rect = CGRect(x: x, y: (size.height - height) / 2, width: barWidth, height: height)
                    let played = (Double(index) + 0.5) / Double(bars.count) <= progress
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: barWidth / 2),
                        with: .color(played ? VeilTheme.violet : VeilTheme.muted.opacity(0.4))
                    )
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if let onSeek { onSeek(min(max(value.location.x / max(geo.size.width, 1), 0), 1)) }
                    }
            )
        }
    }
}
