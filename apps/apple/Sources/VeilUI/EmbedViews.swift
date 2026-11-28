import SwiftUI
import AVKit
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
                            fill: true
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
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

    var body: some View {
        Group {
            if let info {
                Button {
                    playing = true
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color(hex: 0x0B0714))
                            .frame(width: 34, height: 34)
                            .background(VeilTheme.violet, in: Circle())
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Play video")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(VeilTheme.text)
                            Text(info.title)
                                .font(.system(size: 10, design: .rounded))
                                .foregroundStyle(VeilTheme.muted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                    }
                    .padding(9)
                    .frame(maxWidth: 300, alignment: .leading)
                    .background(VeilTheme.violet.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            } else if loading {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Loading preview…")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                }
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
