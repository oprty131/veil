import Foundation
#if os(iOS)
import UIKit
#endif
#if canImport(Security)
import Security
#endif

public final class SessionStore: @unchecked Sendable {
    public static let shared = SessionStore()

    private let service = "app.veil.session"
    private let sessionAccount = "session.v1"
    private let deviceAccount = "device.v1"
    private let lock = NSLock()
    private let fallback = UserDefaults.standard

    private init() {}

    public func loadSession() -> ServerSession? {
        lock.lock(); defer { lock.unlock() }
        // Never fall back to UserDefaults for tokens. A session that cannot be
        // read from Keychain should require a fresh sign-in instead of leaving
        // refresh credentials in a plaintext preferences file.
        guard let data = read(account: sessionAccount) else { return nil }
        return try? JSONDecoder().decode(ServerSession.self, from: data)
    }

    public func saveSession(_ session: ServerSession?) {
        lock.lock(); defer { lock.unlock() }
        guard let session else {
            delete(account: sessionAccount)
            fallback.removeObject(forKey: "veil.session.fallback")
            return
        }
        guard let data = try? JSONEncoder().encode(session) else { return }
        _ = write(data, account: sessionAccount)
    }

    public func device() -> Device {
        lock.lock(); defer { lock.unlock() }
        if let data = read(account: deviceAccount) ?? fallback.data(forKey: "veil.device.fallback"),
           let device = try? JSONDecoder().decode(Device.self, from: data) {
            return device
        }
        #if os(iOS)
        let name = UIDeviceName.current
        let platform = "ios"
        #elseif os(macOS)
        let name = Host.current().localizedName ?? "Mac"
        let platform = "macos"
        #else
        let name = "Device"
        let platform = "unknown"
        #endif
        let device = Device(id: UUID().uuidString.lowercased(), name: name, platform: platform)
        if let data = try? JSONEncoder().encode(device) {
            if !write(data, account: deviceAccount) { fallback.set(data, forKey: "veil.device.fallback") }
        }
        return device
    }

    public func resetDevice() {
        lock.lock(); defer { lock.unlock() }
        delete(account: deviceAccount)
        fallback.removeObject(forKey: "veil.device.fallback")
    }

    private func read(account: String) -> Data? {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
        #else
        return nil
        #endif
    }

    @discardableResult
    private func write(_ data: Data, account: String) -> Bool {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        var insert = query
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
        #else
        return false
        #endif
    }

    private func delete(account: String) {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        #endif
    }
}

#if os(iOS)
private enum UIDeviceName {
    static var current: String { UIDevice.current.name }
}
#endif

public enum VeilDefaults {
    /// Veil ships pointed at its own hosted API; there is no server picker in
    /// the client so a malformed or stale URL can never strand a signed-in user.
    /// Cloudflare edge, the same host media loads from. The old instabox host
    /// is AWS-hosted and unreachable on many mobile networks.
    public static let hostedAPIURL = "https://media.peeky.cc/api"

    public static var apiURL: String {
        if let value = Bundle.main.object(forInfoDictionaryKey: "VeilAPIURL") as? String,
           !value.isEmpty,
           !value.contains("localhost") {
            return value
        }
        return hostedAPIURL
    }
}

public enum DevicePlatform {
    #if os(iOS)
    public static let value = "ios"
    public static let name = "iPhone"
    #elseif os(macOS)
    public static let value = "macos"
    public static let name = "Mac"
    #else
    public static let value = "unknown"
    public static let name = "Device"
    #endif
}