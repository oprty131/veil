import SwiftUI
#if os(iOS)
import UIKit
#endif
import VeilCore

struct ChatShellView: View {
    @EnvironmentObject private var model: AppModel
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showSearch = false
    @State private var showSettings = false
    @State private var backOffset: CGFloat = 0
    @State private var backArmed = false
    @State private var closingConversation = false
    /// 1 = horizontal back swipe, -1 = vertical scroll. Locked once per touch
    /// so a later sideways drift during scrolling can never open the DM list.
    @State private var backAxis: Int?

    var body: some View {
        Group {
            #if os(iOS)
            // A plain conditional swap is more reliable than a hidden-toolbar
            // NavigationStack: some DMs could leave the stack stuck so the back
            // button stopped responding until the app was relaunched.
            ZStack {
                SidebarView(
                    onSearch: { showSearch = true },
                    onSettings: { showSettings = true }
                )
                .opacity(model.selectedConversation == nil ? 1 : 0)
                .allowsHitTesting(model.selectedConversation == nil)

                if let conversation = model.selectedConversation {
                    ConversationView(conversation: conversation)
                        .id(conversation.id)
                        .offset(x: backOffset)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.36, dampingFraction: 0.86), value: model.selectedId)
            .simultaneousGesture(
                // Direction lock: only a clearly horizontal drag moves the
                // conversation. Vertical scrolling is never interpreted as a
                // back gesture, no matter how far the finger travels.
                DragGesture(minimumDistance: 14)
                    .onChanged { value in
                        guard model.selectedConversation != nil, !closingConversation else { return }
                        let dx = value.translation.width
                        let dy = value.translation.height
                        // DM navigation is a screen-edge gesture. A rightward
                        // swipe on a left-aligned message belongs to Reply.
                        if backAxis == nil, value.startLocation.x > 44 {
                            backAxis = -1
                        }
                        if backAxis == nil, abs(dx) + abs(dy) > 10 {
                            backAxis = dx > 0 && abs(dx) > abs(dy) * 1.18 ? 1 : -1
                        }
                        // Vertical scroll is now permanently excluded from this
                        // touch, even if the finger later drifts sideways.
                        guard backAxis == 1 else { return }
                        // A little resistance near the end keeps the gesture
                        // from feeling like a hard stop on wide screens.
                        backOffset = dx < 260 ? max(0, dx) : 260 + (dx - 260) * 0.28
                        if backOffset >= 62, !backArmed {
                            backArmed = true
                            BackHaptics.tap()
                        } else if backOffset < 52 {
                            backArmed = false
                        }
                    }
                    .onEnded { value in
                        guard model.selectedConversation != nil, !closingConversation else {
                            backAxis = nil
                            return
                        }
                        let dx = value.translation.width
                        let projected = max(dx, value.predictedEndTranslation.width * 0.72)
                        let horizontal = backAxis == 1
                        backAxis = nil
                        if horizontal, projected > 54 || dx > 42 {
                            leaveConversation()
                        } else {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                                backOffset = 0
                            }
                            backArmed = false
                        }
                    }
            )
            #else
            NavigationSplitView(columnVisibility: $columnVisibility) {
                SidebarView(
                    onSearch: { showSearch = true },
                    onSettings: { showSettings = true }
                )
                .navigationSplitViewColumnWidth(min: 250, ideal: 302, max: 350)
            } detail: {
                if let conversation = model.selectedConversation {
                    ConversationView(conversation: conversation)
                        .id(conversation.id)
                } else {
                    VeilEmptyState(
                        icon: "bubble.left.and.bubble.right",
                        title: "Your conversations live here",
                        message: "Pick a direct message, or start one with someone new."
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(VeilTheme.background.opacity(0.35))
                }
            }
            .navigationSplitViewStyle(.balanced)
            #endif
        }
        .sheet(isPresented: $showSearch) {
            SearchView()
                .environmentObject(model)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(model)
        }
        .onChange(of: model.browserURL) { url in
            guard let url else { return }
            #if os(iOS)
            BrowserPresenter.present(url)
            model.browserURL = nil
            #endif
        }
        .onChange(of: model.selectedId) { id in
            if id == nil {
                backOffset = 0
                backArmed = false
                backAxis = nil
                closingConversation = false
            }
        }
    }

    private func leaveConversation() {
        guard !closingConversation else { return }
        closingConversation = true
        let closingId = model.selectedId
        withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) {
            backOffset = 420
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 170_000_000)
            if model.selectedId == closingId { model.closeConversation() }
            backOffset = 0
            backArmed = false
            backAxis = nil
            closingConversation = false
        }
    }
}

#if os(iOS)
private enum BackHaptics {
    static func tap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}
#endif
