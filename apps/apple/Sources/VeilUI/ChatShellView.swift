import SwiftUI
import VeilCore

struct ChatShellView: View {
    @EnvironmentObject private var model: AppModel
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showSearch = false
    @State private var showSettings = false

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
                        .transition(.move(edge: .trailing))
                }
            }
            .animation(.easeInOut(duration: 0.18), value: model.selectedId)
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
        .veilBrowserCover(item: Binding(
            get: { model.browserURL.map { BrowserTarget(url: $0) } },
            set: { if $0 == nil { model.browserURL = nil } }
        ))
    }
}
