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
    var onOpen: ((Int) -> Void)? = nil

    private var totalWidth: CGFloat {
        #if os(macOS)
        360
        #else
        min(316, max(172, UIScreen.main.bounds.width - 116))
        #endif
    }

    private let gap: CGFloat = 3

    private var shouldUseHero: Bool {
        guard attachments.count >= 6, let first = attachments.first,
              let width = first.width, let height = first.height,
              width > 0, height > 0 else { return false }
        return CGFloat(width) >= CGFloat(height) * 1.15
    }

    private var heroAspect: CGFloat {
        guard let first = attachments.first,
              let width = first.width, let height = first.height,
              width > 0, height > 0 else { return 16.0 / 9.0 }
        return min(max(CGFloat(width) / CGFloat(height), 0.9), 2.4)
    }

    var body: some View {
        Group {
            switch attachments.count {
            case 0:
                EmptyView()
            case 1:
                cell(attachments[0], width: totalWidth, height: totalWidth * 0.75, index: 0)
            case 2:
                row(Array(attachments.prefix(2)), columns: 2)
            case 3:
                threeLayout
            case 4:
                VStack(spacing: gap) {
                    row(Array(attachments.prefix(2)), columns: 2)
                    row(Array(attachments.suffix(2)), columns: 2)
                }
            case 5:
                VStack(spacing: gap) {
                    row(Array(attachments.prefix(2)), columns: 2)
                    row(Array(attachments.suffix(3)), columns: 3)
                }
            default:
                let hero = shouldUseHero
                let startIndex = hero ? 1 : 0
                VStack(spacing: gap) {
                    if hero, let first = attachments.first {
                        cell(first, width: totalWidth, height: totalWidth / heroAspect, index: 0)
                    }
                    ForEach(Array(stride(from: startIndex, to: attachments.count, by: 3)), id: \.self) { start in
                        row(Array(attachments[start..<min(start + 3, attachments.count)]), columns: 3)
                    }
                }
            }
        }
        .frame(width: totalWidth, alignment: .leading)
    }

    private var threeLayout: some View {
        let bigWidth = (totalWidth - gap) * 2 / 3
        let smallWidth = totalWidth - gap - bigWidth
        let smallHeight = (bigWidth - gap) / 2
        return HStack(spacing: gap) {
            cell(attachments[0], width: bigWidth, height: bigWidth, index: 0)
            VStack(spacing: gap) {
                cell(attachments[1], width: smallWidth, height: smallHeight, index: 1)
                cell(attachments[2], width: smallWidth, height: smallHeight, index: 2)
            }
        }
    }

    private func row(_ items: [Attachment], columns: Int) -> some View {
        let width = (totalWidth - gap * CGFloat(columns - 1)) / CGFloat(columns)
        return HStack(spacing: gap) {
            ForEach(items) { attachment in
                cell(attachment, width: width, height: width, index: index(of: attachment))
            }
            if items.count < columns {
                ForEach(0..<(columns - items.count), id: \.self) { _ in
                    Color.clear.frame(width: width, height: width)
                }
            }
        }
    }

    private func index(of attachment: Attachment) -> Int {
        attachments.firstIndex(where: { $0.id == attachment.id }) ?? 0
    }

    @ViewBuilder
    private func cell(_ attachment: Attachment, width: CGFloat, height: CGFloat, index: Int) -> some View {
        MediaAttachmentView(
            attachment: attachment,
            sizeOverride: CGSize(width: width, height: height),
            fill: true,
            clientId: clientId,
            onOpen: onOpen.map { callback in { callback(index) } }
        )
        .frame(width: width, height: height)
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
            if !attachment.isAudio,
               let url = URL(string: attachment.url),
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                Button {
                    model.openBrowser(url)
                } label: {
                    Label("Open in browser", systemImage: "safari")
                }
                ShareLink(item: url) {
                    Label("Download / share", systemImage: "square.and.arrow.down")
                }
            }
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
