import SwiftUI
import VeilCore

struct ConversationView: View {
    @EnvironmentObject private var model: AppModel
    let conversation: Conversation

    private var peer: User? { conversation.peer(me: model.me) }
    private var peerOnline: Bool { peer.map { model.onlineUserIds.contains($0.id) } ?? false }
    private var title: String { conversation.displayTitle(me: model.me) }
    private var messages: [Message] { model.messages[conversation.id] ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(VeilTheme.border)
            messageList
        }
        .background(VeilTheme.background.opacity(0.28))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ComposerView(conversation: conversation)
                .environmentObject(model)
        }
    }

    private var header: some View {
        HStack(spacing: 11) {
            #if os(iOS)
            Button { model.closeConversation() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(VeilTheme.muted)
                    .frame(width: 30, height: 30)
                    .background(VeilTheme.elevated.opacity(0.65), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to conversations")
            #endif
            AvatarView(name: title, url: peer?.avatarUrl, size: 38, online: peerOnline)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(.headline, design: .rounded, weight: .semibold))
                    .foregroundStyle(VeilTheme.text)
                HStack(spacing: 5) {
                    if model.peerTyping.contains(conversation.id) {
                        Text("typing")
                            .foregroundStyle(VeilTheme.violet)
                    } else if let username = peer?.username {
                        Text("@\(username)")
                            .foregroundStyle(VeilTheme.muted)
                    }
                    if conversation.unreadCount > 0 {
                        Text("· \(conversation.unreadCount) unread")
                            .foregroundStyle(VeilTheme.muted)
                    }
                }
                .font(.system(size: 10, design: .rounded))
            }
            Spacer()
            Button { Task { await model.startCall(mode: "audio") } } label: {
                Image(systemName: "phone")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(VeilTheme.mint)
                    .frame(width: 30, height: 30)
                    .background(VeilTheme.elevated.opacity(0.65), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.callStatus != "idle")
            .help("Voice call")
            Button { Task { await model.startCall(mode: "video") } } label: {
                Image(systemName: "video")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(VeilTheme.muted)
                    .frame(width: 30, height: 30)
                    .background(VeilTheme.elevated.opacity(0.65), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.callStatus != "idle")
            .help("Video call")
            HStack(spacing: 8) {
                Circle()
                    .fill(peerOnline ? VeilTheme.mint : VeilTheme.muted.opacity(0.5))
                    .frame(width: 6, height: 6)
                    .shadow(color: peerOnline ? VeilTheme.mint.opacity(0.7) : .clear, radius: 4)
                Text(peerOnline ? "ONLINE" : (model.realtimeConnected ? "OFFLINE" : "CONNECTING"))
                    .font(.system(size: 8, weight: .semibold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(peerOnline ? VeilTheme.mint : VeilTheme.muted)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(VeilTheme.elevated.opacity(0.6), in: Capsule())
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial.opacity(0.55))
    }

    @State private var highlighted: String?

    private func jump(to id: String, proxy: ScrollViewProxy) {
        withAnimation(.easeInOut(duration: 0.35)) {
            proxy.scrollTo(id, anchor: .center)
        }
        highlighted = id
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if highlighted == id { highlighted = nil }
        }
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if model.hasMore[conversation.id] == true {
                        Button {
                            Task { await model.loadOlder(conversation.id) }
                        } label: {
                            HStack(spacing: 7) {
                                if model.loadingConversation == conversation.id {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.up.circle")
                                }
                                Text("Load earlier messages")
                            }
                            .font(.system(.caption, design: .rounded, weight: .medium))
                            .foregroundStyle(VeilTheme.muted)
                            .padding(.vertical, 13)
                        }
                        .buttonStyle(.plain)
                    }

                    ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                        if index == 0 || !sameDay(messages[index - 1], message) {
                            DayDivider(iso: message.createdAt)
                        }
                        MessageRow(
                            message: message,
                            conversation: conversation,
                            highlighted: highlighted == message.id,
                            onJump: { id in jump(to: id, proxy: proxy) }
                        )
                        .id(message.id)
                    }

                    if model.peerTyping.contains(conversation.id) {
                        TypingRow(name: title, url: peer?.avatarUrl)
                    }

                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.hidden)
            .onAppear { scroll(proxy, animated: false) }
            .onChange(of: messages.last?.id) { _ in scroll(proxy, animated: true) }
            .onChange(of: model.peerTyping.contains(conversation.id)) { _ in scroll(proxy, animated: true) }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, animated: Bool) {
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
            } else {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    private func sameDay(_ a: Message, _ b: Message) -> Bool {
        guard let da = VeilFormat.date(a.createdAt), let db = VeilFormat.date(b.createdAt) else { return false }
        return Calendar.current.isDate(da, inSameDayAs: db)
    }
}

struct DayDivider: View {
    let iso: String
    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(VeilTheme.border).frame(height: 1)
            Text(VeilFormat.dayLabel(iso).uppercased())
                .font(.system(size: 8, weight: .semibold, design: .rounded))
                .tracking(1.15)
                .foregroundStyle(VeilTheme.muted.opacity(0.85))
                .fixedSize()
            Rectangle().fill(VeilTheme.border).frame(height: 1)
        }
        .padding(.vertical, 16)
    }
}

private struct TypingRow: View {
    let name: String
    let url: String?
    @State private var phase = false
    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            AvatarView(name: name, url: url, size: 32)
            HStack(spacing: 4) {
                ForEach(0..<3) { index in
                    Circle()
                        .fill(VeilTheme.muted)
                        .frame(width: 4, height: 4)
                        .opacity(phase ? 0.35 : 0.95)
                        .animation(.easeInOut(duration: 0.55).repeatForever().delay(Double(index) * 0.14), value: phase)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(VeilTheme.elevated, in: Capsule())
            Spacer()
        }
        .padding(.vertical, 5)
        .onAppear { phase = true }
    }
}
