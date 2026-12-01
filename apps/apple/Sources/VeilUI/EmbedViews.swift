import SwiftUI
import AVKit
import AVFoundation
import VeilCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Side-by-side attachment grid, the way chat apps show a multi-photo message.
struct MediaGrid: View {
    @EnvironmentObject private var model: AppModel
    let attachments: [Attachment]
    var clientId: String? = nil
    var onReply: ((Attachment) -> Void)? = nil

    private var columns: Int { attachments.count == 3 ? 3 : 2 }
    private var cell: CGFloat { columns == 3 ? 96 : 150 }

    var body: some View {
        VStack(spacing: 3) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 3) {
                    ForEach(row) { attachment in
                        MediaAttachmentView(
                            attachment: attachment,
                            sizeOverride: CGSize(width: cell, height: cell),
                            fill: true,
                            clientId: clientId
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .contextMenu {
                            if let onReply, attachment.isImage || attachment.isVideo {
                                Button {
                                    onReply(attachment)
                                } label: {
                                    Label("Reply to this \(attachment.isVideo ? "video" : "photo")",
                                          systemImage: "arrowshape.turn.up.left")
                                }
                            }
                            if let url = URL(string: attachment.url),
                               let scheme = url.scheme?.lowercased(),
                               scheme == "http" || scheme == "https" {
                                Button {
                                    model.openBrowser(url)
                                } label: {
                                    Label("Open in browser", systemImage: "safari")
                                }
                            }
                        }
                    }
                    if row.count < columns {
                        Color.clear.frame(width: cell * CGFloat(columns - row.count) + 3 * CGFloat(columns - row.count - 1), height: cell)
                    }
                }
            }
        }
    }

    private var rows: [[Attachment]] {
        stride(from: 0, to: attachments.count, by: columns).map {
            Array(attachments[$0..<min($0 + columns, attachments.count)])
        }
    }
}

/// A link that cobalt can turn into a playable file (TikTok, X, Instagram…).
struct EmbedCard: View {
    @EnvironmentObject private var model: AppModel
    let url: String

    @State private var info: EmbedInfo?
    @State private var loading = true
    @State private var playing = false
    @State private var poster: CGImage?
    @State private var aspect: CGFloat = 16.0 / 9.0
    private var cardWidth: CGFloat {
        let ratio = min(max(aspect, 0.5), 2.2)
        let height = 300 / ratio
        return height > 400 ? 400 * ratio : 300
    }
    private var cardHeight: CGFloat {
        let ratio = min(max(aspect, 0.5), 2.2)
        return min(300 / ratio, 400)
    }

    var body: some View {
        Group {
            if let info {
                Button {
                    playing = true
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.black.opacity(0.22))
                        if let poster {
                            Image(decorative: poster, scale: 1)
                                .resizable()
                                .scaledToFill()
                        }
                        Image(systemName: "play.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 46, height: 46)
                            .background(.black.opacity(0.5), in: Circle())
                    }
                    .frame(width: cardWidth, height: cardHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .task(id: info.url) {
                    if let media = URL(string: info.url) {
                        let asset = AVURLAsset(url: media)
                        let generator = AVAssetImageGenerator(asset: asset)
                        generator.appliesPreferredTrackTransform = true
                        var seconds = 1.0
                        if let duration = try? await asset.load(.duration) {
                            let total = CMTimeGetSeconds(duration)
                            if total.isFinite, total > 1 { seconds = min(total * 0.25, 5) }
                        }
                        if let image = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image {
                            poster = image
                            if image.width > 0, image.height > 0 {
                                aspect = CGFloat(image.width) / CGFloat(image.height)
                            }
                        }
                    }
                }
            } else if loading {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Loading preview…")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                }
            } else if let destination = URL(string: url) {
                // No separate "Open link" button: the URL chip is the link.
                Button {
                    #if os(iOS)
                    model.openBrowser(destination)
                    #else
                    PlatformLink.open(destination)
                    #endif
                } label: {
                    Text(URLComponents(url: destination, resolvingAgainstBaseURL: false)?.host ?? url)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(VeilTheme.violet)
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(VeilTheme.elevated.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .task(id: url) {
            info = await model.resolveEmbed(url)
            loading = false
        }
        .sheet(isPresented: $playing) {
            if let info, let media = URL(string: info.url) {
                RemoteVideoSheet(url: media)
            }
        }
    }
}

private struct RemoteVideoSheet: View {
    let url: URL
    @State private var player = AVPlayer()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            VideoPlayer(player: player)
                .ignoresSafeArea()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(.black.opacity(0.55), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(14)
        }
        .onAppear {
            player.replaceCurrentItem(with: AVPlayerItem(url: url))
            player.play()
        }
        .onDisappear { player.pause() }
    }
}
