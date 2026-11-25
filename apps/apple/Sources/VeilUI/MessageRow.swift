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
        HStack(alignment: .top, spacing: 11) {
            AvatarView(name: name, url: sender?.avatarUrl, size: 34)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(name)
                        .font(.system(.caption, design: .rounded, weight: .semibold))
                        .foregroundStyle(mine ? VeilTheme.violet : VeilTheme.text)
                    Text(VeilFormat.clock(message.createdAt))
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(VeilTheme.muted.opacity(0.75))
                    if message.editedAt != nil {
                        Text("edited")
                            .font(.system(size: 8, design: .rounded))
                            .foregroundStyle(VeilTheme.muted.opacity(0.6))
                    }
                    if message.archived == true {
                        Image(systemName: "archivebox")
                            .font(.system(size: 8))
                            .foregroundStyle(VeilTheme.muted.opacity(0.55))
                            .veilHelp("Archived to Telegram")
                    }
                }

                if deleted {
                    Text("This message was deleted")
                        .font(.system(.caption, design: .rounded))
                        .italic()
                        .foregroundStyle(VeilTheme.muted.opacity(0.65))
                } else {
                    content
                }
            }
            Spacer(minLength: 10)
        }
        .padding(.vertical, 5)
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
