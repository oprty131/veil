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
    @State private var closingConversation = false
    @State private var screenWidth: CGFloat = 0
    @State private var conversationOverlayActive = false

    var body: some View {
        Group {
            #if os(iOS)
            // A plain conditional swap is more reliable than a hidden-toolbar
            // NavigationStack: some DMs could leave the stack stuck so the back
            // button stopped responding until the app was relaunched.
            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                let reveal = model.selectedConversation == nil
                    ? 1.0
                    : Double(min(1, backOffset / max(1, width * 0.42)))
                ZStack {
                    SidebarView(
                        onSearch: { showSearch = true },
                        onSettings: { showSettings = true }
                    )
                    .opacity(reveal)
                    .allowsHitTesting(model.selectedConversation == nil)

                    if let conversation = model.selectedConversation {
                        ConversationView(
                            conversation: conversation,
                            onBlockingOverlayChanged: { conversationOverlayActive = $0 }
                        )
                            .id(conversation.id)
                            // The normal shell is intentionally translucent,
                            // but while the card slides it must be opaque or
                            // the sidebar shows through the message list.
                            .background(VeilTheme.background.opacity(backOffset > 0 ? 1 : 0))
                            .offset(x: backOffset)
                            .transition(.move(edge: .trailing))
                    }

                    if model.selectedConversation != nil,
                       model.callStatus == "idle",
                       !showSearch, !showSettings,
                       !conversationOverlayActive {
                        EdgeBackPan(
                            onChanged: { dx in
                                guard !closingConversation else { return }
                                backOffset = min(max(0, dx), max(1, screenWidth))
                            },
                            onEnded: { dx, velocity, cancelled in
                                finishSwipe(distance: dx, velocity: velocity, cancelled: cancelled)
                            }
                        )
                        .frame(width: 20)
                        .frame(maxHeight: .infinity)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .zIndex(2)
                    }
                }
                .onAppear { screenWidth = width }
                .onChange(of: proxy.size) { size in screenWidth = max(1, size.width) }
            }
            .animation(.spring(response: 0.36, dampingFraction: 0.86), value: model.selectedId)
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
        .onChange(of: model.selectedId) { _ in
            // Switching DMs from search, a notification or an in-app banner
            // must not leave the next conversation half-swiped.
            backOffset = 0
            closingConversation = false
        }
    }

    /// The visual card follows the finger while the gesture is live. Only a
    /// deliberate horizontal edge pull — or a fast flick that already covered
    /// real distance — may leave the DM. Anything else springs back.
    private func finishSwipe(distance: CGFloat, velocity: CGFloat, cancelled: Bool) {
        guard !closingConversation else { return }
        let width = max(1, screenWidth)
        let committed = !cancelled && (distance > width * 0.32 ||
                                       (velocity > 650 && distance > 56))
        if committed {
            leaveConversation()
        } else {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
                backOffset = 0
            }
        }
    }

    private func leaveConversation() {
        guard !closingConversation else { return }
        closingConversation = true
        let closingId = model.selectedId
        let target = max(1, screenWidth)
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
        withAnimation(.spring(response: 0.30, dampingFraction: 0.92)) {
            backOffset = target
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 160_000_000)
            if model.selectedId == closingId { model.closeConversation() }
            backOffset = 0
            closingConversation = false
        }
    }
}
