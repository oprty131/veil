import SwiftUI
import Foundation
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
    var onRequestDelete: (() -> Void)? = nil
    @State private var gallery: GalleryRequest?

    private var mine: Bool { message.senderId == model.me }
    private var sender: User? { conversation.members.first { $0.id == message.senderId } }
    private var name: String { mine ? "You" : (sender?.displayName ?? "Unknown") }
    private var deleted: Bool { message.deletedAt != nil }
    private var mediaOnly: Bool {
        !message.attachments.isEmpty
            && (message.body.text?.isEmpty ?? true)
            && (message.body.caption?.isEmpty ?? true)
            && message.replyTo == nil
    }

    private var alignment: HorizontalAlignment { mine ? .trailing : .leading }
    /// Media cards have a fixed Discord-like width; leave them enough room on
    /// a phone instead of squeezing the 306 pt card behind a 44 pt spacer.
    private var minSpacer: CGFloat { message.attachments.isEmpty ? 44 : 8 }

    var body: some View {
        if message.type == "call" && !deleted {
            callLog
        } else {
        HStack(alignment: .bottom, spacing: 8) {
            if mine {
                Spacer(minLength: minSpacer)
            } else {
                AvatarView(name: sender?.displayName ?? name, url: sender?.avatarUrl, size: 30)
            }
            VStack(alignment: alignment, spacing: 3) {
                Text(sender?.displayName ?? name)
                    .font(.system(.caption2, design: .rounded, weight: .semibold))
                    .foregroundStyle(mine ? VeilTheme.mint : VeilTheme.violet)
                    .padding(.horizontal, 4)

                if deleted {
                    Text("This message was deleted")
                        .font(.system(.caption, design: .rounded))
                        .italic()
                        .foregroundStyle(VeilTheme.muted.opacity(0.65))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(VeilTheme.elevated.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
                } else {
                    VStack(alignment: alignment, spacing: 6) {
                        if let replyId = message.replyTo {
                            replyQuote(replyId)
                        }
                        content
                    }
                        .padding(.horizontal, mediaOnly ? 0 : 10)
                        .padding(.vertical, mediaOnly ? 0 : 7)
                        .background {
                            if !mediaOnly {
                                if mine {
                                    LinearGradient(colors: [VeilTheme.violet.opacity(0.34), VeilTheme.violet.opacity(0.18)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                                } else {
                                    VeilTheme.elevated.opacity(0.78)
                                }
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: mediaOnly ? 10 : 15, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: mediaOnly ? 10 : 15, style: .continuous)
                            .stroke(mediaOnly ? Color.clear : (mine ? VeilTheme.violet.opacity(0.24) : VeilTheme.border), lineWidth: 1))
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
            if mine {
                AvatarView(name: sender?.displayName ?? name, url: sender?.avatarUrl, size: 30)
            } else {
                Spacer(minLength: minSpacer)
            }
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(VeilTheme.violet.opacity(highlighted ? 0.20 : 0))
        )
        .contentShape(Rectangle())
        .modifier(ReplySwipeModifier(enabled: message.type != "call") {
            model.reply(to: message)
        })
        .contextMenu {
            if !deleted, message.type != "call" {
                Button {
                    model.reply(to: message)
                } label: {
                    Label("Reply", systemImage: "arrowshape.turn.up.left")
                }
            }
            if !deleted, message.type != "call", mine, message.attachments.isEmpty,
               let text = message.body.text, !text.isEmpty {
                Button {
                    model.startEdit(message)
                } label: {
                    Label("Edit message", systemImage: "pencil")
                }
            }
            if !deleted, message.type != "call", let text = message.body.text, !text.isEmpty {
                Button("Copy text") { PlatformPasteboard.copy(text) }
            }
            if !deleted, message.type != "call", mine {
                Button(role: .destructive) {
                    if let onRequestDelete {
                        onRequestDelete()
                    } else {
                        Task { await model.deleteMessage(message) }
                    }
                } label: {
                    Label("Delete message", systemImage: "trash")
                }
            }
        }
        #if os(iOS)
        .fullScreenCover(item: $gallery) { request in
            MediaGallery(attachments: request.attachments,
                         startIndex: request.startIndex,
                         clientId: request.clientId)
                .environmentObject(model)
        }
        #else
        .sheet(item: $gallery) { request in
            MediaGallery(attachments: request.attachments,
                         startIndex: request.startIndex,
                         clientId: request.clientId)
                .environmentObject(model)
                .frame(minWidth: 640, minHeight: 520)
        }
        #endif
        }
    }

    private var callLog: some View {
        let raw = (message.body.text ?? "Call Ended").trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = raw.lowercased()
        let video = lower.contains("video")
        let parts = raw.components(separatedBy: " · ")
        let duration = parts.count > 1 ? parts[1] : nil
        let mode = video ? "Video call" : "Audio call"
        let subtitle: String = {
            if let duration, !duration.isEmpty {
                return "\(duration) — \(VeilFormat.callStamp(message.createdAt))"
            }
            return "\(mode) — \(VeilFormat.callStamp(message.createdAt))"
        }()
        let symbol = video ? "video.fill" : "phone.fill"
        return HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(VeilTheme.text)
                .frame(width: 40, height: 40)
                .background(Color.white.opacity(0.08), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("Call Ended")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(VeilTheme.text)
                Text(subtitle)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
            }
            Spacer(minLength: 10)
            if let peer = conversation.peer(me: model.me) {
                AvatarView(name: peer.displayName, url: peer.avatarUrl, size: 40)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: 360)
        .background(
            LinearGradient(
                colors: [Color.white.opacity(0.06), VeilTheme.elevated.opacity(0.78)],
                startPoint: .leading,
                endPoint: .trailing
            ),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
        .frame(maxWidth: .infinity)
        .padding(.leading, 42)
        .padding(.vertical, 4)
    }

    private var footerStamp: String {
        VeilFormat.clock(message.createdAt)
    }

    @ViewBuilder private func replyQuote(_ id: String) -> some View {
        let target = model.messages[message.conversationId]?.first { $0.id == id }
        let name = target?.senderId == model.me
            ? "You"
            : (conversation.members.first { $0.id == target?.senderId }?.displayName ?? "Message")
        let specific = message.body.replyAttachmentId.flatMap { attachmentId in
            target?.attachments.first { $0.id == attachmentId }
        }
        // A normal message reply to a photo/video should still show that photo
        // in the quote; a file reply shows the filename instead of an icon.
        let quoted = specific
            ?? (message.body.replyAttachmentId == nil
                ? (target?.attachments.first { $0.isImage || $0.isVideo } ?? target?.attachments.first)
                : nil)
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 2)
                .fill(VeilTheme.violet)
                .frame(width: 2, height: 26)
            if let quoted, quoted.isImage || quoted.isVideo {
                AttachmentThumbnail(attachment: quoted, size: 28)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(VeilTheme.violet)
                    .lineLimit(1)
                Text(quoted?.isImage == false && quoted?.isVideo == false
                     ? (quoted?.filename ?? "Attachment")
                     : (target.map(Self.snippet) ?? "Original message"))
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { onJump?(id) }
    }

    private final class AttributedBox {
        let value: AttributedString
        init(_ value: AttributedString) { self.value = value }
    }

    private static let linkDetector = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType.link.rawValue
    )
    private static let linkCache = NSCache<NSString, AttributedBox>()

    /// URLs in message text are blue and underlined, like every chat app.
    /// Detection is cached: rebuilding NSDataDetector results on every SwiftUI
    /// body pass was a major source of iOS scroll jank.
    static func linkified(_ text: String) -> AttributedString {
        let key = text as NSString
        if let hit = linkCache.object(forKey: key) { return hit.value }
        guard let detector = linkDetector else { return AttributedString(text) }
        let source = text as NSString
        var out = AttributedString()
        var cursor = 0
        for match in detector.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            if match.range.location > cursor {
                out += AttributedString(source.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            }
            var piece = AttributedString(source.substring(with: match.range))
            if let url = match.url {
                piece.link = url
                piece.foregroundColor = Color(hex: 0x5AA9FF)
                piece.underlineStyle = .single
            }
            out += piece
            cursor = match.range.location + match.range.length
        }
        if cursor < source.length {
            out += AttributedString(source.substring(from: cursor))
        }
        linkCache.setObject(AttributedBox(out), forKey: key)
        return out
    }

    static func firstLink(_ text: String) -> String? {
        guard let detector = linkDetector else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        return detector.firstMatch(in: text, options: [], range: range)?.url?.absoluteString
    }

    /// Removes the detected URL by its actual range. Replacing the URL string
    /// could miss when NSDataDetector normalises it (adds a trailing slash),
    /// which left the raw URL in the bubble and duplicated the link chip.
    static func removingFirstLink(from text: String) -> String {
        guard let detector = linkDetector else { return text }
        let source = text as NSString
        let range = NSRange(location: 0, length: source.length)
        guard let match = detector.firstMatch(in: text, options: [], range: range) else { return text }
        let stripped = source.replacingCharacters(in: match.range, with: " ")
        return stripped
            .replacingOccurrences(of: "  ", with: " ")
            .replacingOccurrences(of: " \n", with: "\n")
            .replacingOccurrences(of: "\n ", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func snippet(_ message: Message) -> String {
        if let text = message.body.text, !text.isEmpty { return text }
        if let caption = message.body.caption, !caption.isEmpty { return caption }
        if message.attachments.contains(where: { $0.isAudio }) { return "Voice message" }
        if message.attachments.contains(where: { $0.isVideo }) { return "Video" }
        if message.attachments.contains(where: { $0.isImage }) { return "Photo" }
        return message.attachments.first?.filename ?? "Message"
    }

    /// Pictures and clips share a grid; documents and voice notes always stay
    /// as full-width rows. Mixing both in one message (a photo plus a PDF) used
    /// to squash the file card into a 150 pt grid cell.
    @ViewBuilder private var attachmentsSection: some View {
        let visual = message.attachments.filter { $0.isImage || $0.isVideo }
        let files = message.attachments.filter { !$0.isImage && !$0.isVideo }
        if visual.count > 1 {
            MediaGrid(
                attachments: visual,
                clientId: message.clientId,
                onReply: replyToAttachment,
                onOpen: { index in
                    gallery = GalleryRequest(attachments: visual, startIndex: index,
                                             clientId: message.clientId)
                }
            )
        } else {
            ForEach(visual) { attachment in
                replyableAttachment(attachment)
            }
        }
        ForEach(files) { attachment in
            replyableAttachment(attachment)
        }
    }

    private func replyToAttachment(_ attachment: Attachment) {
        model.reply(to: message, attachment: attachment)
    }

    @ViewBuilder private func replyableAttachment(_ attachment: Attachment) -> some View {
        MediaAttachmentView(attachment: attachment, clientId: message.clientId)
            .contextMenu {
                Button {
                    replyToAttachment(attachment)
                } label: {
                    Label("Reply to this \(attachment.isVideo ? "video" : attachment.isImage ? "photo" : "attachment")",
                          systemImage: "arrowshape.turn.up.left")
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

    @ViewBuilder private var content: some View {
        Group {
            switch message.type {
        case "image", "video", "file", "audio":
            VStack(alignment: .leading, spacing: 7) {
                attachmentsSection
                if let caption = message.body.caption, !caption.isEmpty {
                    Text(caption)
                        .font(.system(.body, design: .rounded))
                        .foregroundStyle(VeilTheme.text.opacity(0.94))
                }
            }
        case "call":
            Label(message.body.text ?? "Call", systemImage: "phone.arrow.up.right")
                .font(.system(.caption, design: .rounded, weight: .medium))
                .foregroundStyle(VeilTheme.mint)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(VeilTheme.mint.opacity(0.08), in: Capsule())
        default:
            if let text = message.body.text, !text.isEmpty {
                let link = Self.firstLink(text)
                let display = Self.removingFirstLink(from: text)
                if !display.isEmpty {
                    Text(display)
                        .font(.system(.body, design: .rounded))
                        .foregroundStyle(VeilTheme.text.opacity(0.94))
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let link, let destination = URL(string: link) {
                    Button {
                        #if os(iOS)
                        model.openBrowser(destination)
                        #else
                        PlatformLink.open(destination)
                        #endif
                    } label: {
                        Text(link)
                            .font(.system(.body, design: .rounded))
                            .foregroundStyle(Color(hex: 0x5AA9FF))
                            .underline()
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("message-link")
                }
            } else {
                Text("Empty message")
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
            }
            }
        }
    }
}

/// Swipe-to-reply that can also live on an individual grid cell, so swiping
/// the 2nd/3rd photo replies to that photo instead of the first one.
///
/// The row follows the finger 1:1 (with a little rubber band after the
/// threshold) instead of being spring-animated on every gesture update. The
/// old implicit animation was what made the drag feel sticky and late.
struct ReplySwipeModifier: ViewModifier {
    let enabled: Bool
    let onReply: () -> Void

    @State private var drag: CGFloat = 0
    @State private var armed = false
    /// 1 = horizontal reply swipe, -1 = vertical scroll. Locked per touch.
    @State private var axis: Int?
    private let threshold: CGFloat = 54

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content
                .offset(x: -drag)
                .overlay(alignment: .trailing) {
                    ZStack {
                        Circle()
                            .fill(VeilTheme.violet.opacity(armed ? 0.22 : 0.12))
                            .frame(width: 34, height: 34)
                        Image(systemName: "arrowshape.turn.up.left.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(VeilTheme.violet)
                            .scaleEffect(armed ? 1.08 : 0.86)
                    }
                    .opacity(Double(min(1, max(0, drag - 4) / 38)))
                    .padding(.trailing, 4)
                    .animation(.spring(response: 0.22, dampingFraction: 0.72), value: armed)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            let dx = -value.translation.width
                            let dy = abs(value.translation.height)
                            if axis == nil, abs(dx) + dy > 10 {
                                axis = dx > 0 && dx > dy * 1.25 ? 1 : -1
                            }
                            guard axis == 1 else {
                                if drag != 0 {
                                    drag = 0
                                    armed = false
                                }
                                return
                            }
                            // Rubber-band after the trigger point so the row
                            // still answers the finger without sliding away.
                            let eased = dx < 72 ? dx : 72 + (dx - 72) * 0.24
                            drag = min(eased, 116)
                            if drag >= threshold, !armed {
                                armed = true
                                ReplyHaptics.tap()
                            } else if drag < threshold - 10 {
                                armed = false
                            }
                        }
                        .onEnded { value in
                            let dx = -value.translation.width
                            let projected = -value.predictedEndTranslation.width
                            let shouldReply = axis == 1 && (dx > 48 || projected > 86)
                            axis = nil
                            if shouldReply {
                                if !armed { ReplyHaptics.tap() }
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.7)) {
                                    drag = 66
                                }
                                onReply()
                                ReplyHaptics.tap()
                                Task { @MainActor in
                                    try? await Task.sleep(nanoseconds: 120_000_000)
                                    withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) {
                                        drag = 0
                                        armed = false
                                    }
                                }
                            } else {
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                                    drag = 0
                                    armed = false
                                }
                            }
                        }
                )
        } else {
            content
        }
    }
}

private enum ReplyHaptics {
    static func tap() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }
}

enum PlatformLink {
    static func open(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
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
