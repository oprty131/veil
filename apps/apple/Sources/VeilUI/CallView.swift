import Foundation
import SwiftUI
import Combine
import LiveKitWebRTC
import QuartzCore
#if os(iOS)
import ReplayKit
#endif
import VeilCore

struct CallView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openURL) private var openURL
    @State private var deafened = false
    @State private var showNonVideo = true
    @State private var showMyCamera = true
    @State private var showCallMenu = false
    @State private var showBroadcastPicker = false
    @State private var showDock = true
    @State private var screenFullscreen = false
    @State private var now = Date()
    @State private var invitedSince: Date?
    @State private var menuDrag = 0.0
    @State private var lastCallRefresh = Date.distantPast

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    /// Always resolve the call's own conversation. The user may have opened a
    /// different DM after minimizing; using `selectedConversation` showed the
    /// wrong avatar/name (or an empty screen) when they came back.
    private var callConversation: Conversation? {
        guard let id = model.activeCall?.conversationId else { return model.selectedConversation }
        return model.conversations.first { $0.id == id }
    }
    private var title: String { callConversation?.displayTitle(me: model.me) ?? "Veil call" }
    private var peer: User? { callConversation?.peer(me: model.me) }
    private var connected: Bool { model.callStatus == "connected" }
    private var remoteState: String? {
        guard let me = model.me, let call = model.activeCall else { return nil }
        let others = call.participants.filter { $0.userId != me }
        // A group room can contain several rows; any genuinely joined peer is
        // authoritative. Falling back to the first row used to show "alone"
        // when the first other participant was invited but another was live.
        if others.contains(where: { $0.state == "joined" }) { return "joined" }
        return others.first?.state
    }
    private var remoteParticipantJoined: Bool {
        // Media already flowing is proof of presence even if the participant
        // row is briefly stale (a missed call.state frame or a late SFU join).
        if !model.callController.remoteVideoTracks.isEmpty || model.callController.hasRemoteAudio {
            return true
        }
        if let state = remoteState { return state == "joined" }
        return false
    }
    /// Media presence, not the server's "accepted" flag, restores the PFP
    /// colour. This avoids showing full colour while the peer's connection is
    /// still being established.
    private var remoteMediaConnected: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["VEIL_UITEST_CALL_JOINED"] == "1" { return true }
        #endif
        guard remoteParticipantJoined else { return false }
        if !model.callController.remoteVideoTracks.isEmpty { return true }
        return model.callController.hasRemoteAudio
    }
    private var remoteLeft: Bool {
        remoteState == "left" || remoteState == "declined" || remoteState == "missed"
    }
    private var participantCount: Int {
        guard let call = model.activeCall else { return 1 }
        return max(1, call.participants.filter { $0.state == "joined" }.count)
    }
    private var remoteScreen: LKRTCVideoTrack? {
        guard model.callController.remoteScreenSharing else { return nil }
        return model.callController.remoteVideoTracks.first(where: { isScreenEntry($0) })?.1
    }

    private var started: Date? {
        let value = model.activeCall?.startedAt ?? model.activeCall?.createdAt
        guard let value else { return nil }
        return ISO8601DateFormatter().date(from: value)
    }
    private var elapsed: Int {
        guard let started else { return 0 }
        return max(0, Int(now.timeIntervalSince(started)))
    }
    /// A departed participant is reflected immediately. Someone who is still
    /// invited gets the ring treatment for a few seconds before the "alone"
    /// state, so a late join is never contradicted by a premature message.
    private var alone: Bool {
        guard connected, !remoteParticipantJoined else { return false }
        if remoteLeft { return true }
        // Measure the grace from when this invitation actually started. A
        // re-invite into a long-running room must not show "alone" immediately
        // just because the room itself is old.
        guard remoteState == "invited" else { return false }
        let since = invitedSince ?? started ?? Date()
        return now.timeIntervalSince(since) >= 10
    }

    var body: some View {
        let _ = model.callRevision
        let remote = model.callController.remoteVideoTracks
        ZStack {
            Color(red: 0.055, green: 0.059, blue: 0.071).ignoresSafeArea()
            VStack(spacing: 0) {
                header
                connectionBanner
                if model.screenSharing {
                    Text("Sharing screen")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color(hex: 0x100A1C))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(VeilTheme.mint, in: Capsule())
                        .padding(.bottom, 6)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
                stage(remote: remote)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
            }
            .opacity(showCallMenu ? 0 : 1)
            .allowsHitTesting(!showCallMenu)
            .animation(.easeInOut(duration: 0.18), value: showCallMenu)
            if showCallMenu {
                menuOverlay
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(6)
            }
            if screenFullscreen, let screen = remoteScreen {
                ScreenFullscreenView(
                    track: screen,
                    title: "\(peer?.displayName ?? title) is sharing",
                    onClose: { withAnimation(.easeInOut(duration: 0.18)) { screenFullscreen = false } }
                )
                .transition(.opacity)
                .zIndex(8)
            }
        }
        .onChange(of: remoteScreen == nil) { missing in
            if missing { screenFullscreen = false }
        }
        .onChange(of: remoteState) { state in
            invitedSince = state == "invited" ? Date() : nil
        }
        .onAppear {
            if remoteState == "invited", invitedSince == nil { invitedSince = Date() }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.88), value: showCallMenu)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if showDock, !showCallMenu {
                dock
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.88), value: showDock)
        .animation(.easeInOut(duration: 0.18), value: model.screenSharing)
        .animation(.spring(response: 0.5, dampingFraction: 0.84), value: remoteMediaConnected)
        .animation(.spring(response: 0.5, dampingFraction: 0.86), value: alone)
        .animation(.easeInOut(duration: 0.22), value: model.callStatus)
        .onReceive(ticker) { value in
            now = value
            if value.timeIntervalSince(lastCallRefresh) >= 4 {
                lastCallRefresh = value
                model.refreshCallSummary()
            }
        }
        .onChange(of: model.screenSharing) { sharing in
            if sharing { showBroadcastPicker = true }
        }
        .veilBroadcastPicker(isPresented: $showBroadcastPicker, model: model)
    }

    private var menuOverlay: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.42)
                .ignoresSafeArea()
                .onTapGesture(perform: dismissMenu)
            GeometryReader { proxy in
                VStack(spacing: 0) {
                    ZStack {
                        Capsule()
                            .fill(Color.white.opacity(0.38))
                            .frame(width: 34, height: 4)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 9)
                            .padding(.bottom, 4)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture()
                                    .onChanged { value in
                                        menuDrag = max(0, value.translation.height)
                                    }
                                    .onEnded { value in
                                        if value.translation.height > 80 {
                                            dismissMenu()
                                        } else {
                                            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                                menuDrag = 0
                                            }
                                        }
                                    }
                            )
                        HStack {
                            Spacer()
                            Button(action: dismissMenu) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(Color(hex: 0xB5BAC1))
                                    .frame(width: 28, height: 28)
                                    .background(Color.white.opacity(0.06), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Close call menu")
                            .accessibilityIdentifier("call-menu-close")
                            .padding(.trailing, 14)
                            .padding(.top, 6)
                        }
                    }
                    CallMenuSheet(
                        deafened: $deafened,
                        showNonVideo: $showNonVideo,
                        showMyCamera: $showMyCamera
                    )
                    .environmentObject(model)
                }
                .frame(height: proxy.size.height * 0.98)
                .background(Color(hex: 0x1E1F22))
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .offset(y: menuDrag)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
    }

    private func dismissMenu() {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.9)) {
            showCallMenu = false
            menuDrag = 0
        }
        showDock = true
    }

    @ViewBuilder
    private var connectionBanner: some View {
        if model.callStatus == "failed" {
            HStack(spacing: 9) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(hex: 0xFF9AA2))
                Text(model.callError ?? "The call dropped.")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(Color(hex: 0xF2F3F5))
                    .lineLimit(2)
                Spacer(minLength: 6)
                Button("Reconnect") { Task { await model.retryCall() } }
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(hex: 0xAAB4FF))
                    .accessibilityIdentifier("call-reconnect-button")
                Button("Leave") { Task { await model.endCall() } }
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(hex: 0xFF9AA2))
                    .accessibilityIdentifier("call-leave-button")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(hex: 0xF23F43).opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color(hex: 0xF23F43).opacity(0.25), lineWidth: 1))
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
            .transition(.opacity.combined(with: .move(edge: .top)))
        } else if model.callStatus == "reconnecting" {
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini).tint(Color(hex: 0xAAB4FF))
                Text("Connecting…")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(Color(hex: 0xD5D8DC))
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color(hex: 0x5865F2).opacity(0.14), in: Capsule())
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
            .transition(.opacity.combined(with: .move(edge: .top)))
        } else if model.callStatus == "connecting" || model.callStatus == "starting" {
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini).tint(Color(hex: 0xAAB4FF))
                Text(model.activeCall?.status == "ringing" ? "Ringing…" : "Connecting…")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(Color(hex: 0xB5BAC1))
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 4)
        } else if let error = model.callError {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(hex: 0xFFB35C))
                Text(error)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Color(hex: 0xD5D8DC))
                    .lineLimit(2)
                Spacer(minLength: 4)
                Button { model.clearCallError() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color(hex: 0xB5BAC1))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color(hex: 0xFFB35C).opacity(0.10), in: Capsule())
            .padding(.horizontal, 14)
            .padding(.bottom, 5)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            callCircleButton("chevron.down", label: "Minimize call") {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.88)) {
                    model.callMinimized = true
                }
            }
            .accessibilityIdentifier("call-minimize-button")
            Button {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) { showCallMenu = true }
            } label: {
                HStack(spacing: 7) {
                    ZStack(alignment: .leading) {
                        ZStack(alignment: .bottomTrailing) {
                            AvatarView(name: peer?.displayName ?? title, url: peer?.avatarUrl, size: 23)
                                .overlay(Circle().stroke(Color(hex: 0x17181C), lineWidth: 1))
                                .saturation(remoteMediaConnected ? 1 : 0)
                                .animation(.easeInOut(duration: 0.45), value: remoteMediaConnected)
                            if remoteParticipantJoined {
                                Circle()
                                    .fill(Color(hex: 0x23A55A))
                                    .frame(width: 7, height: 7)
                                    .overlay(Circle().stroke(Color(hex: 0x17181C), lineWidth: 1.5))
                            }
                        }
                        if let me = model.currentUser {
                            AvatarView(name: me.displayName, url: me.avatarUrl, size: 23)
                                .overlay(Circle().stroke(Color(hex: 0x17181C), lineWidth: 1))
                                .offset(x: 12)
                        }
                    }
                    .frame(width: 39, alignment: .leading)
                    Text("\(participantCount)")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color(hex: 0xF2F3F5))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(hex: 0xB5BAC1))
                    if connected, elapsed > 0 {
                        Text(clock(elapsed))
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(Color(hex: 0xB5BAC1))
                            .monospacedDigit()
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.075), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("call-menu-button")
            Spacer(minLength: 0)
            callCircleButton(deafened ? "speaker.slash.fill" : "speaker.wave.2.fill",
                             label: deafened ? "Undeafen" : "Deafen") {
                setDeafened(!deafened)
            }
            callCircleButton("bubble.left.fill", label: "Open call chat") {
                if let id = model.activeCall?.conversationId {
                    model.callMinimized = true
                    Task { await model.openConversation(id: id) }
                }
            }
            .accessibilityIdentifier("call-chat-button")
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    private func isScreenTrack(_ track: LKRTCVideoTrack) -> Bool {
        track.trackId.lowercased().contains("screen")
    }

    private func isScreenEntry(_ entry: (String, LKRTCVideoTrack)) -> Bool {
        entry.0 == "Screen share" || isScreenTrack(entry.1)
    }

    @ViewBuilder
    private func stage(remote: [(String, LKRTCVideoTrack)]) -> some View {
        if alone {
            aloneStage
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
        } else {
            let screen = model.callController.remoteScreenSharing
                ? remote.first(where: { isScreenEntry($0) })
                : nil
            let camera = remote.first(where: { !isScreenEntry($0) })
            VStack(spacing: 9) {
                if let screen {
                    ScreenShareTile(
                        title: "\(peer?.displayName ?? title) is sharing",
                        video: screen.1,
                        camera: camera?.1,
                        cameraName: peer?.displayName ?? title,
                        onTap: { withAnimation(.easeInOut(duration: 0.18)) { screenFullscreen = true } }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    CallTile(
                        name: model.currentUser?.displayName ?? "You",
                        avatarURL: model.currentUser?.avatarUrl,
                        video: showMyCamera ? model.callController.localCameraTrack : nil,
                        joined: true,
                        isSelf: true,
                        micMuted: !model.micEnabled,
                        subtitle: nil,
                        mirror: true,
                        onTap: toggleDock
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    CallTile(
                        name: peer?.displayName ?? title,
                        avatarURL: peer?.avatarUrl,
                        video: remoteMediaConnected ? camera?.1 : nil,
                        joined: remoteMediaConnected,
                        isSelf: false,
                        serverJoined: remoteParticipantJoined,
                        micMuted: false,
                        subtitle: nil,
                        onTap: toggleDock
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    CallTile(
                        name: model.currentUser?.displayName ?? "You",
                        avatarURL: model.currentUser?.avatarUrl,
                        video: showMyCamera ? model.callController.localCameraTrack : nil,
                        joined: true,
                        isSelf: true,
                        micMuted: !model.micEnabled,
                        subtitle: nil,
                        mirror: true,
                        onTap: toggleDock
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private var aloneStage: some View {
        VStack(spacing: 0) {
            CallTile(
                name: model.currentUser?.displayName ?? "You",
                avatarURL: model.currentUser?.avatarUrl,
                video: showMyCamera ? model.callController.localCameraTrack : nil,
                joined: true,
                isSelf: true,
                micMuted: !model.micEnabled,
                subtitle: nil,
                mirror: true,
                onTap: toggleDock
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Spacer(minLength: 16)
            HStack(spacing: 22) {
                AvatarView(name: model.currentUser?.displayName ?? "You",
                           url: model.currentUser?.avatarUrl, size: 68)
                AvatarView(name: peer?.displayName ?? title, url: peer?.avatarUrl, size: 68)
                    .saturation(0)
            }
            .padding(.bottom, 22)
            Text("You're alone in this call.")
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(Color(hex: 0xF2F3F5))
                .multilineTextAlignment(.center)
            Text("\(peer?.displayName ?? title) can still join anytime while you are here.")
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(Color(hex: 0xB5BAC1))
                .multilineTextAlignment(.center)
                .padding(.top, 5)
            Spacer(minLength: 20)
        }
    }

    private var dock: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.white.opacity(0.35))
                .frame(width: 34, height: 4)
                .padding(.top, 6)
                .padding(.bottom, 7)
            CallDock(
                micEnabled: model.micEnabled,
                cameraEnabled: model.cameraEnabled,
                screenSharing: model.screenSharing,
                deafened: deafened,
                onToggleMic: { model.toggleMicrophone() },
                onToggleCamera: { model.toggleCamera() },
                onToggleDeafen: { setDeafened(!deafened) },
                onToggleScreenShare: { model.toggleScreenShare() },
                onEndCall: { Task { await model.endCall() } }
            )
        }
        .background(Color(hex: 0x17181C), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .stroke(Color.white.opacity(0.045), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .gesture(
            DragGesture(minimumDistance: 12)
                .onEnded { value in
                    if value.translation.height < -24 { showCallMenu = true }
                    else if value.translation.height > 24 { withAnimation { showDock = false } }
                }
        )
    }

    private func toggleDock() {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.88)) { showDock.toggle() }
    }

    private func setDeafened(_ value: Bool) {
        guard value != deafened else { return }
        deafened = value
        if value, model.micEnabled { model.toggleMicrophone() }
    }

    private func callCircleButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color(hex: 0xF2F3F5))
                .frame(width: 38, height: 38)
                .background(Color.white.opacity(0.075), in: Circle())
        }
        .buttonStyle(ScaleButtonStyle())
        .accessibilityLabel(label)
    }

    private func clock(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

private struct ScreenShareTile: View {
    let title: String
    let video: LKRTCVideoTrack
    let camera: LKRTCVideoTrack?
    let cameraName: String
    let onTap: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ZStack {
                Color(hex: 0x17191D)
                VeilVideoView(track: video)
            }
            VStack {
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.on.rectangle")
                        .font(.system(size: 11, weight: .semibold))
                    Text(title)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.42), in: Capsule())
                .padding(.bottom, 12)
            }
            if let camera {
                VStack(spacing: 4) {
                    VeilVideoView(track: camera)
                        .frame(width: 108, height: 156)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    Text(cameraName)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.48), in: Capsule())
                }
                .padding(10)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture(perform: onTap)
    }
}

private struct ScreenFullscreenView: View {
    let track: LKRTCVideoTrack
    let title: String
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VeilVideoView(track: track)
                .ignoresSafeArea()
            VStack {
                HStack {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.black.opacity(0.52), in: Capsule())
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(.black.opacity(0.52), in: Circle())
                    }
                    .buttonStyle(ScaleButtonStyle())
                    .accessibilityLabel("Exit fullscreen")
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                Spacer()
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onClose)
    }
}

private struct ScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

private struct CallTile: View {
    let name: String
    let avatarURL: String?
    let video: LKRTCVideoTrack?
    let joined: Bool
    let isSelf: Bool
    var serverJoined = false
    let micMuted: Bool
    let subtitle: String?
    var mirror = false
    let onTap: () -> Void

    private var hue: Double { Double(VeilFormat.hue(name)) / 360 }
    private var bright: Bool { joined || isSelf }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(hue: hue, saturation: bright ? 0.30 : 0.05, brightness: bright ? 0.52 : 0.25),
                    Color(hue: hue, saturation: bright ? 0.34 : 0.04, brightness: bright ? 0.32 : 0.15),
                ],
                startPoint: .top, endPoint: .bottom
            )
            if let video {
                VeilVideoView(track: video, mirror: mirror)
            } else {
                if !isSelf && !joined {
                    PulsingCallRing()
                        .frame(width: 126, height: 126)
                        .transition(.opacity.combined(with: .scale(scale: 1.08)))
                }
                AvatarView(name: name, url: avatarURL, size: 104)
                    .saturation(isSelf || joined ? 1 : 0)
                    .overlay {
                        if serverJoined {
                            Circle()
                                .stroke(Color(hex: 0x23A55A).opacity(0.9), lineWidth: 3)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if serverJoined {
                            Circle()
                                .fill(Color(hex: 0x23A55A))
                                .frame(width: 22, height: 22)
                                .overlay {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                                .overlay(Circle().stroke(Color(hex: 0x17181C), lineWidth: 2))
                                .offset(x: 6, y: 6)
                        }
                    }
                    .animation(.easeInOut(duration: 0.45), value: joined)
                    .animation(.easeInOut(duration: 0.45), value: isSelf)
                    .animation(.easeInOut(duration: 0.35), value: video != nil)
            }
            VStack {
                Spacer()
                HStack(spacing: 6) {
                    if micMuted {
                        Image(systemName: "mic.slash.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(hex: 0xFF7A85))
                    }
                    Text(name)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color(hex: 0xEDEEF0))
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 10, design: .rounded))
                            .foregroundStyle(Color(hex: 0xB5BAC1))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.36), in: Capsule())
                .padding(.bottom, 14)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture(perform: onTap)
    }
}

private struct PulsingCallRing: View {
    private var uiTest: Bool { ProcessInfo.processInfo.environment["VEIL_UITEST"] == "1" }

    var body: some View {
        if uiTest {
            Circle().stroke(Color.white.opacity(0.14), lineWidth: 2)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let pulse = 0.92 + 0.12 * (0.5 + 0.5 * Foundation.sin(t * 2.2))
                Circle()
                    .stroke(Color.white.opacity(0.10 + 0.10 * (0.5 + 0.5 * Foundation.sin(t * 2.2))), lineWidth: 2)
                    .scaleEffect(pulse)
            }
        }
    }
}

private struct CallDock: View {
    let micEnabled: Bool
    let cameraEnabled: Bool
    let screenSharing: Bool
    let deafened: Bool
    let onToggleMic: () -> Void
    let onToggleCamera: () -> Void
    let onToggleDeafen: () -> Void
    let onToggleScreenShare: () -> Void
    let onEndCall: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            dockButton(cameraEnabled ? "video.fill" : "video.slash.fill",
                       label: cameraEnabled ? "Turn camera off" : "Turn camera on",
                       action: onToggleCamera)
            dockButton(micEnabled ? "mic.fill" : "mic.slash.fill",
                       label: micEnabled ? "Mute microphone" : "Unmute microphone",
                       tint: micEnabled ? Color(hex: 0xF2F3F5) : Color(hex: 0xFF6B75),
                       background: micEnabled ? Color.clear : Color(hex: 0xF23F43).opacity(0.18),
                       action: onToggleMic)
            dockButton(screenSharing ? "rectangle.on.rectangle.slash" : "rectangle.on.rectangle",
                       label: screenSharing ? "Stop sharing screen" : "Share your screen",
                       tint: screenSharing ? Color(hex: 0xAAB4FF) : Color(hex: 0xF2F3F5),
                       background: screenSharing ? Color(hex: 0x5865F2).opacity(0.22) : Color.clear,
                       action: onToggleScreenShare)
            dockButton(deafened ? "speaker.slash.fill" : "speaker.wave.2.fill",
                       label: deafened ? "Undeafen" : "Deafen",
                       tint: deafened ? Color(hex: 0xAAB4FF) : Color(hex: 0xF2F3F5),
                       background: deafened ? Color(hex: 0x5865F2).opacity(0.22) : Color.clear,
                       action: onToggleDeafen)
            dockButton("phone.down.fill", label: "End call", filled: true, action: onEndCall)
        }
        .padding(9)
    }

    private func dockButton(_ icon: String,
                            label: String,
                            tint: Color = Color(hex: 0xF2F3F5),
                            background: Color = .clear,
                            filled: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(filled ? .white : tint)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(filled ? Color(hex: 0xF23F43) : background,
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(ScaleButtonStyle())
        .accessibilityLabel(label)
    }
}

/// The minimized call is not another full-width bar. It is the participant's
/// own avatar: tap to return to the room, drag to move it aside. Ending the
/// call lives on the conversation header's red call button, so the floating
/// avatar can never be mistaken for an incoming-call decline control.
struct OngoingCallBubble: View {
    @EnvironmentObject private var model: AppModel
    @State private var center: CGPoint?
    @State private var dragOrigin: CGPoint?
    @State private var didDrag = false
    @State private var suppressTap = false
    @State private var pulse = false
    @State private var lastRefresh = Date.distantPast
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private let avatarSize: CGFloat = 58
    private let clusterSize = CGSize(width: 68, height: 68)

    private var meUser: User? { model.currentUser }

    var body: some View {
        GeometryReader { proxy in
            let bounds = screenBounds(proxy)
            let current = clamped(center ?? defaultCenter(proxy), bounds, proxy)
            Button {
                if !suppressTap {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) {
                        model.callMinimized = false
                    }
                }
            } label: {
                ZStack {
                    Circle()
                        .stroke(Color(hex: 0x23A55A).opacity(0.35), lineWidth: 2)
                        .frame(width: avatarSize + 10, height: avatarSize + 10)
                        .scaleEffect(pulse ? 1.05 : 0.98)
                        .opacity(pulse ? 0.45 : 0.95)
                    AvatarView(name: meUser?.displayName ?? "You", url: meUser?.avatarUrl, size: avatarSize)
                        .overlay(Circle().stroke(Color(hex: 0x23A55A), lineWidth: 2.5))
                        .shadow(color: .black.opacity(0.38), radius: 14, y: 5)
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Image(systemName: model.callStatus == "reconnecting" ? "wifi" : "phone.fill")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 18, height: 18)
                                .background(
                                    model.callStatus == "reconnecting"
                                        ? Color(hex: 0xE0A340)
                                        : Color(hex: 0x23A55A),
                                    in: Circle()
                                )
                                .overlay(Circle().stroke(Color(hex: 0x17181C), lineWidth: 1.5))
                                .offset(x: 2, y: 2)
                        }
                    }
                    .frame(width: avatarSize + 4, height: avatarSize + 4)
                }
                .frame(width: avatarSize + 8, height: avatarSize + 8)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .simultaneousGesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        suppressTap = true
                        if dragOrigin == nil {
                            dragOrigin = current
                            didDrag = false
                        }
                        let movement = abs(value.translation.width) + abs(value.translation.height)
                        if movement > 4 { didDrag = true }
                        center = clamped(
                            CGPoint(
                                x: (dragOrigin?.x ?? current.x) + value.translation.width,
                                y: (dragOrigin?.y ?? current.y) + value.translation.height
                            ),
                            bounds,
                            proxy
                        )
                    }
                    .onEnded { _ in
                        let moved = didDrag
                        dragOrigin = nil
                        didDrag = false
                        if moved, let point = center {
                            let target = snapped(point, bounds, proxy)
                            withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
                                center = target
                            }
                        } else if !moved {
                            withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) {
                                model.callMinimized = false
                            }
                        }
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 180_000_000)
                            suppressTap = false
                        }
                    }
            )
            .accessibilityIdentifier("ongoing-call-bubble")
            .accessibilityLabel("Return to ongoing call")
            .position(current)
            .onAppear {
                if center == nil { center = defaultCenter(proxy) }
                withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
            .onChange(of: proxy.size) { _ in
                center = clamped(center ?? defaultCenter(proxy), bounds, proxy)
            }
            .onReceive(ticker) { value in
                if value.timeIntervalSince(lastRefresh) >= 4 {
                    lastRefresh = value
                    model.refreshCallSummary()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func defaultCenter(_ proxy: GeometryProxy) -> CGPoint {
        CGPoint(
            x: proxy.size.width - clusterSize.width / 2 - 12 - proxy.safeAreaInsets.trailing,
            y: proxy.size.height - clusterSize.height / 2 - proxy.safeAreaInsets.bottom - 170
        )
    }

    private func screenBounds(_ proxy: GeometryProxy) -> CGRect {
        // Keep the floating avatar clear of the status bar/header and the
        // composer, even when the user drags it to an extreme.
        let top = proxy.safeAreaInsets.top + 62
        let bottom = proxy.size.height - proxy.safeAreaInsets.bottom - 168
        let left = proxy.safeAreaInsets.leading + 10
        let right = proxy.size.width - proxy.safeAreaInsets.trailing - 10
        return CGRect(x: left, y: top, width: max(1, right - left), height: max(1, bottom - top))
    }

    private func clamped(_ point: CGPoint, _ bounds: CGRect, _ proxy: GeometryProxy) -> CGPoint {
        guard point.x.isFinite, point.y.isFinite else {
            return CGPoint(x: bounds.midX, y: bounds.midY)
        }
        let halfW = clusterSize.width / 2
        let halfH = clusterSize.height / 2
        return CGPoint(
            x: min(max(point.x, bounds.minX + halfW), bounds.maxX - halfW),
            y: min(max(point.y, bounds.minY + halfH), bounds.maxY - halfH)
        )
    }

    private func snapped(_ point: CGPoint, _ bounds: CGRect, _ proxy: GeometryProxy) -> CGPoint {
        let halfW = clusterSize.width / 2
        let left = bounds.minX + halfW
        let right = bounds.maxX - halfW
        let targetX = point.x < bounds.midX ? left : right
        return clamped(CGPoint(x: targetX, y: point.y), bounds, proxy)
    }
}

#if os(iOS)
private struct BroadcastPickerSheet: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "rectangle.inset.filled.and.person.filled")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(VeilTheme.violet)
            Text("Share your whole screen")
                .font(.system(.headline, design: .rounded, weight: .semibold))
                .foregroundStyle(VeilTheme.text)
            Text("Tap the button below, then choose **Veil Broadcast** from the system list. Veil keeps sharing while you switch apps or lock the screen.")
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(VeilTheme.muted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            SystemBroadcastPicker(preferredExtension: nil)
                .frame(width: 230, height: 56)
            Button {
                model.stopScreenShare()
            } label: {
                Text("Stop sharing")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(red: 1, green: 0.42, blue: 0.48))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.17, green: 0.14, blue: 0.15))
    }
}

private struct SystemBroadcastPicker: UIViewRepresentable {
    /// nil shows every installed broadcast extension. Sideload tools sometimes
    /// rewrite one bundle id but not the other, so let the user pick Veil.
    let preferredExtension: String?

    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let view = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 230, height: 56))
        view.preferredExtension = preferredExtension
        view.showsMicrophoneButton = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {
        uiView.preferredExtension = preferredExtension
    }
}

#endif

private struct CallMenuSheet: View {
    @EnvironmentObject private var model: AppModel
    @Binding var deafened: Bool
    @Binding var showNonVideo: Bool
    @Binding var showMyCamera: Bool

    @State private var noiseMode = "none"
    @State private var showVoiceSettings = false
    @State private var debugOverlay = false

    private let text = Color(hex: 0xF2F3F5)
    private let muted = Color(hex: 0xB5BAC1)
    private let card = Color(hex: 0x2B2D31)
    private let blurple = Color(hex: 0x5865F2)

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                CallDock(
                    micEnabled: model.micEnabled,
                    cameraEnabled: model.cameraEnabled,
                    screenSharing: model.screenSharing,
                    deafened: deafened,
                    onToggleMic: { model.toggleMicrophone() },
                    onToggleCamera: { model.toggleCamera() },
                    onToggleDeafen: {
                        deafened.toggle()
                        if deafened, model.micEnabled { model.toggleMicrophone() }
                    },
                    onToggleScreenShare: { model.toggleScreenShare() },
                    onEndCall: { Task { await model.endCall() } }
                )
                .padding(.top, 2)
                .padding(.bottom, 10)

                callGroup {
                    callActionRow("Activities", icon: "square.grid.2x2.fill")
                    callDivider
                    callActionRow("Show Chat", icon: "bubble.left.fill") {
                        model.callMinimized = true
                        if let id = model.activeCall?.conversationId {
                            Task { await model.openConversation(id: id) }
                        }
                    }
                }
                .padding(.bottom, 16)

                callSectionLabel("Voice & Video Settings")
                callGroup {
                    callToggleRow("Deafen", icon: "headphones", subtitle: "Disables all sound", isOn: $deafened)
                    callDivider
                    callActionRow("Change Audio Output", icon: "speaker.wave.2.fill", chevron: true)
                    callDivider
                    callToggleRow(
                        "Only Show Videos",
                        icon: "video.fill",
                        subtitle: "We won't show non-video participants",
                        isOn: Binding(
                            get: { !showNonVideo },
                            set: { showNonVideo = !$0 }
                        )
                    )
                    callDivider
                    callToggleRow(
                        "Show My Own Camera",
                        icon: "person.crop.square.fill",
                        isOn: Binding(
                            get: { showMyCamera },
                            set: { value in
                                showMyCamera = value
                                if model.cameraEnabled != value { model.toggleCamera() }
                            }
                        )
                    )
                }
                .padding(.bottom, 16)

                callSectionLabel("Noise Suppression")
                callGroup {
                    callRadioRow("Krisp", value: "krisp")
                    callDivider
                    callRadioRow("Standard", value: "standard")
                    callDivider
                    callRadioRow("None", value: "none")
                }
                Text("A non-standard iOS microphone mode is active. If you prefer to use one of Discord's noise suppression options, select the standard microphone mode in your system settings.")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(muted)
                    .padding(.top, 8)
                HStack {
                    Text("krisp")
                        .font(.system(size: 30, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color(hex: 0x8B5CF6))
                    Spacer()
                    Text("Learn More")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Color(hex: 0x00A8FC))
                }
                .padding(.top, 6)
                .padding(.bottom, 10)

                Button {
                    showVoiceSettings = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(text)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Voice & Video Settings")
                                .font(.system(size: 15, weight: .medium, design: .rounded))
                                .foregroundStyle(text)
                            Text("Adjust your personal voice & video settings")
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(muted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(muted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.bottom, 16)

                callSectionLabel("For Developers")
                callGroup {
                    Button { Task { await model.endCall() } } label: {
                        callRowLabel("Leave Activity", icon: "xmark", chevron: false)
                    }
                    .buttonStyle(.plain)
                    callDivider
                    ShareLink(item: diagnostics) {
                        callRowLabel("Share Activity Logs", icon: "wrench.and.screwdriver.fill", chevron: false)
                    }
                    .buttonStyle(.plain)
                    callDivider
                    callToggleRow("Show Activity Debug Overlay", icon: "wrench.and.screwdriver.fill", isOn: $debugOverlay)
                }
                .padding(.bottom, 30)
            }
            .padding(.horizontal, 16)
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: 0x1E1F22))
        .accessibilityIdentifier("call-menu-scroll")
        .sheet(isPresented: $showVoiceSettings) {
            VoiceSettingsView()
                .environmentObject(model)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    private var diagnostics: String {
        "Veil call diagnostics\npeer: \(model.selectedPeer?.displayName ?? "call")\nstatus: \(model.callStatus)\nmode: \(model.activeCall?.mode ?? "voice")\nmic: \(model.micEnabled)\ncamera: \(model.cameraEnabled)\nscreen: \(model.screenSharing)"
    }

    private var callDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.045))
            .frame(height: 1)
            .padding(.horizontal, 14)
    }

    private func callSectionLabel(_ value: String) -> some View {
        Text(value)
            .font(.system(size: 13, weight: .medium, design: .rounded))
            .foregroundStyle(muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 14)
            .padding(.bottom, 7)
    }

    private func callGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .background(card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func callRowLabel(_ title: String, icon: String, chevron: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(text)
                .frame(width: 22)
            Text(title)
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .foregroundStyle(text)
            Spacer()
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(muted)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }

    private func callActionRow(_ title: String, icon: String, chevron: Bool = false, action: @escaping () -> Void = {}) -> some View {
        Button(action: action) {
            callRowLabel(title, icon: icon, chevron: chevron)
        }
        .buttonStyle(.plain)
    }

    private func callToggleRow(_ title: String, icon: String, subtitle: String? = nil, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(text)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(text)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(muted)
                }
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(blurple)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: subtitle == nil ? 50 : 64)
    }

    private func callRadioRow(_ title: String, value: String) -> some View {
        Button { noiseMode = value } label: {
            HStack {
                Text(title)
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(text)
                Spacer()
                ZStack {
                    Circle()
                        .stroke(noiseMode == value ? blurple : Color(hex: 0x5C5F66), lineWidth: 1.5)
                        .frame(width: 22, height: 22)
                    if noiseMode == value {
                        Circle()
                            .fill(blurple)
                            .frame(width: 11, height: 11)
                    }
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct VoiceSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var inputMode = "Voice Activity"
    @State private var autoSensitivity = true
    @State private var sensitivity = 0.42
    @State private var volume = 0.65
    @State private var soundboard = 0.8
    @State private var echoCancellation = true
    @State private var noiseMode = "none"
    @State private var autoGain = true
    @State private var advancedVoice = true

    private let text = Color(hex: 0xF2F3F5)
    private let muted = Color(hex: 0xB5BAC1)
    private let card = Color(hex: 0x2B2D31)
    private let blurple = Color(hex: 0x5865F2)

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                section("Input")
                groupCard {
                    valueRow("Input Mode", value: inputMode)
                    divider
                    toggleRow("Auto Sensitivity", isOn: $autoSensitivity)
                    divider
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Sensitivity")
                            .font(.system(size: 15, weight: .medium, design: .rounded))
                            .foregroundStyle(text)
                        HStack(spacing: 12) {
                            Image(systemName: "mic.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(muted)
                            Slider(value: $sensitivity).tint(blurple)
                        }
                        Text("Speak to test your mic sensitivity. If the meter is filled, Veil is transmitting your voice.")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(muted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                section("Output")
                groupCard {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Volume")
                            .font(.system(size: 15, weight: .medium, design: .rounded))
                            .foregroundStyle(text)
                        HStack(spacing: 12) {
                            Image(systemName: "speaker.wave.1.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(muted)
                            Slider(value: $volume).tint(blurple)
                            Image(systemName: "speaker.wave.3.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(muted)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                Text("Need help? Check out our troubleshooting guide.")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 10)
                    .padding(.bottom, 6)

                section("Soundboard")
                groupCard {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Soundboard Volume")
                            .font(.system(size: 15, weight: .medium, design: .rounded))
                            .foregroundStyle(text)
                        HStack(spacing: 12) {
                            Image(systemName: "speaker.wave.1.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(muted)
                            Slider(value: $soundboard).tint(blurple)
                            Image(systemName: "speaker.wave.3.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(muted)
                        }
                        Text("Control how loud sounds are for you personally. Learn more about Soundboard volume.")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(muted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                section("Voice Processing")
                groupCard {
                    toggleRow("Echo Cancellation", isOn: $echoCancellation)
                }

                section("Noise Suppression")
                groupCard {
                    radioRow("Krisp", value: "krisp")
                    divider
                    radioRow("Standard", value: "standard")
                    divider
                    radioRow("None", value: "none")
                }
                Text("A non-standard iOS microphone mode is active. If you prefer to use one of Discord's noise suppression options, select the standard microphone mode in your system settings.")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(muted)
                    .padding(.top, 8)
                HStack {
                    Text("krisp")
                        .font(.system(size: 30, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color(hex: 0x8B5CF6))
                    Spacer()
                    Text("Learn More")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Color(hex: 0x00A8FC))
                }
                .padding(.vertical, 6)

                groupCard {
                    toggleRow("Automatic Gain Control", subtitle: "Automatically adjust microphone volume to keep it clear and consistent.", isOn: $autoGain)
                    divider
                    toggleRow("Advanced Voice Activity", subtitle: "Turning this off may help if your voice is not being detected by the automatic input sensitivity.", isOn: $advancedVoice)
                }
                .padding(.bottom, 30)
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
        }
        .scrollIndicators(.hidden)
        .background(Color(hex: 0x1E1F22))
        .overlay(alignment: .topTrailing) {
            Button("Done") { dismiss() }
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(blurple)
                .padding(.horizontal, 18)
                .padding(.top, 14)
        }
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.045)).frame(height: 1).padding(.horizontal, 14)
    }

    private func section(_ value: String) -> some View {
        Text(value)
            .font(.system(size: 13, weight: .medium, design: .rounded))
            .foregroundStyle(muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 14)
            .padding(.bottom, 7)
    }

    private func groupCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .background(card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func valueRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .foregroundStyle(text)
            Spacer()
            Text(value)
                .font(.system(size: 15, design: .rounded))
                .foregroundStyle(muted)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
    }

    private func toggleRow(_ title: String, subtitle: String? = nil, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(text)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(muted)
                }
            }
            Spacer()
            Toggle("", isOn: isOn).labelsHidden().tint(blurple)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: subtitle == nil ? 50 : 66)
    }

    private func radioRow(_ title: String, value: String) -> some View {
        Button { noiseMode = value } label: {
            HStack {
                Text(title)
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(text)
                Spacer()
                ZStack {
                    Circle().stroke(noiseMode == value ? blurple : Color(hex: 0x5C5F66), lineWidth: 1.5)
                        .frame(width: 22, height: 22)
                    if noiseMode == value {
                        Circle().fill(blurple).frame(width: 11, height: 11)
                    }
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct IncomingCallView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let call = model.incomingCall {
            let peer = model.conversations.first { $0.id == call.conversationId }?.peer(me: model.me)
            ZStack {
                Color.black.opacity(0.60).ignoresSafeArea()
                VStack(spacing: 16) {
                    ZStack {
                        IncomingPulse()
                            .frame(width: 168, height: 168)
                        AvatarView(name: peer?.displayName ?? "Someone", url: peer?.avatarUrl, size: 92)
                            .overlay(Circle().stroke(Color.white.opacity(0.16), lineWidth: 1))
                    }
                    VStack(spacing: 4) {
                        Text(call.mode == "video" ? "Incoming video call" : "Incoming voice call")
                            .font(.system(.title3, design: .rounded, weight: .semibold))
                            .foregroundStyle(VeilTheme.text)
                        Text(peer?.displayName ?? "A private caller")
                            .font(.system(.subheadline, design: .rounded))
                            .foregroundStyle(VeilTheme.muted)
                        Text("Encrypted in transit. Nothing is recorded.")
                            .font(.system(size: 10, design: .rounded))
                            .foregroundStyle(VeilTheme.muted.opacity(0.85))
                            .padding(.top, 3)
                    }
                    HStack(spacing: 40) {
                        VStack(spacing: 5) {
                            Button { Task { await model.declineCall() } } label: {
                                Image(systemName: "phone.down.fill")
                                    .font(.system(size: 24, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 62, height: 62)
                                    .background(Color(red: 1, green: 0.32, blue: 0.38), in: Circle())
                                    .shadow(color: Color(red: 1, green: 0.32, blue: 0.38).opacity(0.35), radius: 14)
                            }
                            .buttonStyle(ScaleButtonStyle())
                            .accessibilityLabel("Decline call")
                            Text("Decline")
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundStyle(VeilTheme.muted)
                        }
                        VStack(spacing: 5) {
                            Button { Task { await model.acceptCall() } } label: {
                                Image(systemName: "phone.fill")
                                    .font(.system(size: 24, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 62, height: 62)
                                    .background(VeilTheme.mint, in: Circle())
                                    .shadow(color: VeilTheme.mint.opacity(0.35), radius: 14)
                            }
                            .buttonStyle(ScaleButtonStyle())
                            .accessibilityLabel("Accept call")
                            Text("Answer")
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundStyle(VeilTheme.muted)
                        }
                    }
                    .padding(.top, 8)
                }
                .padding(28)
                .frame(maxWidth: 340)
                .background(
                    LinearGradient(
                        colors: [Color(hex: 0x2B2D31), Color(hex: 0x202225)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 26, style: .continuous)
                )
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1))
                .shadow(color: .black.opacity(0.45), radius: 32, y: 16)
                .padding(24)
            }
        }
    }
}

private struct IncomingPulse: View {
    private var uiTest: Bool { ProcessInfo.processInfo.environment["VEIL_UITEST"] == "1" }

    var body: some View {
        if uiTest {
            Circle().stroke(VeilTheme.mint.opacity(0.25), lineWidth: 2)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let phase = (t * 0.75).truncatingRemainder(dividingBy: 1)
                ZStack {
                    Circle()
                        .stroke(VeilTheme.mint.opacity(0.28 * (1 - phase)), lineWidth: 2)
                        .scaleEffect(0.55 + 0.55 * phase)
                    Circle()
                        .stroke(VeilTheme.mint.opacity(0.20), lineWidth: 1.5)
                        .scaleEffect(0.55 + 0.55 * ((phase + 0.5).truncatingRemainder(dividingBy: 1)))
                }
            }
        }
    }
}

#if os(iOS)
private struct VeilVideoView: UIViewRepresentable {
    let track: LKRTCVideoTrack?
    var mirror = false

    final class Coordinator {
        var track: LKRTCVideoTrack?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> LKRTCMTLVideoView {
        let view = LKRTCMTLVideoView()
        view.videoContentMode = .scaleAspectFill
        return view
    }

    func updateUIView(_ view: LKRTCMTLVideoView, context: Context) {
        if context.coordinator.track !== track {
            context.coordinator.track?.remove(view)
            context.coordinator.track = track
            track?.add(view)
        }
        view.transform = mirror ? CGAffineTransform(scaleX: -1, y: 1) : .identity
    }

    static func dismantleUIView(_ view: LKRTCMTLVideoView, coordinator: Coordinator) {
        coordinator.track?.remove(view)
    }
}
#elseif os(macOS)
private struct VeilVideoView: NSViewRepresentable {
    let track: LKRTCVideoTrack?
    var mirror = false

    final class Coordinator {
        var track: LKRTCVideoTrack?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> LKRTCMTLVideoView {
        let view = LKRTCMTLVideoView()
        return view
    }

    func updateNSView(_ view: LKRTCMTLVideoView, context: Context) {
        if context.coordinator.track !== track {
            context.coordinator.track?.remove(view)
            context.coordinator.track = track
            track?.add(view)
        }
        view.layer?.transform = mirror ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity
    }

    static func dismantleNSView(_ view: LKRTCMTLVideoView, coordinator: Coordinator) {
        coordinator.track?.remove(view)
    }
}
#endif


private extension View {
    @ViewBuilder
    func veilBroadcastPicker(isPresented: Binding<Bool>, model: AppModel) -> some View {
        #if os(iOS)
        self.sheet(isPresented: isPresented) {
            BroadcastPickerSheet(model: model)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        #else
        self
        #endif
    }
}
