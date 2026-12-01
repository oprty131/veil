import SwiftUI
import LiveKitWebRTC
import QuartzCore
import VeilCore

struct CallView: View {
    @EnvironmentObject private var model: AppModel
    @State private var deafened = false
    @State private var noiseSuppression = true
    @State private var showNonVideo = true
    @State private var showMyCamera = true

    private var title: String { model.selectedConversation?.displayTitle(me: model.me) ?? "Veil call" }
    private var peer: User? { model.selectedConversation?.peer(me: model.me) }
    private var connected: Bool { model.callStatus == "connected" }

    var body: some View {
        let _ = model.callRevision
        let remote = model.callController.remoteVideoTracks
        ZStack {
            Color(red: 0.025, green: 0.022, blue: 0.04).ignoresSafeArea()
            VStack(spacing: 0) {
                header
                stage(remote: remote)
                controls
            }
        }
        .transition(.opacity)
    }

    private var header: some View {
        HStack(spacing: 11) {
            VeilLogo(size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .foregroundStyle(VeilTheme.text)
                Text(statusText)
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(connected ? VeilTheme.mint : VeilTheme.muted)
            }
            Spacer()
            HStack(spacing: 6) {
                Circle().fill(connected ? VeilTheme.mint : VeilTheme.muted).frame(width: 6, height: 6)
                Text(connected ? "LIVE" : "WAIT")
                    .font(.system(size: 8, weight: .semibold, design: .rounded))
                    .tracking(0.7)
                    .foregroundStyle(VeilTheme.muted)
            }
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(VeilTheme.elevated.opacity(0.65), in: Capsule())
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private var statusText: String {
        switch model.callStatus {
        case "starting": return "Starting secure call…"
        case "connecting": return "Connecting to the media server…"
        case "reconnecting": return "Reconnecting…"
        case "failed": return "Call could not connect"
        case "ending": return "Ending…"
        case "disconnected": return "Call ended"
        case "connected": return model.activeCall?.mode == "video" ? "Video call · Veil" : "Voice call · Veil"
        default: return "Secure call"
        }
    }

    private func stage(remote: [(String, LKRTCVideoTrack)]) -> some View {
        ZStack {
            if let first = remote.first {
                VeilVideoView(track: first.1)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                VStack {
                    Spacer()
                    HStack {
                        Text(first.0)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(VeilTheme.text)
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(.black.opacity(0.45), in: Capsule())
                        Spacer()
                    }
                }
                .padding(16)
            } else {
                VStack(spacing: 16) {
                    AvatarView(name: title, url: peer?.avatarUrl, size: 96)
                    Text(connected ? "Connected" : "Joining the room")
                        .font(.system(.title2, design: .rounded, weight: .semibold))
                        .foregroundStyle(VeilTheme.text)
                    Text(model.activeCall?.mode == "video" ? "Camera is off or waiting for video" : "Voice is encrypted in transit")
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                    if let error = model.callError {
                        Text(error)
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Color(red: 1, green: 0.6, blue: 0.65))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 36)
                    }
                }
            }

            if model.cameraEnabled, showMyCamera, let local = model.callController.localCameraTrack {
                VStack {
                    HStack {
                        Spacer()
                        VeilVideoView(track: local, mirror: true)
                            .frame(width: 108, height: 156)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(VeilTheme.border, lineWidth: 1))
                            .padding(.top, 12).padding(.trailing, 12)
                    }
                    Spacer()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 12)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                roundControl(
                    icon: model.cameraEnabled ? "video.fill" : "video.slash.fill",
                    label: model.cameraEnabled ? "Camera" : "Camera off",
                    active: model.cameraEnabled
                ) { model.toggleCamera() }
                roundControl(
                    icon: deafened ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    label: "Speaker",
                    active: !deafened
                ) { deafened.toggle() }
                roundControl(
                    icon: model.micEnabled ? "mic.fill" : "mic.slash.fill",
                    label: model.micEnabled ? "Mute" : "Unmute",
                    active: model.micEnabled
                ) { model.toggleMicrophone() }
                roundControl(
                    icon: model.screenSharing ? "rectangle.on.rectangle.slash" : "rectangle.on.rectangle",
                    label: model.screenSharing ? "Stop" : "Share",
                    active: model.screenSharing
                ) { model.toggleScreenShare() }
                Spacer(minLength: 2)
                Button { Task { await model.endCall() } } label: {
                    Image(systemName: "phone.down.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 54, height: 54)
                        .background(Color(red: 1, green: 0.30, blue: 0.36), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("End call")
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)

            ScrollView {
                VStack(spacing: 0) {
                    menuToggle("Deafen", icon: "headphones", isOn: $deafened)
                    menuToggle("Noise Suppression", icon: "waveform", isOn: $noiseSuppression)
                    menuToggle("Show Non-Video Participants", icon: "person.2.fill", isOn: $showNonVideo)
                    menuToggle("Show My Camera", icon: "video.fill", isOn: $showMyCamera)
                }
                .padding(.horizontal, 10)
            }
            .scrollIndicators(.visible)
            .frame(maxHeight: 220)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 14)
            .padding(.bottom, 18)
        }
        .background(
            LinearGradient(colors: [Color(red: 0.20, green: 0.16, blue: 0.17),
                                    Color(red: 0.13, green: 0.11, blue: 0.12)],
                           startPoint: .top, endPoint: .bottom)
        )
    }

    private func roundControl(icon: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        VStack(spacing: 4) {
            Button(action: action) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(active ? Color(hex: 0x0B0714) : VeilTheme.text)
                    .frame(width: 48, height: 48)
                    .background(active ? Color.white : Color.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            Text(label)
                .font(.system(size: 8, weight: .medium, design: .rounded))
                .foregroundStyle(VeilTheme.muted)
        }
        .frame(width: 56)
    }

    private func menuToggle(_ title: String, icon: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(VeilTheme.muted)
                .frame(width: 22)
            Text(title)
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(VeilTheme.text)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(VeilTheme.violet)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
    }

}

private struct CallControl: View {
    let icon: String
    let label: String
    let active: Bool
    let action: () -> Void

    var body: some View {
        VStack(spacing: 5) {
            Button(action: action) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(active ? VeilTheme.text : VeilTheme.muted)
                    .frame(width: 48, height: 48)
                    .background(active ? VeilTheme.elevated : Color.white.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            Text(label)
                .font(.system(size: 8, weight: .medium, design: .rounded))
                .foregroundStyle(VeilTheme.muted)
        }
        .frame(width: 58)
    }
}

struct IncomingCallView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let call = model.incomingCall {
            let peer = model.conversations.first { $0.id == call.conversationId }?.peer(me: model.me)
            ZStack {
                Color.black.opacity(0.55).ignoresSafeArea()
                VStack(spacing: 16) {
                    AvatarView(name: peer?.displayName ?? "Someone", url: peer?.avatarUrl, size: 84)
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
                    HStack(spacing: 36) {
                        Button { Task { await model.declineCall() } } label: {
                            Image(systemName: "phone.down.fill")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 62, height: 62)
                                .background(Color(red: 1, green: 0.37, blue: 0.42), in: Circle())
                        }
                        .buttonStyle(.plain)
                        Button { Task { await model.acceptCall() } } label: {
                            Image(systemName: "phone.fill")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 62, height: 62)
                                .background(VeilTheme.mint, in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 8)
                }
                .padding(28)
                .frame(maxWidth: 340)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(VeilTheme.border, lineWidth: 1))
                .padding(24)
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
