import SwiftUI
import VeilCore

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmSignOut = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings")
                    .font(.system(.title3, design: .rounded, weight: .semibold))
                    .foregroundStyle(VeilTheme.text)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(VeilTheme.muted)
                        .frame(width: 26, height: 26)
                        .background(VeilTheme.elevated, in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(18)
            Divider().overlay(VeilTheme.border)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    account
                    server
                    archive
                    about
                }
                .padding(20)
            }
        }
        .frame(minWidth: 480, minHeight: 480)
        .background(VeilTheme.panel)
        .task { await model.loadArchiveStatus() }
        .confirmationDialog("Sign out of Veil?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) {
                Task {
                    await model.signOut()
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your stored session will be removed from this device.")
        }
    }

    private var account: some View {
        HStack(spacing: 13) {
            AvatarView(name: model.currentUser?.displayName ?? "You",
                       url: model.currentUser?.avatarUrl, size: 50,
                       online: model.realtimeConnected)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.currentUser?.displayName ?? "Signed in")
                    .font(.system(.headline, design: .rounded, weight: .semibold))
                    .foregroundStyle(VeilTheme.text)
                Text("@\(model.currentUser?.username ?? "")")
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
            }
            Spacer()
            Button("Sign out") { confirmSignOut = true }
                .buttonStyle(.bordered)
                .tint(VeilTheme.danger)
                .font(.system(.caption, design: .rounded, weight: .semibold))
        }
        .padding(14)
        .background(VeilTheme.elevated.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(VeilTheme.border))
    }

    private var server: some View {
        settingsCard(title: "SERVER", icon: "server.rack") {
            VStack(alignment: .leading, spacing: 5) {
                Text(model.session?.baseURL ?? model.serverURL)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(VeilTheme.text)
                    .textSelection(.enabled)
                Text("Self-hosted API · PostgreSQL + Valkey")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
            }
        }
    }

    private var archive: some View {
        settingsCard(title: "COLD ARCHIVE", icon: "archivebox") {
            if let archive = model.archiveStatus {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(archive.telegramConfigured ? VeilTheme.mint : VeilTheme.muted)
                            .frame(width: 6, height: 6)
                        Text(archive.telegramConfigured ? "Telegram connected" : "Local archive only")
                            .font(.system(.caption, design: .rounded, weight: .medium))
                            .foregroundStyle(VeilTheme.text)
                    }
                    Text("\(archive.archivedAttachments) attachments · \(archive.segments) segments")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                    Text("Messages older than \(archive.archiveAfterDays) days move to cold storage.")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading archive status")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                }
            }
        }
    }

    private var about: some View {
        settingsCard(title: "ABOUT", icon: "sparkles") {
            VStack(alignment: .leading, spacing: 4) {
                Text("Veil for Apple")
                    .font(.system(.caption, design: .rounded, weight: .medium))
                    .foregroundStyle(VeilTheme.text)
                Text("Native SwiftUI · shared Rust core 0.1.0")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
            }
        }
    }

    @ViewBuilder private func settingsCard<Content: View>(title: String, icon: String,
                                                          @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(VeilTheme.violet)
                Text(title)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(VeilTheme.muted)
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(VeilTheme.elevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(VeilTheme.border))
    }
}
