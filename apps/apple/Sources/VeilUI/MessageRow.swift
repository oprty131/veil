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
    var highlighted: Bool = false
    var onJump: ((String) -> Void)? = nil

    private var mine: Bool { message.senderId == model.me }
    private var sender: User? { conversation.members.first { $0.id == message.senderId } }
    private var name: String { mine ? "You" : (sender?.displayName ?? "Unknown") }
    private var deleted: Bool { message.deletedAt != nil }
    private var mediaOnly: Bool {
        !message.attachments.isEmpty
            && (message.body.text?.isEmpty ?? true)
            && (message.body.caption?.isEmpty ?? true)
    }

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
                    VStack(alignment: .leading, spacing: 6) {
                        if let replyId = message.replyTo {
                            replyQuote(replyId)
                        }
                        content
                        uploadStatus
                    }
                        .padding(.horizontal, mediaOnly ? 0 : 10)
                        .padding(.vertical, mediaOnly ? 0 : 7)
                        .background {
                            if !mediaOnly {
                                if mine {
                                    LinearGradient(colors: [VeilTheme.violet.opacity(0.30), VeilTheme.violet.opacity(0.16)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                                } else {
                                    VeilTheme.elevated.opacity(0.78)
                                }
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: mediaOnly ? 10 : 15, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: mediaOnly ? 10 : 15, style: .continuous)
                            .stroke(mediaOnly ? Color.clear : (mine ? VeilTheme.violet.opacity(0.20) : VeilTheme.border), lineWidth: 1))
                }

                HStack(spacing: 5) {
                    Text(footerStamp)
                        .font(.system(size: 8, design: .rounded))
                        .foregroundStyle(VeilTheme.muted.opacity(0.65))
                    if message.editedAt != nil {
                        Text("edited")
                            .font(.system(size: 8, design: .rounded))
                            .foregroundStyle(VeilTheme.muted.opacity(0.55))
                    }
                }
                .padding(.horizontal, 4)
            }
            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(VeilTheme.violet.opacity(highlighted ? 0.20 : 0))
        )
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 24).onEnded { value in
                if value.translation.width > 60, abs(value.translation.height) < 44 {
                    model.reply(to: message)
                }
            }
        )
        .contextMenu {
            if !deleted {
                Button {
                    model.reply(to: message)
                } label: {
                    Label("Reply", systemImage: "arrowshape.turn.up.left")
                }
            }
            if !deleted, mine, message.attachments.isEmpty, let text = message.body.text, !text.isEmpty {
                Button {
                    model.startEdit(message)
                } label: {
                    Label("Edit message", systemImage: "pencil")
                }
            }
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

    private var footerStamp: String {
        if message.id.hasPrefix("local-"), message.clientId.flatMap({ model.uploads[$0] }) == nil {
            return "Sending…"
        }
        return VeilFormat.clock(message.createdAt)
    }

    @ViewBuilder private var uploadStatus: some View {
        if let clientId = message.clientId, let upload = model.uploads[clientId] {
            HStack(spacing: 6) {
                if let failed = upload.failed {
                    Text("Upload failed · tap to retry")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(VeilTheme.danger)
                        .contentShape(Rectangle())
                        .onTapGesture { model.retryUpload(clientId) }
                    Spacer(minLength: 6)
                } else {
                    ProgressView(value: Double(upload.completed), total: Double(max(upload.total, 1)))
                        .progressViewStyle(.circular)
                        .controlSize(.mini)
                        .tint(VeilTheme.violet)
                    Text("Uploading \(upload.completed)/\(upload.total)")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                    Spacer(minLength: 6)
                }
                Button {
                    model.cancelUpload(clientId)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(VeilTheme.muted)
                        .frame(width: 22, height: 22)
                        .background(VeilTheme.elevated.opacity(0.9), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel upload")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    @ViewBuilder private func replyQuote(_ id: String) -> some View {
        let target = model.messages[message.conversationId]?.first { $0.id == id }
        let name = target?.senderId == model.me
            ? "You"
            : (conversation.members.first { $0.id == target?.senderId }?.displayName ?? "Message")
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 2)
                .fill(VeilTheme.violet)
                .frame(width: 2, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(VeilTheme.violet)
                    .lineLimit(1)
                Text(target.map(Self.snippet) ?? "Original message")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { onJump?(id) }
    }

    static func firstLink(_ text: String) -> String? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        return detector.firstMatch(in: text, options: [], range: range)?.url?.absoluteString
    }

    private static func snippet(_ message: Message) -> String {
        if let text = message.body.text, !text.isEmpty { return text }
        if let caption = message.body.caption, !caption.isEmpty { return caption }
        if message.attachments.contains(where: { $0.isAudio }) { return "Voice message" }
        if message.attachments.contains(where: { $0.isVideo }) { return "Video" }
        if message.attachments.contains(where: { $0.isImage }) { return "Photo" }
        return message.attachments.first?.filename ?? "Message"
    }

    @ViewBuilder private var content: some View {
        switch message.type {
        case "image", "video":
            VStack(alignment: .leading, spacing: 7) {
                if message.attachments.count > 1 {
                    MediaGrid(attachments: message.attachments)
                } else {
                    ForEach(message.attachments) { attachment in
                        MediaAttachmentView(attachment: attachment)
                    }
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
                if message.attachments.count > 1 {
                    MediaGrid(attachments: message.attachments)
                } else {
                    ForEach(message.attachments) { attachment in
                        MediaAttachmentView(attachment: attachment)
                    }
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
                if let link = Self.firstLink(text) {
                    EmbedCard(url: link)
                }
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
