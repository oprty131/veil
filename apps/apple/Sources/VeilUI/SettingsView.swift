import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import VeilCore

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmSignOut = false
    @State private var avatarItem: PhotosPickerItem?
    @State private var avatarBusy = false
    @State private var avatarError: String?
    @State private var editDisplayName = ""
    @State private var editUsername = ""
    @State private var profileBusy = false
    @State private var profileError: String?
    @State private var profileSaved = false
    @State private var oldPassword = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var passwordBusy = false
    @State private var passwordError: String?
    @State private var passwordSaved = false
    @AppStorage(VeilNotifications.messagesKey) private var notifyMessages = false
    @AppStorage(VeilNotifications.callsKey) private var notifyCalls = false
    @AppStorage(VeilNotifications.soundKey) private var notifySound = false
    @AppStorage("veil.phone.calls") private var phoneCalls = true
    @AppStorage(VeilPerformanceSettings.callQualityKey) private var callQuality = VeilCallQuality.automatic.rawValue
    @AppStorage(VeilPerformanceSettings.screenQualityKey) private var screenQuality = VeilCallQuality.automatic.rawValue
    @AppStorage(VeilPerformanceSettings.modeKey) private var performanceMode = VeilPerformanceMode.balanced.rawValue
    @AppStorage("veil.push.relay") private var pushRelay = ""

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
                .accessibilityIdentifier("settings-close")
            }
            .padding(18)
            Divider().overlay(VeilTheme.border)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    account
                    profileEditor
                    security
                    connection
                    notifications
                    performance
                    about
                }
                .padding(20)
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 480)
        #endif
        .background(VeilTheme.panel)
        .onAppear {
            editDisplayName = model.currentUser?.displayName ?? ""
            editUsername = model.currentUser?.username ?? ""
            if notifyMessages || notifyCalls { VeilNotifications.requestPermission() }
        }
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
        let user = model.currentUser
        let connected = model.realtimeConnected
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 13) {
                PhotosPicker(selection: $avatarItem, matching: .images, photoLibrary: .shared()) {
                    ZStack(alignment: .bottomTrailing) {
                        AvatarView(name: user?.displayName ?? "You",
                                   url: user?.avatarUrl, size: 58,
                                   online: connected)
                        if avatarBusy {
                            ProgressView()
                                .controlSize(.small)
                                .frame(width: 24, height: 24)
                                .background(.ultraThinMaterial, in: Circle())
                        } else {
                            Image(systemName: "camera.fill")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 22, height: 22)
                                .background(VeilTheme.violet, in: Circle())
                                .overlay(Circle().stroke(VeilTheme.panel, lineWidth: 2))
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(avatarBusy)
                .accessibilityLabel("Change profile photo")

                VStack(alignment: .leading, spacing: 2) {
                    Text(user?.displayName ?? "Signed in")
                        .font(.system(.headline, design: .rounded, weight: .semibold))
                        .foregroundStyle(VeilTheme.text)
                    Text("@\(user?.username ?? "")")
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                    Text("Tap your photo to choose a new one")
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(VeilTheme.muted.opacity(0.75))
                }
                Spacer()
                Button("Sign out") { confirmSignOut = true }
                    .buttonStyle(.bordered)
                    .tint(VeilTheme.danger)
                    .font(.system(.caption, design: .rounded, weight: .semibold))
            }
            if let avatarError {
                Text(avatarError)
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(VeilTheme.danger)
            }
        }
        .padding(14)
        .background(VeilTheme.elevated.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(VeilTheme.border))
        .onChange(of: avatarItem) { item in
            guard let item else { return }
            Task { await uploadAvatar(item) }
        }
    }

    private var profileEditor: some View {
        let savedDisplay = model.currentUser?.displayName ?? ""
        let savedHandle = model.currentUser?.username ?? ""
        let display = editDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let handle = editUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        let dirty = display != savedDisplay || handle != savedHandle
        return settingsCard(title: "PROFILE", icon: "person.crop.circle") {
            VStack(alignment: .leading, spacing: 9) {
                VeilField("Display name", icon: "person.crop.circle", text: $editDisplayName)
                VeilField("Username", icon: "at", text: $editUsername)
                    .onChange(of: editUsername) { value in
                        let cleaned = value.lowercased()
                            .filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }
                        if cleaned != value { editUsername = String(cleaned.prefix(32)) }
                    }
                Text("Display names can change anytime. Usernames can change once every 7 days.")
                    .font(.system(size: 9, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
                if let profileError {
                    Text(profileError)
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(VeilTheme.danger)
                }
                if profileSaved {
                    Text("Profile saved.")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(VeilTheme.mint)
                }
                HStack {
                    Spacer()
                    Button {
                        Task {
                            profileError = nil
                            profileSaved = false
                            if !display.isEmpty, display.count < 2 {
                                profileError = "Display name needs at least 2 characters."
                                return
                            }
                            if !handle.isEmpty, handle.count < 3 {
                                profileError = "Username needs at least 3 characters."
                                return
                            }
                            if !handle.isEmpty, !handle.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }) {
                                profileError = "Usernames can use letters, numbers, dots and underscores."
                                return
                            }
                            profileBusy = true
                            do {
                                try await model.updateProfile(
                                    displayName: display.isEmpty ? nil : display,
                                    username: handle.isEmpty ? nil : handle
                                )
                                profileSaved = true
                            } catch {
                                profileError = error.localizedDescription
                            }
                            profileBusy = false
                        }
                    } label: {
                        if profileBusy { ProgressView().controlSize(.small) } else { Text("Save") }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(VeilTheme.violet)
                    .disabled(profileBusy || !dirty)
                }
            }
        }
    }

    private var security: some View {
        settingsCard(title: "SECURITY", icon: "key.fill") {
            VStack(alignment: .leading, spacing: 9) {
                VeilField("Current password", icon: "lock", text: $oldPassword, secure: true)
                VeilField("New password", icon: "lock.rotation", text: $newPassword, secure: true)
                VeilField("Confirm new password", icon: "lock.rotation", text: $confirmPassword, secure: true)
                if let passwordError {
                    Text(passwordError)
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(VeilTheme.danger)
                }
                if passwordSaved {
                    Text("Password changed. Other devices were signed out.")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(VeilTheme.mint)
                }
                HStack {
                    Spacer()
                    Button {
                        Task {
                            guard !oldPassword.isEmpty else {
                                passwordError = "Enter your current password."
                                return
                            }
                            guard newPassword.count >= 8 else {
                                passwordError = "New password needs at least 8 characters."
                                return
                            }
                            guard newPassword == confirmPassword else {
                                passwordError = "The new passwords do not match."
                                return
                            }
                            guard newPassword != oldPassword else {
                                passwordError = "Choose a different password."
                                return
                            }
                            passwordBusy = true
                            passwordError = nil
                            passwordSaved = false
                            do {
                                try await model.changePassword(oldPassword: oldPassword, newPassword: newPassword)
                                oldPassword = ""
                                newPassword = ""
                                confirmPassword = ""
                                passwordSaved = true
                            } catch {
                                passwordError = error.localizedDescription
                            }
                            passwordBusy = false
                        }
                    } label: {
                        if passwordBusy { ProgressView().controlSize(.small) } else { Text("Change password") }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(VeilTheme.violet)
                    .disabled(passwordBusy)
                }
            }
        }
    }

    private var notifications: some View {
        settingsCard(title: "NOTIFICATIONS", icon: "bell") {
            VStack(spacing: 8) {
                Toggle(isOn: $notifyMessages) {
                    HStack(spacing: 9) {
                        Image(systemName: "message.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(VeilTheme.violet)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Message notifications").font(.system(.subheadline, design: .rounded))
                            Text("Alert me about new messages")
                                .font(.system(size: 9, design: .rounded))
                                .foregroundStyle(VeilTheme.muted)
                        }
                    }
                }
                .toggleStyle(.switch)
                .tint(VeilTheme.violet)
                .accessibilityIdentifier("notify-messages")
                .onChange(of: notifyMessages) { enabled in
                    if enabled { VeilNotifications.requestPermission() }
                }

                Toggle(isOn: $notifyCalls) {
                    HStack(spacing: 9) {
                        Image(systemName: "phone.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(VeilTheme.violet)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Call notifications").font(.system(.subheadline, design: .rounded))
                            Text("Alert me about incoming calls")
                                .font(.system(size: 9, design: .rounded))
                                .foregroundStyle(VeilTheme.muted)
                        }
                    }
                }
                .toggleStyle(.switch)
                .tint(VeilTheme.violet)
                .accessibilityIdentifier("notify-calls")
                .onChange(of: notifyCalls) { enabled in
                    if enabled { VeilNotifications.requestPermission() }
                }

                Toggle(isOn: $phoneCalls) {
                    HStack(spacing: 9) {
                        Image(systemName: "phone.arrow.up.right")
                            .font(.system(size: 12))
                            .foregroundStyle(VeilTheme.violet)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Use phone dialer for calls").font(.system(.subheadline, design: .rounded))
                            Text("Audio calls to numeric usernames use the system Phone app")
                                .font(.system(size: 9, design: .rounded))
                                .foregroundStyle(VeilTheme.muted)
                        }
                    }
                }
                .toggleStyle(.switch)
                .tint(VeilTheme.violet)
                .accessibilityIdentifier("phone-calls")

                Toggle(isOn: $notifySound) {
                    HStack(spacing: 9) {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(VeilTheme.violet)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Notification sound").font(.system(.subheadline, design: .rounded))
                            Text("Play a sound with alerts")
                                .font(.system(size: 9, design: .rounded))
                                .foregroundStyle(VeilTheme.muted)
                        }
                    }
                }
                .toggleStyle(.switch)
                .tint(VeilTheme.violet)

                VStack(alignment: .leading, spacing: 6) {
                    VeilField("ntfy / Bark relay URL", icon: "paperplane", text: $pushRelay)
                        .task(id: pushRelay) {
                            // Debounce typing; only the finished URL is valid.
                            try? await Task.sleep(nanoseconds: 700_000_000)
                            guard !Task.isCancelled else { return }
                            await model.registerPushRelay(pushRelay)
                        }
                    Text("Paste an ntfy topic URL (https://ntfy.sh/your-topic) or a Bark URL. This delivers alerts even when Veil is force-quit.")
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                    if !model.pushStatus.isEmpty {
                        Text(model.pushStatus)
                            .font(.system(size: 9, design: .rounded))
                            .foregroundStyle(VeilTheme.violet)
                    }
                }
                .padding(.top, 4)
            }
            .foregroundStyle(VeilTheme.text)
        }
    }

    private var performance: some View {
        settingsCard(title: "PERFORMANCE", icon: "speedometer") {
            VStack(alignment: .leading, spacing: 12) {
                performancePicker(
                    title: "Call and video quality",
                    detail: "Capture changes apply on the next call; bitrate updates live",
                    selection: $callQuality
                )
                performancePicker(
                    title: "Screen-sharing quality",
                    detail: "Applies the next time you start sharing",
                    selection: $screenQuality
                )
                VStack(alignment: .leading, spacing: 5) {
                    Text("Performance preference")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(VeilTheme.text)
                    Picker("Performance preference", selection: $performanceMode) {
                        ForEach(VeilPerformanceMode.allCases, id: \.rawValue) { mode in
                            Text(mode.title).tag(mode.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("Balanced is recommended. Performance lowers capture cost on older devices; Quality spends more bandwidth when available.")
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                }
            }
            .onChange(of: callQuality) { _ in model.applyPerformanceSettings() }
            .onChange(of: screenQuality) { _ in model.applyPerformanceSettings() }
            .onChange(of: performanceMode) { _ in model.applyPerformanceSettings() }
        }
    }

    private func performancePicker(title: String, detail: String, selection: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(VeilTheme.text)
                    Text(detail)
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                }
                Spacer()
                Picker(title, selection: selection) {
                    ForEach(VeilCallQuality.allCases, id: \.rawValue) { quality in
                        Text(quality.title).tag(quality.rawValue)
                    }
                }
                .pickerStyle(.menu)
                .tint(VeilTheme.violet)
            }
        }
    }

    private var connection: some View {
        settingsCard(title: "CONNECTION", icon: "lock.shield") {
            HStack(spacing: 8) {
                Circle()
                    .fill(model.realtimeConnected ? VeilTheme.mint : VeilTheme.muted)
                    .frame(width: 7, height: 7)
                Text(model.realtimeConnected ? "Connected to Veil" : "Reconnecting to Veil")
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(VeilTheme.text)
                Spacer()
                Image(systemName: "checkmark.shield.fill")
                    .foregroundStyle(VeilTheme.mint.opacity(0.85))
            }
        }
    }

    private func uploadAvatar(_ item: PhotosPickerItem) async {
        avatarBusy = true
        avatarError = nil
        defer {
            avatarBusy = false
            avatarItem = nil
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self), !data.isEmpty else {
                throw NSError(domain: "Veil", code: 1, userInfo: [NSLocalizedDescriptionKey: "That photo could not be read."])
            }
            let type = item.supportedContentTypes.first
            let mime = type?.preferredMIMEType ?? "image/jpeg"
            let ext = type?.preferredFilenameExtension ?? "jpg"
            try await model.uploadAvatar(data: data, filename: "avatar.\(ext)", mime: mime)
        } catch {
            avatarError = error.localizedDescription
        }
    }

    private var about: some View {
        settingsCard(title: "ABOUT", icon: "sparkles") {
            VStack(alignment: .leading, spacing: 4) {
                Text("Veil for Apple")
                    .font(.system(.caption, design: .rounded, weight: .medium))
                    .foregroundStyle(VeilTheme.text)
                Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—") · build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—")")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
                Text("Native SwiftUI · shared Rust core")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(VeilTheme.muted.opacity(0.75))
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
