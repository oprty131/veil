import SwiftUI
import AVKit
import VeilCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct MediaAttachmentView: View {
    @EnvironmentObject private var model: AppModel
    let attachment: Attachment
    @State private var localURL: URL?
    @State private var player: AVPlayer?
    @State private var failed = false

    var body: some View {
        Group {
            if failed {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                    Text("Could not load \(attachment.filename)")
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
            // Video should start immediately over HTTP range requests instead of
            // waiting for the Rust core to download the whole file first. The
            // signed URL is public and short-lived; images/files keep the local
            // cache path below.
            if attachment.isVideo, let remote = remotePlaybackURL {
                failed = false
                localURL = remote
                player = AVPlayer(url: remote)
            } else {
                await load()
            }
        }
        .onDisappear { player?.pause() }
    }

    @ViewBuilder private func media(at url: URL) -> some View {
        if attachment.isImage {
            #if os(macOS)
            if let image = NSImage(contentsOf: url) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 420, maxHeight: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(VeilTheme.border))
            }
            #else
            if let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 420, maxHeight: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(VeilTheme.border))
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "photo.badge.exclamationmark")
                    Text("This image could not be decoded")
                }
                .font(.system(.caption, design: .rounded))
                .foregroundStyle(VeilTheme.danger)
                .padding(10)
                .background(VeilTheme.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
            }
            #endif
        } else if attachment.isVideo {
            VStack(alignment: .leading, spacing: 6) {
                VideoPlayer(player: player)
                    .frame(maxWidth: 420, minHeight: 180, maxHeight: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(VeilTheme.border))
                    .onAppear {
                        if player == nil { player = AVPlayer(url: url) }
                    }
                Text(attachment.filename)
                    .font(.system(size: 9, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        } else {
            fileCard(at: url)
        }
    }

    private func fileCard(at url: URL) -> some View {
        HStack(spacing: 10) {
            Image(systemName: attachment.isAudio ? "waveform" : "doc.fill")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(VeilTheme.violet)
                .frame(width: 34, height: 34)
                .background(VeilTheme.violet.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(attachment.filename)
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

    private func load() async {
        failed = false
        guard let url = await model.mediaURL(for: attachment) else {
            failed = true
            return
        }
        localURL = url
        if attachment.isVideo { player = AVPlayer(url: url) }
    }
}
