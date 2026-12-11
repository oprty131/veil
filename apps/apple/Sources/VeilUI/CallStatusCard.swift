import SwiftUI
import VeilCore

/// Shared visual language for both the live "Call ongoing" row and the durable
/// "Call Ended" row. Only one of them is visible for a given call.
struct CallStatusCard: View {
    let title: String
    let subtitle: String
    let video: Bool
    let peer: User?
    var live = false
    var onTap: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: video ? "video.fill" : "phone.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(VeilTheme.text)
                    .frame(width: 40, height: 40)
                    .background(Color.white.opacity(0.08), in: Circle())
                if live {
                    Circle()
                        .fill(Color(hex: 0x23A55A))
                        .frame(width: 9, height: 9)
                        .overlay(Circle().stroke(Color(hex: 0x202225), lineWidth: 2))
                        .offset(x: 1, y: -1)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(VeilTheme.text)
                Text(subtitle)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(VeilTheme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 10)
            if let peer {
                AvatarView(name: peer.displayName, url: peer.avatarUrl, size: 40)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: 360)
        .background(
            LinearGradient(
                colors: [Color.white.opacity(0.06), VeilTheme.elevated.opacity(0.78)],
                startPoint: .leading,
                endPoint: .trailing
            ),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(live ? Color(hex: 0x23A55A).opacity(0.22) : Color.white.opacity(0.08), lineWidth: 1)
        )
        .frame(maxWidth: .infinity)
        .padding(.leading, 42)
        .padding(.vertical, 4)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture { onTap?() }
    }
}

/// Live call status shown in the room's own conversation. It disappears only
/// when the call genuinely ends; the server's durable Call Ended message then
/// takes its place.
struct ActiveCallStatusRow: View {
    @EnvironmentObject private var model: AppModel
    let call: CallSummary
    let conversation: Conversation

    @State private var now = Date()
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var peer: User? { conversation.peer(me: model.me) }
    private var started: Date? {
        VeilFormat.date(call.startedAt ?? call.createdAt)
    }
    private var elapsed: Int {
        guard let started else { return 0 }
        return max(0, Int(now.timeIntervalSince(started)))
    }
    private var peerState: String? {
        guard let peer else { return nil }
        let rows = call.participants.filter { $0.userId != model.me }
        if rows.contains(where: { $0.state == "joined" }) { return "joined" }
        if let mine = rows.first(where: { $0.userId == peer.id })?.state { return mine }
        return rows.first?.state
    }
    private var local: Bool { model.activeCall?.id == call.id }
    private var detail: String {
        let clock = Self.clock(elapsed)
        if local {
            if model.callStatus == "reconnecting" || model.callStatus == "connecting" || model.callStatus == "starting" {
                return "\(clock) · Connecting…"
            }
            switch peerState {
            case "joined":
                return "\(clock) · In progress"
            case "invited":
                return "\(clock) · Waiting for \(peer?.displayName ?? "them")"
            default:
                return "\(clock) · You're alone"
            }
        }
        // A live room is informational here. Joining is the Call button's job;
        // there is no "Tap to join" step and no separate Connect screen. If this
        // account already left, say so instead of showing a timer that makes it
        // look like they are still in the room.
        let mine = call.participants.first(where: { $0.userId == model.me })?.state
        switch mine {
        case "left": return "You left · Ongoing Call"
        case "declined": return "Declined · Ongoing Call"
        case "missed": return "Missed · Ongoing Call"
        default: return "\(clock) · Ongoing Call"
        }
    }

    var body: some View {
        CallStatusCard(
            title: "Call ongoing",
            subtitle: detail,
            video: call.mode == "video",
            peer: peer,
            live: true,
            onTap: local ? {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                    model.callMinimized = false
                }
            } : nil
        )
        .accessibilityIdentifier("active-call-status")
        .onReceive(ticker) { now = $0 }
    }

    private static func clock(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
