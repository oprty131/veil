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
    @GestureState private var backDrag: CGFloat = 0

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
                        .offset(x: backDrag)
                        .animation(.interactiveSpring(response: 0.3, dampingFraction: 0.86), value: backDrag)
                        .transition(.move(edge: .trailing))
                }
            }
            .animation(.easeInOut(duration: 0.18), value: model.selectedId)
            .simultaneousGesture(
                DragGesture(minimumDistance: 10)
                    .updating($backDrag) { value, state, _ in
                        guard model.selectedConversation != nil,
                              value.translation.width > 0,
                              abs(value.translation.height) < 220 else { return }
                        state = min(max(value.translation.width, value.predictedEndTranslation.width * 0.35), 320)
                    }
                    .onEnded { value in
                        guard model.selectedConversation != nil,
                              value.translation.width > 60 || value.predictedEndTranslation.width > 120,
                              abs(value.translation.height) < 220 else { return }
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                            model.closeConversation()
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
    }
}
