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
                        guard dx > 6, abs(dx) > abs(dy) * 1.35 else {
                            if backOffset != 0 {
                                backOffset = 0
                                backArmed = false
                            }
                            return
                        }
                        // A little resistance near the end keeps the gesture
                        // from feeling like a hard stop on wide screens.
                        backOffset = dx < 260 ? dx : 260 + (dx - 260) * 0.28
                        if backOffset >= 62, !backArmed {
                            backArmed = true
                            BackHaptics.tap()
                        } else if backOffset < 52 {
                            backArmed = false
                        }
                    }
                    .onEnded { value in
                        guard model.selectedConversation != nil, !closingConversation else { return }
                        let dx = value.translation.width
                        let projected = max(dx, value.predictedEndTranslation.width * 0.72)
                        let horizontal = dx > 0 && abs(dx) > abs(value.translation.height) * 1.2
                        if horizontal, projected > 78 || dx > 62 {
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
                closingConversation = false
            }
        }
    }

    private func leaveConversation() {
        guard !closingConversation else { return }
        closingConversation = true
        withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) {
            backOffset = 420
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 170_000_000)
            model.closeConversation()
            backOffset = 0
            backArmed = false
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
