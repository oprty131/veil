import Foundation
import LiveKit

/// Owns the LiveKit room for one native call. All state changes are funneled
/// through the AppModel so SwiftUI has a single source of truth.
@MainActor
public final class CallController {
    public private(set) var room: Room?
    private var proxy: RoomDelegateProxy?
    private weak var model: AppModel?
    private var ending = false

    public init() {}

    public func connect(model: AppModel, url: String, token: String, mode: String) async {
        await disconnect()
        self.model = model
        ending = false
        let proxy = RoomDelegateProxy(model: model)
        self.proxy = proxy
        let room = Room(delegate: proxy)
        self.room = room
        model.updateCallStatus("connecting")
        do {
            try await room.connect(url: url, token: token)
            try await room.localParticipant.setMicrophone(enabled: true)
            if mode == "video" {
                try await room.localParticipant.setCamera(enabled: true)
                model.cameraEnabled = true
            }
            model.micEnabled = true
            model.updateCallStatus("connected")
        } catch {
            model.failCall(error.localizedDescription)
            await disconnect()
        }
    }

    public func setMicrophone(_ enabled: Bool) async throws {
        guard let room else { return }
        try await room.localParticipant.setMicrophone(enabled: enabled)
    }

    public func setCamera(_ enabled: Bool) async throws {
        guard let room else { return }
        try await room.localParticipant.setCamera(enabled: enabled)
    }

    public func setScreenShare(_ enabled: Bool) async throws {
        guard let room else { return }
        try await room.localParticipant.setScreenShare(enabled: enabled)
    }

    public func switchCamera() async {
        guard let room,
              let track = room.localParticipant.videoTracks.first(where: { $0.source == .camera })?.track as? LocalVideoTrack,
              let capturer = track.capturer as? CameraCapturer else { return }
        _ = try? await capturer.switchCameraPosition()
    }

    public func disconnect() async {
        guard !ending else { return }
        ending = true
        let current = room
        room = nil
        proxy = nil
        await current?.disconnect()
    }

    public var remoteVideoTracks: [(String, VideoTrack)] {
        guard let room else { return [] }
        var result: [(String, VideoTrack)] = []
        for participant in room.remoteParticipants.values {
            for publication in participant.videoTracks {
                guard let track = publication.track as? VideoTrack else { continue }
                result.append((participant.name ?? participant.identity?.stringValue ?? "Guest", track))
            }
        }
        return result
    }

    public var localCameraTrack: VideoTrack? {
        room?.localParticipant.videoTracks.first(where: { $0.source == .camera })?.track as? VideoTrack
    }

    public var localScreenTrack: VideoTrack? {
        room?.localParticipant.videoTracks.first(where: { $0.source == .screenShareVideo })?.track as? VideoTrack
    }
}

private final class RoomDelegateProxy: NSObject, RoomDelegate, @unchecked Sendable {
    private weak var model: AppModel?

    init(model: AppModel) { self.model = model }

    private func publish(_ block: @escaping @MainActor (AppModel) -> Void) {
        Task { @MainActor [weak model] in
            guard let model else { return }
            block(model)
        }
    }

    func room(_ room: Room, didUpdateConnectionState connectionState: ConnectionState, from oldConnectionState: ConnectionState) {
        let text: String
        switch connectionState {
        case .connected: text = "connected"
        case .connecting: text = "connecting"
        case .reconnecting: text = "reconnecting"
        case .disconnecting: text = "ending"
        case .disconnected: text = "disconnected"
        default: text = "connecting"
        }
        publish { $0.updateCallStatus(text) }
    }

    func room(_ room: Room, didFailToConnectWithError error: LiveKitError?) {
        publish { $0.failCall(error?.localizedDescription ?? "The call could not connect.") }
    }

    func room(_ room: Room, didDisconnectWithError error: LiveKitError?) {
        if let error { publish { $0.failCall(error.localizedDescription) } }
        else { publish { $0.updateCallStatus("disconnected") } }
    }

    func room(_ room: Room, participant: RemoteParticipant, didSubscribeTrack publication: RemoteTrackPublication) {
        publish { $0.bumpCallRevision() }
    }

    func room(_ room: Room, participant: RemoteParticipant, didUnsubscribeTrack publication: RemoteTrackPublication) {
        publish { $0.bumpCallRevision() }
    }

    func room(_ room: Room, participant: Participant, trackPublication: TrackPublication, didUpdateIsMuted isMuted: Bool) {
        publish { $0.bumpCallRevision() }
    }

    func room(_ room: Room, participantDidConnect participant: RemoteParticipant) {
        publish { $0.bumpCallRevision() }
    }

    func room(_ room: Room, participantDidDisconnect participant: RemoteParticipant) {
        publish { $0.bumpCallRevision() }
    }
}
