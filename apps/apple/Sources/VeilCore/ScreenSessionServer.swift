#if os(iOS)
import Foundation
import Network

/// Tiny loopback-only HTTP endpoint used to hand the short-lived screen-share
/// token to the Broadcast Upload Extension without App Groups.
///
/// The main app is kept alive by the active call's audio session while a
/// broadcast runs, so 127.0.0.1:47653 is reachable from the extension process.
/// The pasteboard handoff remains as a fallback.
@MainActor
public final class ScreenSessionServer {
    public static let shared = ScreenSessionServer()

    private var listener: NWListener?
    private var payload = Data()
    private let port = NWEndpoint.Port(rawValue: 47653)!

    private init() {}

    public func start(token: String, api: String, quality: String = "auto") {
        payload = (try? JSONSerialization.data(withJSONObject: ["token": token, "api": api, "quality": quality])) ?? Data()
        guard listener == nil else { return }
        do {
            let listener = try NWListener(using: .tcp, on: port)
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.respond(connection) }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            // Port in use or listener denied: the pasteboard fallback still works.
            NSLog("Veil screen-session listener unavailable: %@", error.localizedDescription)
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        payload = Data()
    }

    private func respond(_ connection: NWConnection) {
        connection.start(queue: .main)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] _, _, _, _ in
            Task { @MainActor in
                guard let self else {
                    connection.cancel()
                    return
                }
                let body = self.payload
                let header = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(header.utf8) + body, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
    }
}
#endif
