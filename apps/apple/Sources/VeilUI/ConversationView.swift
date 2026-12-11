import SwiftUI
import VeilCore
#if os(iOS)
import UIKit
#endif

struct ConversationView: View {
    @EnvironmentObject private var model: AppModel
    let conversation: Conversation
    /// Lets the shell disable its edge-back strip while a modal prompt or
    /// sheet is in front of the conversation.
    var onBlockingOverlayChanged: ((Bool) -> Void)? = nil

    private var peer: User? { conversation.peer(me: model.me) }
    private var peerOnline: Bool { peer.map { model.onlineUserIds.contains($0.id) } ?? false }
    private var peerInCall: Bool { peer.map { model.isUserInCall($0.id) } ?? false }
    private var ongoingCall: CallSummary? { model.ongoingCall(for: conversation.id) }
    private var ongoingIsAudio: Bool { ongoingCall?.mode == "audio" }
    private var ongoingIsVideo: Bool { ongoingCall?.mode == "video" }
    private var inAnyCall: Bool { model.activeCall != nil }
    private var title: String { conversation.displayTitle(me: model.me) }
    private var messages: [Message] { model.messages[conversation.id] ?? [] }
    private var lastOutgoingId: String? {
        messages.last(where: { $0.senderId == model.me && $0.deletedAt == nil })?.id
    }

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
        .sheet(isPresented: $showSearch) {
            ConversationSearchView(conversation: conversation)
                .environmentObject(model)
        }
        .overlay {
            if let target = deleteTarget {
                DeleteMessagePrompt(
                    message: target,
                    conversation: conversation,
                    onCancel: { deleteTarget = nil },
                    onConfirm: {
                        deleteTarget = nil
                        Task { await model.deleteMessage(target) }
                    }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
            if let mode = confirmCallMode,
               model.activeCall == nil,
               model.incomingCall == nil,
               model.ongoingCall(for: conversation.id) == nil,
               model.callStatus == "idle" {
                StartCallPrompt(
                    mode: mode,
                    onStart: {
                        confirmCallMode = nil
                        Task { await model.startCall(mode: mode) }
                    },
                    onCancel: { confirmCallMode = nil }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.easeInOut(duration: 0.18), value: confirmCallMode != nil)
        .animation(.easeInOut(duration: 0.18), value: deleteTarget?.id)
        .onChange(of: model.activeCall?.id) { id in
            if id != nil { confirmCallMode = nil }
        }
        .onChange(of: model.incomingCall?.id) { id in
            if id != nil { confirmCallMode = nil }
        }
        .onChange(of: model.ongoingCalls[conversation.id]?.id) { id in
            if id != nil { confirmCallMode = nil }
        }
        .onChange(of: blockingOverlay) { active in
            onBlockingOverlayChanged?(active)
        }
        .onAppear { onBlockingOverlayChanged?(blockingOverlay) }
        .onDisappear { onBlockingOverlayChanged?(false) }
        .task(id: messages.count) {
            // Warm both ends of the loaded page: the newest photos for opening,
            // and the oldest photos for scrolling up. Previously only the last
            // 150 messages were prefetched, so newly loaded older pages had to
            // decode each image at first paint while the user scrolled.
            let recent = Array(messages.suffix(80))
            let older = Array(messages.prefix(80))
            MediaPrefetch.prefetch(
                (recent + older).flatMap { $0.attachments },
                limit: 120
            )
            MediaPrefetch.prefetchAvatars(conversation.members.compactMap { $0.avatarUrl })
            // Warm the poster of the next clips so the first scroll shows a
            // frame instead of an empty card that only loads on arrival.
            let videoURLs = (recent + older).flatMap { message in
                message.attachments.filter { $0.isVideo }.map(\.url)
            }
            VideoPosterCache.prefetch(Array(videoURLs.reversed()), limit: 8)
            // Resolve card aspect ratios ahead of the viewport so a clip never
            // resizes when it first becomes visible.
            VideoSizeCache.prefetch(videoURLs, limit: 60)
        }
    }

    private var blockingOverlay: Bool {
        showSearch || confirmCallMode != nil || deleteTarget != nil
    }

    private var header: some View {
        HStack(spacing: 11) {
            #if os(iOS)
            Button {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
                    model.closeConversation()
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(VeilTheme.muted)
                    .frame(width: 30, height: 30)
                    .background(VeilTheme.elevated.opacity(0.65), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to conversations")
            #endif
            AvatarView(name: title, url: peer?.avatarUrl, size: 38, online: peerOnline || peerInCall)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(.headline, design: .rounded, weight: .semibold))
                    .foregroundStyle(VeilTheme.text)
                HStack(spacing: 5) {
                    if model.peerTyping.contains(conversation.id) {
                        Text("typing")
                            .foregroundStyle(VeilTheme.violet)
                    } else if peerInCall {
                        Text("In a call")
                            .foregroundStyle(VeilTheme.mint)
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
            Button { showSearch = true } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(VeilTheme.muted)
                    .frame(width: 30, height: 30)
                    .background(VeilTheme.elevated.opacity(0.65), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Search this conversation")
            Button {
                if inAnyCall {
                    Task { await model.endCall() }
                } else if let ongoingCall {
                    Task { await model.startCall(mode: ongoingCall.mode, forceVeil: true) }
                } else {
                    confirmCallMode = "audio"
                }
            } label: {
                Image(systemName: inAnyCall ? "phone.down.fill" : "phone.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(inAnyCall ? .white
                                     : (ongoingIsAudio ? VeilTheme.mint : VeilTheme.muted))
                    .frame(width: 30, height: 30)
                    .background(
                        inAnyCall ? VeilTheme.danger
                            : (ongoingIsAudio ? VeilTheme.mint.opacity(0.18)
                                              : VeilTheme.elevated.opacity(0.65)),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .disabled(!inAnyCall && (ongoingCall != nil ? !ongoingIsAudio
                      : (model.incomingCall != nil || model.callStatus != "idle")))
            .help(inAnyCall ? "End call" : (ongoingIsAudio ? "Join ongoing audio call" : "Voice call"))
            .accessibilityLabel(inAnyCall ? "End call" : (ongoingIsAudio ? "Join ongoing audio call" : "Voice call"))
            .accessibilityIdentifier("call-voice-button")
            Button {
                if ongoingIsVideo {
                    Task { await model.startCall(mode: "video", forceVeil: true) }
                } else {
                    confirmCallMode = "video"
                }
            } label: {
                Image(systemName: ongoingIsVideo ? "video.fill" : "video")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ongoingIsVideo ? VeilTheme.mint : VeilTheme.muted)
                    .frame(width: 30, height: 30)
                    .background(
                        ongoingIsVideo ? VeilTheme.mint.opacity(0.18) : VeilTheme.elevated.opacity(0.65),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .disabled(inAnyCall || model.incomingCall != nil ||
                      model.callStatus != "idle" || (ongoingCall != nil && !ongoingIsVideo))
            .help(ongoingIsVideo ? "Join ongoing video call" : "Video call")
            .accessibilityLabel(ongoingIsVideo ? "Join ongoing video call" : "Video call")
            .accessibilityIdentifier("call-video-button")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial.opacity(0.55))
        #if os(iOS)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { VeilKeyboard.dismiss() })
        #endif
    }

    @State private var highlighted: String?
    @State private var reveal = false
    @State private var positioned = false
    @State private var atBottom = true
    @State private var showJump = false
    @State private var scrollDistance: CGFloat = 0
    @State private var newBelow = 0
    @State private var viewportHeight: CGFloat = 0
    @State private var suppressJump = false
    @State private var showSearch = false
    @State private var confirmCallMode: String?
    @State private var deleteTarget: Message?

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
        let liveCall = model.ongoingCall(for: conversation.id)
        let callIndex = liveCall.map { liveCallInsertionIndex($0) } ?? 0
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let liveCall, callIndex == 0 {
                        ActiveCallStatusRow(call: liveCall, conversation: conversation)
                            .environmentObject(model)
                            .id("active-call-\(liveCall.id)")
                    }
                    ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                        if index == 0 || !sameDay(messages[index - 1], message) {
                            DayDivider(iso: message.createdAt)
                        }
                        MessageRow(
                            message: message,
                            conversation: conversation,
                            highlighted: highlighted == message.id,
                            onJump: { id in jump(to: id, proxy: proxy) },
                            onRequestDelete: { deleteTarget = message },
                            receiptStatus: message.id == lastOutgoingId
                                ? model.receiptStatus(conversation: conversation, message: message)
                                : nil
                        )
                        .id(message.id)

                        // The live call card belongs to the moment the call was
                        // created, like the durable Call Ended log. It must not
                        // jump to the bottom every time a new message arrives.
                        if let liveCall, callIndex == index + 1, callIndex < messages.count {
                            ActiveCallStatusRow(call: liveCall, conversation: conversation)
                                .environmentObject(model)
                                .id("active-call-\(liveCall.id)")
                        }
                    }

                    if model.peerTyping.contains(conversation.id) {
                        TypingRow(name: title, url: peer?.avatarUrl)
                    }

                    if let liveCall, !messages.isEmpty, callIndex >= messages.count {
                        ActiveCallStatusRow(call: liveCall, conversation: conversation)
                            .environmentObject(model)
                            .id("active-call-\(liveCall.id)")
                    }

                    Color.clear
                        .frame(height: 1)
                        .id("bottom")
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 12)
                #if os(iOS)
                // UIKit passive observer: the SwiftUI preference route did not
                // update reliably inside a lazy scroll view on iOS 18, so the
                // jump button could stay hidden after a real scroll-up.
                .background(ScrollMetricsReader { distance in
                    updateScrollDistance(distance)
                })
                #else
                // Measure the whole content, not only a lazy bottom row: the
                // marker disappears once it is recycled, which used to make the
                // jump button flash while the newest message was still visible.
                .background(
                    GeometryReader { content in
                        Color.clear.preference(
                            key: BottomMarkerKey.self,
                            value: content.frame(in: .named("chatScroll")).maxY
                        )
                    }
                )
                #endif
            }
            .coordinateSpace(name: "chatScroll")
            .scrollIndicators(.hidden)
            .background(
                GeometryReader { box in
                    Color.clear.onAppear { viewportHeight = box.size.height }
                        .onChange(of: box.size.height) { height in viewportHeight = height }
                }
            )
            .onChange(of: model.jumpRequest) { id in
                guard let id else { return }
                jump(to: id, proxy: proxy)
                model.jumpRequest = nil
            }
            #if os(macOS)
            .onPreferenceChange(BottomMarkerKey.self) { maxY in
                guard viewportHeight > 0 else { return }
                updateScrollDistance(max(0, maxY - viewportHeight))
            }
            #endif
            .opacity(reveal ? 1 : 0)
            .task(id: messages.count) {
                guard !messages.isEmpty else {
                    reveal = true
                    return
                }
                // Anchor on the newest message without an animated fly-through.
                // The old onChange handler animated the first load from the top
                // of the thread to the bottom, which looked like a long scroll.
                guard !positioned else { return }
                for _ in 0..<3 {
                    scroll(proxy, animated: false)
                    try? await Task.sleep(nanoseconds: 60_000_000)
                    if Task.isCancelled { return }
                }
                positioned = true
                reveal = true
            }
            .onChange(of: messages.last?.id) { _ in
                guard let latest = messages.last else { return }
                if !positioned {
                    // First page after app launch: jump instantly, never animate.
                    scroll(proxy, animated: false)
                } else if atBottom || latest.senderId == model.me {
                    // Sending always brings the new bubble into view, even if
                    // the reader had scrolled up. Incoming messages only follow
                    // when the reader is already near the latest messages.
                    suppressJump = true
                    if latest.senderId == model.me { atBottom = true }
                    withAnimation(.easeOut(duration: 0.16)) { showJump = false }
                    newBelow = 0
                    scroll(proxy, animated: true)
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 450_000_000)
                        suppressJump = false
                    }
                } else {
                    newBelow += 1
                    // A new message is concrete evidence that the reader has
                    // something newer below, even if they were only a little
                    // above the bottom.
                    if scrollDistance >= 160, !showJump {
                        withAnimation(.easeOut(duration: 0.16)) { showJump = true }
                    }
                }
            }
            .onChange(of: model.activeCall?.id) { _ in
                if atBottom { scroll(proxy, animated: true) }
            }
            .onChange(of: model.peerTyping.contains(conversation.id)) { _ in
                if atBottom { scroll(proxy, animated: true) }
            }
            .overlay(alignment: .bottomTrailing) {
                if showJump {
                    Button {
                        atBottom = true
                        newBelow = 0
                        withAnimation(.easeOut(duration: 0.16)) { showJump = false }
                        scroll(proxy, animated: true)
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(VeilTheme.violet, in: Circle())
                                .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
                            if newBelow > 0 {
                                Text(newBelow > 99 ? "99+" : "\(newBelow)")
                                    .font(.system(size: 8, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .frame(minWidth: 17, minHeight: 17)
                                    .background(VeilTheme.danger, in: Capsule())
                                    .overlay(Capsule().stroke(VeilTheme.background, lineWidth: 1.5))
                                    .offset(x: 7, y: -6)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("jump-to-latest")
                    .padding(.trailing, 16)
                    .padding(.bottom, 12)
                    .transition(.scale(scale: 0.86, anchor: .bottomTrailing).combined(with: .opacity))
                }
            }
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { VeilKeyboard.dismiss() })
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

    /// Shared by the iOS scroll-view observer and the macOS geometry
    /// fallback. Hysteresis prevents small finger movements from flashing the
    /// control while still showing it as soon as the reader is meaningfully up.
    private func updateScrollDistance(_ distance: CGFloat) {
        scrollDistance = distance
        if distance <= 28 {
            atBottom = true
        } else if distance > 96 {
            atBottom = false
        }
        if distance >= 160 {
            if !showJump, !suppressJump {
                withAnimation(.easeOut(duration: 0.16)) { showJump = true }
            }
        } else if distance <= 64 {
            if showJump { withAnimation(.easeIn(duration: 0.16)) { showJump = false } }
        }
        if distance <= 28, suppressJump { suppressJump = false }
        if atBottom, newBelow != 0 { newBelow = 0 }
    }

    private func sameDay(_ a: Message, _ b: Message) -> Bool {
        guard let da = VeilFormat.date(a.createdAt), let db = VeilFormat.date(b.createdAt) else { return false }
        return Calendar.current.isDate(da, inSameDayAs: db)
    }

    /// Number of loaded messages older than the live call. The card is inserted
    /// exactly there, so it scrolls like a normal message instead of being
    /// pinned to the newest row.
    private func liveCallInsertionIndex(_ call: CallSummary) -> Int {
        guard let callDate = VeilFormat.date(call.createdAt) else { return messages.count }
        if let index = messages.lastIndex(where: { message in
            guard let date = VeilFormat.date(message.createdAt) else { return false }
            return date <= callDate
        }) {
            return index + 1
        }
        return 0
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

#if os(iOS)
/// Passive bridge to the enclosing `UIScrollView`. SwiftUI on iOS 16–18 does
/// not expose a reliable content-offset notification across lazy content, so
/// observe the real scroll view instead of inferring position from a recycled
/// marker. The view never participates in hit testing.
private struct ScrollMetricsReader: UIViewRepresentable {
    let onChange: (CGFloat) -> Void

    func makeUIView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onChange = onChange
        return view
    }

    func updateUIView(_ uiView: ObserverView, context: Context) {
        uiView.onChange = onChange
        uiView.attach()
    }

    final class ObserverView: UIView {
        var onChange: ((CGFloat) -> Void)?
        private var offsetObservation: NSKeyValueObservation?
        private var sizeObservation: NSKeyValueObservation?
        private var boundsObservation: NSKeyValueObservation?
        private weak var scrollView: UIScrollView?
        private var retries = 0

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }

        required init?(coder: NSCoder) { return nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
        }

        func attach() {
            if let scrollView {
                report(scrollView)
                return
            }
            guard let found = enclosingScrollView else {
                // SwiftUI may insert the background before the scroll view is
                // in the hierarchy. Retry a few frames, then stop.
                guard retries < 8 else { return }
                retries += 1
                DispatchQueue.main.async { [weak self] in self?.attach() }
                return
            }
            scrollView = found
            offsetObservation = found.observe(\.contentOffset, options: [.new]) { [weak self, weak found] _, _ in
                self?.report(found)
            }
            sizeObservation = found.observe(\.contentSize, options: [.new]) { [weak self, weak found] _, _ in
                self?.report(found)
            }
            boundsObservation = found.observe(\.bounds, options: [.new]) { [weak self, weak found] _, _ in
                self?.report(found)
            }
            report(found)
        }

        private var enclosingScrollView: UIScrollView? {
            var view: UIView? = superview
            while let current = view {
                if let scrollView = current as? UIScrollView { return scrollView }
                view = current.superview
            }
            return nil
        }

        private func report(_ scrollView: UIScrollView?) {
            guard let scrollView else { return }
            let distance = max(0, scrollView.contentSize.height - scrollView.contentOffset.y - scrollView.bounds.height)
            DispatchQueue.main.async { [weak self] in self?.onChange?(distance) }
        }

        deinit {
            offsetObservation?.invalidate()
            sizeObservation?.invalidate()
            boundsObservation?.invalidate()
        }
    }
}

/// Resign the first responder without touching the draft. Used by the
/// conversation header and message background so tapping outside the composer
/// closes the keyboard while leaving every control and gesture functional.
enum VeilKeyboard {
    static func dismiss() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
    }
}
#endif


private struct StartCallPrompt: View {
    let mode: String
    let onStart: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.58).ignoresSafeArea()
            VStack(spacing: 0) {
                Image(systemName: mode == "video" ? "video.fill" : "phone.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(VeilTheme.violet)
                    .frame(width: 52, height: 52)
                    .background(VeilTheme.violet.opacity(0.12), in: Circle())
                    .overlay(Circle().stroke(VeilTheme.violet.opacity(0.22), lineWidth: 1))
                Text(mode == "video" ? "Start a video call" : "Start a voice call")
                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                    .foregroundStyle(VeilTheme.text)
                    .padding(.top, 14)
                Text("You'll join a private, encrypted room. You can leave at any time.")
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .padding(.top, 6)
                    .padding(.bottom, 20)
                Button(action: onStart) {
                    HStack(spacing: 8) {
                        Image(systemName: mode == "video" ? "video.fill" : "phone.fill")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Start call")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(Color(hex: 0x100A1C))
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(
                        LinearGradient(
                            colors: [Color(hex: 0xC4B5FD), VeilTheme.violet],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                    .shadow(color: VeilTheme.violet.opacity(0.28), radius: 14, y: 5)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("start-call-start")
                Button(action: onCancel) {
                    Text("Not now")
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(VeilTheme.elevated.opacity(0.8), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("start-call-cancel")
                .padding(.top, 9)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 22)
            .frame(width: 330)
            .background(
                LinearGradient(
                    colors: [VeilTheme.panel, VeilTheme.elevated.opacity(0.98)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                in: RoundedRectangle(cornerRadius: 24, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 30, y: 16)
        }
        .accessibilityIdentifier("start-call-confirm")
    }
}


private struct DeleteMessagePrompt: View {
    @EnvironmentObject private var model: AppModel
    let message: Message
    let conversation: Conversation
    let onCancel: () -> Void
    let onConfirm: () -> Void

    private var sender: User? { conversation.members.first { $0.id == message.senderId } }
    private var preview: String {
        message.body.text?.isEmpty == false ? (message.body.text ?? "") :
        message.body.caption?.isEmpty == false ? (message.body.caption ?? "") :
        message.attachments.first?.filename ?? "Message"
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 0) {
                Text("Delete Message")
                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(hex: 0xF2F3F5))
                Text("Are you sure you want to delete this message?")
                    .font(.system(size: 14, design: .rounded))
                    .foregroundStyle(Color(hex: 0xEAECEF))
                    .multilineTextAlignment(.center)
                    .padding(.top, 10)
                    .padding(.bottom, 16)
                HStack(alignment: .top, spacing: 10) {
                    AvatarView(name: sender?.displayName ?? "You", url: sender?.avatarUrl, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(sender?.displayName ?? "You")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(Color(hex: 0xF2F3F5))
                            Text(VeilFormat.clock(message.createdAt))
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(Color(hex: 0xB5BAC1))
                        }
                        Text(preview)
                            .font(.system(size: 14, design: .rounded))
                            .foregroundStyle(Color(hex: 0xF2F3F5))
                            .multilineTextAlignment(.leading)
                            .lineLimit(3)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onConfirm) {
                    Text("Yes")
                        .font(.system(size: 16, weight: .medium, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color(hex: 0x5865F2), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.top, 18)
                Button(action: onCancel) {
                    Text("No")
                        .font(.system(size: 16, weight: .medium, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color(hex: 0x4E5058), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.top, 9)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 22)
            .frame(width: 360)
            .background(Color(hex: 0x2B2D31), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }
}
