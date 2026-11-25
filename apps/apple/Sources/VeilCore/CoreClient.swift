import Foundation
import CveilCore
#if canImport(CVeilCore)
import CVeilCore
#endif

public struct CoreFailure: LocalizedError, Sendable {
    public let code: String
    public let message: String
    public var errorDescription: String? { message }
}

private final class CallbackBox {
    let handler: (String) -> Void
    init(handler: @escaping (String) -> Void) { self.handler = handler }
}

private func veilCoreEventCallback(context: UnsafeMutableRawPointer?, json: UnsafePointer<CChar>?) {
    guard let context, let json else { return }
    let box = Unmanaged<CallbackBox>.fromOpaque(context).takeUnretainedValue()
    box.handler(String(cString: json))
}

public final class VeilCoreClient: @unchecked Sendable {
    private let box: CallbackBox
    private let handle: UnsafeMutableRawPointer
    private let queue = DispatchQueue(label: "app.veil.core", qos: .userInitiated, attributes: .concurrent)

    public init(appDirectory: URL, onEvent: @escaping (String) -> Void) throws {
        try FileManager.default.createDirectory(at: appDirectory, withIntermediateDirectories: true)
        self.box = CallbackBox(handler: onEvent)
        let context = Unmanaged.passUnretained(box).toOpaque()
        let created: UnsafeMutableRawPointer? = appDirectory.path.withCString { path in
            veil_core_create(path, veilCoreEventCallback, context)
        }
        guard let handle = created else {
            throw CoreFailure(code: "core_init", message: "Veil could not start its core. Check that the Rust library is linked.")
        }
        self.handle = handle
    }

    deinit {
        veil_core_destroy(handle)
    }

    public func send(_ command: String, _ args: [String: Any] = [:]) async throws -> Any {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let data = try self.command(command, args)
                    continuation.resume(returning: data)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func sendDecodable<T: Decodable>(_ type: T.Type, command: String, _ args: [String: Any] = [:]) async throws -> T {
        let value = try await send(command, args)
        let data = try JSONSerialization.data(withJSONObject: value)
            return try JSONDecoder().decode(T.self, from: data)
    }

    private func command(_ command: String, _ args: [String: Any]) throws -> Any {
        let request: [String: Any] = ["id": UUID().uuidString, "cmd": command, "args": args]
        let requestData = try JSONSerialization.data(withJSONObject: request)
        guard let requestText = String(data: requestData, encoding: .utf8) else {
            throw CoreFailure(code: "bad_request", message: "Could not encode request")
        }
        let result: UnsafeMutablePointer<CChar>? = requestText.withCString { pointer in
            veil_core_command(handle, pointer)
        }
        guard let result else {
            throw CoreFailure(code: "core", message: "Veil core did not respond")
        }
        let text = String(cString: result)
        veil_core_free_string(result)
        guard let data = text.data(using: .utf8),
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CoreFailure(code: "decode", message: "Veil core returned invalid data")
        }
        if object["ok"] as? Bool == true {
            return object["data"] ?? NSNull()
        }
        let error = object["error"] as? [String: Any]
        throw CoreFailure(code: error?["code"] as? String ?? "unknown",
                          message: error?["message"] as? String ?? "Something went wrong")
    }
}
