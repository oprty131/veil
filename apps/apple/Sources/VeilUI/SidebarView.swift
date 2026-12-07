import SwiftUI
import VeilCore

struct SidebarView: View {
    @EnvironmentObject private var model: AppModel
    let onSearch: () -> Void
    let onSettings: () -> Void
    @State private var query = ""

    private var filtered: [Conversation] {
        guard !query.isEmpty else { return model.conversations }
        return model.conversations.filter {
            $0.displayTitle(me: model.me).localizedCaseInsensitiveContains(query)
                || ($0.peer(me: model.me)?.username.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            search
            Divider().overlay(VeilTheme.border)
            conversationList
            Divider().overlay(VeilTheme.border)
            footer
        }
        .background(
            ZStack {
                VeilTheme.panel.opacity(0.82)
                LinearGradient(colors: [VeilTheme.violet.opacity(0.045), .clear],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        )
        .task(id: model.conversations.count) {
            var urls = model.conversations.compactMap { $0.avatarUrl }
            urls.append(contentsOf: model.conversations.flatMap { $0.members.compactMap { $0.avatarUrl } })
            if let mine = model.currentUser?.avatarUrl { urls.append(mine) }
            MediaPrefetch.prefetchAvatars(urls)
        }
    }

    private var header: some View {
        HStack(spacing: 11) {
            VeilLogo(size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text("VEIL")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .tracking(2.2)
                    .foregroundStyle(VeilTheme.text)
                Text("PRIVATE MESSAGES")
                    .font(.system(size: 8, weight: .semibold, design: .rounded))
                    .tracking(1.25)
                    .foregroundStyle(VeilTheme.muted)
            }
            Spacer()
            if model.activeCall != nil {
                Button { Task { await model.endCall() } } label: {
                    Image(systemName: "phone.down.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(VeilTheme.danger, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("End call")
                .accessibilityIdentifier("sidebar-end-call")
                .transition(.scale.combined(with: .opacity))
            }
            Button(action: onSearch) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(VeilTheme.muted)
                    .frame(width: 30, height: 30)
                    .background(VeilTheme.elevated.opacity(0.8), in: Circle())
            }
            .buttonStyle(.plain)
            .veilHelp("New message")
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(VeilTheme.muted)
            TextField("Search conversations", text: $query)
                .textFieldStyle(.plain)
                .font(.system(.caption, design: .rounded))
                .foregroundStyle(VeilTheme.text)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(VeilTheme.muted.opacity(0.7))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(Color.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(VeilTheme.border, lineWidth: 1))
        .padding(.horizontal, 14)
        .padding(.bottom, 11)
    }

    private var conversationList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("DIRECT MESSAGES")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .tracking(1.3)
                        .foregroundStyle(VeilTheme.muted)
                    Spacer()
                    Text("\(model.conversations.count)")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(VeilTheme.muted.opacity(0.75))
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 4)

                if filtered.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "bubble.left")
                            .font(.system(size: 18, weight: .light))
                            .foregroundStyle(VeilTheme.muted)
                        Text(query.isEmpty ? "No conversations yet" : "Nothing matches")
                            .font(.system(.caption, design: .rounded))
                            .foregroundStyle(VeilTheme.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 28)
                } else {
                    ForEach(filtered) { conversation in
                        ConversationRow(
                            conversation: conversation,
                            selected: model.selectedId == conversation.id,
                            me: model.me,
                            online: conversation.peer(me: model.me).map { model.onlineUserIds.contains($0.id) } ?? false
                        ) {
                            Task { await model.select(conversation) }
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 10)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            AvatarView(name: model.currentUser?.displayName ?? "You",
                       url: model.currentUser?.avatarUrl,
                       size: 34, online: model.realtimeConnected)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.currentUser?.displayName ?? "Signed in")
                    .font(.system(.caption, design: .rounded, weight: .semibold))
                    .foregroundStyle(VeilTheme.text)
                    .lineLimit(1)
                Text(model.realtimeConnected ? "Connected" : "Reconnecting")
                    .font(.system(size: 9, design: .rounded))
                    .foregroundStyle(model.realtimeConnected ? VeilTheme.mint : VeilTheme.muted)
            }
            Spacer()
            Button(action: onSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(VeilTheme.muted)
                    .frame(width: 30, height: 30)
                    .background(VeilTheme.elevated.opacity(0.7), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings-button")
            .veilHelp("Settings")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

private struct ConversationRow: View {
    let conversation: Conversation
    let selected: Bool
    let me: String?
    let online: Bool
    let action: () -> Void
    @State private var hovered = false

    private var title: String { conversation.displayTitle(me: me) }
    private var peer: User? { conversation.peer(me: me) }
    private var preview: String {
        let base = VeilFormat.preview(conversation.lastMessage)
        if conversation.lastMessage?.senderId == me { return "You: " + base }
        return base
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                AvatarView(name: title, url: peer?.avatarUrl, size: 39, online: online)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(.subheadline, design: .rounded, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? VeilTheme.text : VeilTheme.text.opacity(0.92))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let message = conversation.lastMessage {
                            Text(VeilFormat.shortStamp(message.createdAt))
                                .font(.system(size: 9, design: .rounded))
                                .foregroundStyle(VeilTheme.muted.opacity(0.8))
                        }
                    }
                    HStack(spacing: 6) {
                        Text(preview)
                            .font(.system(.caption, design: .rounded))
                            .foregroundStyle(conversation.unreadCount > 0 ? VeilTheme.text.opacity(0.8) : VeilTheme.muted)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if conversation.unreadCount > 0 {
                            Text(conversation.unreadCount > 99 ? "99+" : "\(conversation.unreadCount)")
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .foregroundStyle(Color(hex: 0x100A1C))
                                .padding(.horizontal, 6)
                                .frame(minWidth: 18, minHeight: 18)
                                .background(VeilTheme.violet, in: Capsule())
                        }
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? VeilTheme.violet.opacity(0.14) : (hovered ? Color.white.opacity(0.035) : .clear))
            )
            .overlay(alignment: .leading) {
                if selected {
                    Capsule().fill(VeilTheme.violet)
                        .frame(width: 2.5, height: 20)
                        .padding(.leading, 1)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("conversation-\(conversation.id)")
        .onHover { hovered = $0 }
    }
}
