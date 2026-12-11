import SwiftUI
import VeilCore

@MainActor
public struct RootView: View {
    @StateObject private var model = AppModel.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var knownJoined: Set<String> = []
    @State private var soundCallId: String?

    public init() {}

    public var body: some View {
        ZStack {
            VeilBackdrop()
            content
        }
        .environmentObject(model)
        .preferredColorScheme(.dark)
        .onAppear {
            model.setAppActive(scenePhase == .active)
            InteractionSounds.prepare()
        }
        .onChange(of: scenePhase) { phase in
            let wasInactive = !model.isAppActive
            model.setAppActive(phase == .active)
            if phase == .active, wasInactive { model.appBecameActive() }
        }
        .onChange(of: model.activeCall?.id) { _ in evaluateJoinSound() }
        .onChange(of: model.activeCall?.status) { _ in evaluateJoinSound() }
        .onChange(of: model.activeCall?.participants) { _ in evaluateJoinSound() }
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

    /// One chime per genuine join transition. Existing participants are seeded
    /// when a room first appears (or is restored after a relaunch), so a
    /// refresh can never replay the chime for someone who was already there.
    private func evaluateJoinSound() {
        guard let call = model.activeCall else {
            knownJoined = []
            soundCallId = nil
            return
        }
        let joined = Set(call.participants.filter { $0.state == "joined" }.map(\.userId))
        if soundCallId != call.id {
            soundCallId = call.id
            knownJoined = joined
            return
        }
        let newcomers = joined.subtracting(knownJoined)
        knownJoined = joined
        guard call.status == "active", !newcomers.isEmpty else { return }
        InteractionSounds.joined()
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            VeilLoadingDots()
        case .signedOut:
            AuthView()
        case .ready:
            ZStack {
                ChatShellView()
                if let banner = model.inAppBanner {
                    InAppBannerView(banner: banner)
                        .id(banner.id)
                        .environmentObject(model)
                        .zIndex(1)
                }
                if let call = model.activeCall {
                    // Keep the call surface mounted while minimized. Tearing
                    // down the WebRTC video views on the chevron tap could
                    // release a renderer while a physical device was still
                    // drawing into it, which crashed iOS. Hiding it keeps the
                    // media pipeline stable for the floating PFP.
                    CallView()
                        .id(call.id)
                        .opacity(model.callMinimized ? 0 : 1)
                        .allowsHitTesting(!model.callMinimized)
                        .accessibilityHidden(model.callMinimized)
                        .environmentObject(model)
                        .zIndex(model.callMinimized ? 0 : 2)
                    if model.callMinimized {
                        OngoingCallBubble()
                            .environmentObject(model)
                            .transition(.scale(scale: 0.86, anchor: .bottomTrailing)
                                .combined(with: .opacity))
                            .zIndex(3)
                    }
                }
                if model.incomingCall != nil {
                    IncomingCallView()
                        .transition(.opacity.combined(with: .scale(scale: 1.03)))
                        .zIndex(3)
                }
            }
            .animation(.spring(response: 0.42, dampingFraction: 0.86), value: model.activeCall?.id)
            .animation(.spring(response: 0.38, dampingFraction: 0.84), value: model.callMinimized)
            .animation(.spring(response: 0.38, dampingFraction: 0.86), value: model.incomingCall?.id)
            .animation(.spring(response: 0.35, dampingFraction: 0.86), value: model.inAppBanner?.id)
        case .failed(let message):
            VStack(spacing: 16) {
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

/// Three softly glowing dots that breathe in sequence while the core boots.
struct VeilLoadingDots: View {
    @State private var animate = false

    private let colors: [Color] = [VeilTheme.violet, VeilTheme.violet.opacity(0.6), VeilTheme.violet.opacity(0.32)]

    var body: some View {
        HStack(spacing: 11) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(colors[index])
                    .frame(width: 9, height: 9)
                    .shadow(color: colors[index].opacity(0.55), radius: animate ? 8 : 2)
                    .scaleEffect(animate ? 1.0 : 0.55)
                    .offset(y: animate ? -4 : 4)
                    .opacity(animate ? 1 : 0.45)
                    .animation(
                        .easeInOut(duration: 0.72)
                        .repeatForever(autoreverses: true)
                        .delay(Double(index) * 0.15),
                        value: animate
                    )
            }
        }
        .onAppear { animate = true }
        .accessibilityLabel("Opening Veil")
    }
}

struct InAppBannerView: View {
    @EnvironmentObject private var model: AppModel
    let banner: InAppBanner
    @State private var dragY: CGFloat = 0
    @State private var dragging = false

    var body: some View {
        VStack {
            HStack(spacing: 10) {
                AvatarView(name: banner.senderName, url: banner.avatarUrl, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(banner.senderName)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color(hex: 0xF2F3F5))
                        .lineLimit(1)
                    if let reply = banner.replyTo {
                        Text("↪ \(reply)")
                            .font(.system(size: 10, design: .rounded))
                            .foregroundStyle(Color(hex: 0xAAB4FF))
                            .lineLimit(1)
                    }
                    Text(banner.body)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Color(hex: 0xD5D8DC))
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(hex: 0x2B2D31), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.06), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .offset(y: dragY)
            .rotationEffect(.degrees(Double(dragY / 30.0)), anchor: .top)
            .opacity(1 - min(abs(dragY) / 220.0, 0.7))
            .animation(dragging ? .linear(duration: 0.04) : .spring(response: 0.34, dampingFraction: 0.82), value: dragY)
            .onTapGesture {
                if !dragging, abs(dragY) < 3 { model.openInAppBanner() }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        dragging = true
                        dragY = value.translation.height
                    }
                    .onEnded { value in
                        dragging = false
                        let projected = value.predictedEndTranslation.height
                        if abs(projected) > 80 || abs(value.translation.height) > 48 {
                            withAnimation(.easeIn(duration: 0.16)) {
                                dragY = value.translation.height < 0 ? -240 : 240
                            }
                            model.dismissInAppBanner()
                        } else {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) { dragY = 0 }
                        }
                    }
            )
            .padding(.horizontal, 12)
            .padding(.top, 8)
            Spacer()
        }
        .transition(.move(edge: .top).combined(with: .opacity))
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: banner.id)
    }
}
