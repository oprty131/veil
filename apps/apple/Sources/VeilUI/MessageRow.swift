import SwiftUI
import VeilCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct MessageRow: View {
    @EnvironmentObject private var model: AppModel
    let message: Message
    let conversation: Conversation

    private var mine: Bool { message.senderId == model.me }
    private var sender: User? { conversation.members.first { $0.id == message.senderId } }
    private var name: String { mine ? "You" : (sender?.displayName ?? "Unknown") }
    private var deleted: Bool { message.deletedAt != nil }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if !mine {
                AvatarView(name: name, url: sender?.avatarUrl, size: 30)
            }
            VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                if !mine {
                    Text(name)
                        .font(.system(.caption2, design: .rounded, weight: .semibold))
                        .foregroundStyle(VeilTheme.violet)
                        .padding(.horizontal, 4)
                }

                if deleted {
                    Text("This message was deleted")
                        .font(.system(.caption, design: .rounded))
                        .italic()
                        .foregroundStyle(VeilTheme.muted.opacity(0.65))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(VeilTheme.elevated.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
                } else {
                    content
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background {
                            if mine {
                                LinearGradient(colors: [VeilTheme.violet.opacity(0.30), VeilTheme.violet.opacity(0.16)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing)
                            } else {
                                VeilTheme.elevated.opacity(0.78)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .stroke(mine ? VeilTheme.violet.opacity(0.20) : VeilTheme.border, lineWidth: 1))
                        .frame(maxWidth: 560, alignment: mine ? .trailing : .leading)
                }

                HStack(spacing: 5) {
                    Text(VeilFormat.clock(message.createdAt))
                        .font(.system(size: 8, design: .rounded))
                        .foregroundStyle(VeilTheme.muted.opacity(0.65))
                    if message.editedAt != nil {
                        Text("edited")
                            .font(.system(size: 8, design: .rounded))
                            .foregroundStyle(VeilTheme.muted.opacity(0.55))
                    }
                    if message.archived == true {
                        Image(systemName: "archivebox")
                            .font(.system(size: 8))
                            .foregroundStyle(VeilTheme.muted.opacity(0.5))
                            .veilHelp("Archived to Telegram")
                    }
                }
                .padding(.horizontal, 4)
            }
            .frame(maxWidth: 580, alignment: mine ? .trailing : .leading)
            if mine {
                AvatarView(name: name, url: sender?.avatarUrl, size: 30)
            }
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .contextMenu {
            if !deleted, let text = message.body.text, !text.isEmpty {
                Button("Copy text") { PlatformPasteboard.copy(text) }
            }
            if !deleted, mine {
                Button(role: .destructive) {
                    Task { await model.deleteMessage(message) }
                } label: {
                    Label("Delete message", systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch message.type {
        case "image", "video":
            VStack(alignment: .leading, spacing: 7) {
                ForEach(message.attachments) { attachment in
                    MediaAttachmentView(attachment: attachment)
                }
                if let caption = message.body.caption, !caption.isEmpty {
                    Text(caption)
                        .font(.system(.body, design: .rounded))
                        .foregroundStyle(VeilTheme.text.opacity(0.94))
                        .textSelection(.enabled)
                }
            }
        case "file", "audio":
            VStack(alignment: .leading, spacing: 6) {
                ForEach(message.attachments) { attachment in
                    MediaAttachmentView(attachment: attachment)
                }
                if let caption = message.body.caption, !caption.isEmpty {
                    Text(caption)
                        .font(.system(.body, design: .rounded))
                        .foregroundStyle(VeilTheme.text.opacity(0.94))
                        .textSelection(.enabled)
                }
            }
        case "call":
            Label("Call", systemImage: "phone.arrow.up.right")
                .font(.system(.caption, design: .rounded, weight: .medium))
                .foregroundStyle(VeilTheme.mint)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(VeilTheme.mint.opacity(0.08), in: Capsule())
        default:
            if let text = message.body.text, !text.isEmpty {
                Text(text)
                    .font(.system(.body, design: .rounded))
                    .foregroundStyle(VeilTheme.text.opacity(0.94))
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Empty message")
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
            }
        }
    }
}

enum PlatformPasteboard {
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}
