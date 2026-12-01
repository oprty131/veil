import SwiftUI
import VeilCore

/// In-conversation search with Discord-style filters.
struct ConversationSearchView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let conversation: Conversation

    enum KindFilter: String, CaseIterable {
        case all = "All"
        case photos = "Photos"
        case videos = "Videos"
        case files = "Files"
        case voice = "Voice"
    }

    enum TimeFilter: String, CaseIterable {
        case all = "All time"
        case today = "Today"
        case week = "7 days"
        case month = "30 days"
    }

    @State private var query = ""
    @State private var kind: KindFilter = .all
    @State private var time: TimeFilter = .all

    private var messages: [Message] {
        (model.messages[conversation.id] ?? []).reversed()
    }

    private var results: [Message] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let now = Date()
        return messages.filter { message in
            guard !message.isDeletedForSearch else { return false }
            if let days = time.days, let date = VeilFormat.date(message.createdAt),
               now.timeIntervalSince(date) > Double(days) * 86_400 {
                return false
            }
            switch kind {
            case .all:
                break
            case .photos:
                guard message.attachments.contains(where: { $0.isImage }) else { return false }
            case .videos:
                guard message.attachments.contains(where: { $0.isVideo }) else { return false }
            case .files:
                guard message.attachments.contains(where: { !$0.isImage && !$0.isVideo && !$0.isAudio }) else { return false }
            case .voice:
                guard message.attachments.contains(where: { $0.isAudio }) else { return false }
            }
            guard !needle.isEmpty else { return true }
            let haystack = [
                message.body.text ?? "",
                message.body.caption ?? "",
                message.attachments.map(\.filename).joined(separator: " "),
            ].joined(separator: " ").lowercased()
            return haystack.contains(needle)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Search")
                    .font(.system(.title3, design: .rounded, weight: .semibold))
                    .foregroundStyle(VeilTheme.text)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(VeilTheme.muted)
                        .frame(width: 28, height: 28)
                        .background(VeilTheme.elevated, in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(18)
            Divider().overlay(VeilTheme.border)

            VStack(spacing: 10) {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(VeilTheme.muted)
                    TextField("Search messages, files, captions…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(.body, design: .rounded))
                        .foregroundStyle(VeilTheme.text)
                        .autocorrectionDisabled()
                }
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(VeilTheme.elevated.opacity(0.8), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(VeilTheme.border))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(KindFilter.allCases, id: \.self) { item in
                            chip(item.rawValue, selected: kind == item) { kind = item }
                        }
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(TimeFilter.allCases, id: \.self) { item in
                            chip(item.rawValue, selected: time == item) { time = item }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            if results.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(VeilTheme.violet)
                    Text(query.isEmpty ? "No matching messages" : "No results for “\(query)”")
                        .font(.system(.subheadline, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(results) { message in
                            Button {
                                model.jumpRequest = message.id
                                dismiss()
                            } label: {
                                resultRow(message)
                            }
                            .buttonStyle(.plain)
                            Divider().overlay(VeilTheme.border).padding(.leading, 16)
                        }
                    }
                }
            }
        }
        .background(VeilTheme.panel)
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(selected ? Color(hex: 0x0B0714) : VeilTheme.muted)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(selected ? VeilTheme.violet : VeilTheme.elevated, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func resultRow(_ message: Message) -> some View {
        let sender = conversation.members.first { $0.id == message.senderId }
        let media = message.attachments.first { $0.isImage || $0.isVideo }
        return HStack(spacing: 11) {
            if let media {
                AttachmentThumbnail(attachment: media, size: 42)
            } else {
                AvatarView(name: sender?.displayName ?? "Message",
                           url: sender?.avatarUrl, size: 42)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(sender?.displayName ?? (message.senderId == model.me ? "You" : "Message"))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(VeilTheme.violet)
                    Text(VeilFormat.shortStamp(message.createdAt))
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                }
                Text(preview(message))
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(VeilTheme.text.opacity(0.9))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func preview(_ message: Message) -> String {
        if let text = message.body.text, !text.isEmpty { return text }
        if let caption = message.body.caption, !caption.isEmpty { return caption }
        if let audio = message.attachments.first(where: { $0.isAudio }) { return audio.filename }
        if let file = message.attachments.first(where: { !$0.isImage && !$0.isVideo }) { return file.filename }
        if message.attachments.contains(where: { $0.isVideo }) { return "Video" }
        if message.attachments.contains(where: { $0.isImage }) { return "Photo" }
        return "Message"
    }
}

private extension Message {
    var isDeletedForSearch: Bool { deletedAt != nil }
}

private extension ConversationSearchView.TimeFilter {
    var days: Int? {
        switch self {
        case .all: return nil
        case .today: return 1
        case .week: return 7
        case .month: return 30
        }
    }
}
