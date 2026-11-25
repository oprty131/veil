import SwiftUI
import VeilCore

private enum AuthMode: String, CaseIterable {
    case signIn = "Sign in"
    case signUp = "Create account"
}

struct AuthView: View {
    @EnvironmentObject private var model: AppModel
    @State private var mode: AuthMode = .signIn
    @State private var username = ""
    @State private var password = ""
    @State private var displayName = ""
    @State private var showServer = false
    @State private var localError: String?
    @FocusState private var focus: Field?

    private enum Field { case username, password, displayName }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Spacer(minLength: 46)
                brand
                Spacer(minLength: 30)
                card
                Spacer(minLength: 40)
            }
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
        }
        .scrollIndicators(.hidden)
    }

    private var brand: some View {
        VStack(spacing: 18) {
            VeilLogo(size: 76)
            VStack(spacing: 7) {
                Text("Veil")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(VeilTheme.text)
                    .tracking(-0.8)
                Text("Private conversations, kept close.")
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
            }
        }
    }

    private var card: some View {
        VStack(spacing: 16) {
            HStack(spacing: 4) {
                ForEach(AuthMode.allCases, id: \.self) { item in
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            mode = item
                            localError = nil
                        }
                    } label: {
                        Text(item.rawValue)
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                            .foregroundStyle(mode == item ? VeilTheme.text : VeilTheme.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                mode == item ? VeilTheme.elevated : Color.clear,
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(Color.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(VeilTheme.border, lineWidth: 1))

            if mode == .signUp {
                VeilField("Display name", icon: "person.text.rectangle", text: $displayName)
                    .focused($focus, equals: .displayName)
            }

            VeilField("Username", icon: "at", text: $username)
                .focused($focus, equals: .username)
                .onSubmit { focus = .password }

            VeilField("Password", icon: "lock", text: $password, secure: true)
                .focused($focus, equals: .password)
                .onSubmit { submit() }

            if let localError {
                Text(localError)
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(VeilTheme.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button(action: submit) {
                HStack(spacing: 8) {
                    if model.phase == .loading {
                        ProgressView().controlSize(.small).tint(Color(hex: 0x0B0714))
                    }
                    Text(mode == .signIn ? "Enter Veil" : "Create your Veil")
                }
            }
            .buttonStyle(VeilPrimaryButtonStyle())
            .disabled(model.phase == .loading)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) { showServer.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "server.rack")
                    Text("Self-hosted server")
                    Image(systemName: showServer ? "chevron.up" : "chevron.down")
                }
                .font(.system(.caption, design: .rounded, weight: .medium))
                .foregroundStyle(VeilTheme.muted)
            }
            .buttonStyle(.plain)

            if showServer {
                VStack(alignment: .leading, spacing: 8) {
                    Text("SERVER URL")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .tracking(1.1)
                        .foregroundStyle(VeilTheme.muted)
                    TextField("https://veil.example.com", text: $model.serverURL)
                        .textFieldStyle(.plain)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(VeilTheme.text)
                        .padding(11)
                        .background(VeilTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(VeilTheme.border))
                    Text("Use http://localhost:8080 on the simulator, or http://<LAN-IP>:8080 on a device.")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(VeilTheme.muted.opacity(0.8))
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(22)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .background(VeilTheme.panel.opacity(0.72), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 34, y: 18)
    }

    private func submit() {
        localError = nil
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { localError = "Choose a username."; return }
        guard password.count >= 8 else { localError = "Passwords need at least 8 characters."; return }
        if mode == .signUp {
            let display = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !display.isEmpty else { localError = "Add a display name."; return }
            Task { await model.register(username: name, password: password, displayName: display) }
        } else {
            Task { await model.login(username: name, password: password) }
        }
    }
}
