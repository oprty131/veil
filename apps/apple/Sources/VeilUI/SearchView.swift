import SwiftUI
import VeilCore

struct SearchView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var debounce: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(VeilTheme.muted)
                TextField("Search people and messages", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(.body, design: .rounded))
                    .foregroundStyle(VeilTheme.text)
                    .focused($focused)
                if model.isSearching { ProgressView().controlSize(.small) }
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(VeilTheme.muted)
                        .frame(width: 26, height: 26)
                        .background(VeilTheme.elevated, in: Circle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
            .padding(16)
            Divider().overlay(VeilTheme.border)
            results
        }
        #if os(iOS)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #else
        .frame(minWidth: 560, minHeight: 460)
        #endif
        .background(VeilTheme.panel)
        .onAppear { focused = true }
        .onChange(of: query) { _, value in
            debounce?.cancel()
            debounce = Task {
                try? await Task.sleep(nanoseconds: 240_000_000)
                guard !Task.isCancelled else { return }
                await model.search(value)
            }
        }
        .onDisappear { debounce?.cancel() }
        #if os(iOS)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        #endif
    }

    private var results: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    sectionTitle("RECENT CONVERSATIONS")
                    ForEach(model.conversations.prefix(8)) { conversation in
                        conversationRow(conversation)
                    }
                } else {
                    if !model.searchUsers.isEmpty {
                        sectionTitle("PEOPLE")
                        ForEach(model.searchUsers) { user in
                            userRow(user)
                        }
                    }
                    if !model.searchHits.isEmpty {
                        sectionTitle("MESSAGES")
                        ForEach(model.searchHits) { hit in
                            hitRow(hit)
                        }
                    }
                    if model.searchUsers.isEmpty && model.searchHits.isEmpty && !model.isSearching {
                        VeilEmptyState(icon: "magnifyingglass",
                                       title: "No matches",
                                       message: "Try a different name, username, or phrase.")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 30)
                    }
                }
            }
            .padding(18)
        }
        .scrollIndicators(.hidden)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold, design: .rounded))
            .tracking(1.25)
            .foregroundStyle(VeilTheme.muted)
    }

    private func conversationRow(_ conversation: Conversation) -> some View {
        Button {
            Task { await model.select(conversation); dismiss() }
        } label: {
            HStack(spacing: 11) {
                AvatarView(name: conversation.displayTitle(me: model.me),
                           url: conversation.peer(me: model.me)?.avatarUrl, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(conversation.displayTitle(me: model.me))
                        .font(.system(.subheadline, design: .rounded, weight: .medium))
                        .foregroundStyle(VeilTheme.text)
                    Text(VeilFormat.preview(conversation.lastMessage))
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(9)
            .background(VeilTheme.elevated.opacity(0.5), in: RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.plain)
    }

    private func userRow(_ user: User) -> some View {
        HStack(spacing: 11) {
            AvatarView(name: user.displayName, url: user.avatarUrl, size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(user.displayName)
                    .font(.system(.subheadline, design: .rounded, weight: .medium))
                    .foregroundStyle(VeilTheme.text)
                Text("@\(user.username)")
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
            }
            Spacer()
            Button("Message") {
                Task { await model.startDirect(with: user); dismiss() }
            }
            .buttonStyle(.borderless)
            .font(.system(.caption, design: .rounded, weight: .semibold))
            .foregroundStyle(VeilTheme.violet)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
    }

    private func hitRow(_ hit: SearchHit) -> some View {
        Button {
            Task { await model.openConversation(id: hit.conversationId); dismiss() }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(hit.senderName ?? "Message")
                        .font(.system(.caption, design: .rounded, weight: .semibold))
                        .foregroundStyle(VeilTheme.violet)
                    Text(VeilFormat.shortStamp(hit.createdAt))
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                }
                Text(hit.text)
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(VeilTheme.text.opacity(0.9))
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(9)
            .background(VeilTheme.elevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}
