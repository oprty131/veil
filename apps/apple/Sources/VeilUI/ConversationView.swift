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
        .task(id: messages.count) {
            // Warm the next photos and every member avatar while the user reads,
            // so rows never start their download at first composition.
            // Warm the whole loaded page, not only the first screen, so media is
            // already on disk by the time the reader scrolls to it.
            MediaPrefetch.prefetch(messages.suffix(150).flatMap { $0.attachments }, limit: 90)
            MediaPrefetch.prefetchAvatars(conversation.members.compactMap { $0.avatarUrl })
            // Warm the poster of the next clips so the first scroll shows a
            // frame instead of an empty card that only loads on arrival.
            VideoPosterCache.prefetch(
                messages.suffix(120).reversed().flatMap { message in
                    message.attachments.filter { $0.isVideo }.map(\.url)
                },
                limit: 12
            )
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
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial.opacity(0.55))
    }

    @State private var highlighted: String?
    @State private var reveal = false
    @State private var atBottom = true
    @State private var viewportHeight: CGFloat = 0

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

                    Color.clear
                        .frame(height: 1)
                        .id("bottom")
                        .onAppear { atBottom = true }
                        .onDisappear { atBottom = false }
                        .background(
                            GeometryReader { marker in
                                Color.clear.preference(
                                    key: BottomMarkerKey.self,
                                    value: marker.frame(in: .named("chatScroll")).maxY
                                )
                            }
                        )
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 12)
            }
            .coordinateSpace(name: "chatScroll")
            .simultaneousGesture(
                DragGesture(minimumDistance: 12).onChanged { value in
                    // Finger moving down means the reader is scrolling up;
                    // reveal the jump-to-latest button immediately.
                    if value.translation.height > 24 { atBottom = false }
                }
            )
            .scrollIndicators(.hidden)
            .background(
                GeometryReader { box in
                    Color.clear.onAppear { viewportHeight = box.size.height }
                        .onChange(of: box.size.height) { height in viewportHeight = height }
                }
            )
            .onPreferenceChange(BottomMarkerKey.self) { maxY in
                guard viewportHeight > 0 else { return }
                atBottom = maxY <= viewportHeight + 48
            }
            .opacity(reveal ? 1 : 0)
            .task {
                // Scroll twice: once before the first frame and once after the
                // lazy stack has measured the newest bubble. Without the second
                // pass an opened chat could still land above the last message.
                scroll(proxy, animated: false)
                try? await Task.sleep(nanoseconds: 80_000_000)
                scroll(proxy, animated: false)
                try? await Task.sleep(nanoseconds: 80_000_000)
                reveal = true
            }
            .onChange(of: messages.last?.id) { _ in
                // Only follow new messages while the reader is at the bottom;
                // yanking them down while reading history felt broken.
                if atBottom { scroll(proxy, animated: true) }
            }
            .onChange(of: model.peerTyping.contains(conversation.id)) { _ in
                if atBottom { scroll(proxy, animated: true) }
            }
            .overlay(alignment: .bottomTrailing) {
                if !atBottom {
                    Button {
                        scroll(proxy, animated: true)
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(VeilTheme.violet, in: Circle())
                            .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("jump-to-latest")
                    .padding(.trailing, 16)
                    .padding(.bottom, 12)
                    .transition(.scale.combined(with: .opacity))
                }
            }
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, animated: Bool) {
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.22)) { proxy.scrollTo("bottom", anchor: .bottom) }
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


private struct BottomMarkerKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}
