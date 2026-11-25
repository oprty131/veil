import SwiftUI
import VeilCore

@MainActor
public struct RootView: View {
    @StateObject private var model = AppModel()

    public init() {}

    public var body: some View {
        ZStack {
            VeilBackdrop()
            content
        }
        .environmentObject(model)
        .preferredColorScheme(.dark)
        .tint(VeilTheme.violet)
        .alert("Veil", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.clearError() } }
        )) {
            Button("OK") { model.clearError() }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            VStack(spacing: 18) {
                VeilLogo(size: 64)
                ProgressView().tint(VeilTheme.violet)
                Text("Opening Veil")
                    .font(.system(.footnote, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
            }
        case .signedOut:
            AuthView()
        case .ready:
            ZStack {
                ChatShellView()
                if model.callStatus != "idle" || model.activeCall != nil {
                    CallView()
                        .environmentObject(model)
                        .zIndex(2)
                }
                if model.incomingCall != nil {
                    IncomingCallView()
                        .environmentObject(model)
                        .zIndex(3)
                }
            }
        case .failed(let message):
            VStack(spacing: 16) {
                VeilLogo(size: 58)
                Text("Veil could not start")
                    .font(.system(.title2, design: .rounded, weight: .semibold))
                    .foregroundStyle(VeilTheme.text)
                Text(message)
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                Text("Build the Rust core with native/build-apple.sh, then rebuild the app.")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(VeilTheme.muted.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            .padding(40)
        }
    }
}
