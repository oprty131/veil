import SwiftUI
import AVKit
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
    @State private var localURL: URL?
    @State private var image: MediaImage?
    @State private var displayURL: URL?
    @State private var showViewer = false
    @State private var failed = false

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
            if attachment.isVideo, let remote = remotePlaybackURL {
                // Video starts immediately over HTTP range requests instead of
                // waiting for the Rust core to download the whole file first.
                localURL = remote
                displayURL = remote
            } else if attachment.isImage, let remote = remotePlaybackURL {
                await loadRemoteImage(remote)
            } else {
                await load()
            }
        }
        .veilImageCover(isPresented: $showViewer) {
            viewer
        }
    }

    @ViewBuilder private var viewer: some View {
        if let image, let url = displayURL ?? localURL {
            ImageLightbox(filename: attachment.filename, imageURL: url, image: image)
        }
    }

    @ViewBuilder private func media(at url: URL) -> some View {
        if attachment.isImage {
            if let image {
                imageView(image)
                    .frame(maxWidth: 420, maxHeight: 420)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .onTapGesture { showViewer = true }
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
                VeilVideoPlayer(url: url, mime: attachment.mime)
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
                .frame(width: 220, height: 150)
            ProgressView().tint(VeilTheme.violet)
        }
    }

    @ViewBuilder private func imageView(_ image: MediaImage) -> some View {
        #if os(macOS)
        Image(nsImage: image)
            .resizable()
            .scaledToFit()
        #else
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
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
            ShareLink(item: url) {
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
                      let decoded = MediaImage(data: data) else { throw URLError(.cannotDecodeContentData) }
                image = decoded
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
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let dir = caches.appendingPathComponent("VeilImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeName = attachment.filename.replacingOccurrences(of: "/", with: "-")
        let target = dir.appendingPathComponent(attachment.id + "-" + safeName)
        do {
            try data.write(to: target, options: .atomic)
            return target
        } catch {
            return nil
        }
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
            #if os(macOS)
            image = NSImage(contentsOf: url)
            #else
            image = UIImage(contentsOfFile: url.path)
            #endif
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
    private let timer = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 9) {
                Button {
                    if player == nil {
                        player = try? AVAudioPlayer(contentsOf: url)
                        player?.prepareToPlay()
                        duration = max(player?.duration ?? 1, 0.1)
                    }
                    if playing { player?.pause() } else { player?.play() }
                    playing.toggle()
                } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(VeilTheme.violet)
                        .frame(width: 30, height: 30)
                        .background(VeilTheme.violet.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)
                Image(systemName: "waveform")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(VeilTheme.violet)
                Text("Voice message")
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(VeilTheme.text)
                Spacer()
                Text(String(format: "%d:%02d", Int(position) / 60, Int(position) % 60))
                    .font(.system(size: 9, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
            }
            Slider(value: $position, in: 0...max(duration, 0.1)) { editing in
                if !editing {
                    player?.currentTime = position
                    if playing { player?.play() }
                }
            }
            .tint(VeilTheme.violet)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(VeilTheme.elevated.opacity(0.55), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onAppear {
            player = try? AVAudioPlayer(contentsOf: url)
            player?.prepareToPlay()
            duration = max(player?.duration ?? 1, 0.1)
        }
        .onReceive(timer) { _ in
            if let player { position = player.currentTime }
        }
        .onDisappear { player?.stop() }
    }
}
