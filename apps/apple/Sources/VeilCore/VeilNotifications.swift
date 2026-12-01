import Foundation

#if canImport(UserNotifications)
import UserNotifications

/// Local notifications for new messages and incoming calls while Veil is
/// running. Toggles live in Settings (`veil.notify.*`); the server has no push
/// service, so these are posted by the app itself.
public enum VeilNotifications {
    public static let messagesKey = "veil.notify.messages"
    public static let callsKey = "veil.notify.calls"
    public static let soundKey = "veil.notify.sound"

    public static var messagesEnabled: Bool {
        UserDefaults.standard.object(forKey: messagesKey) as? Bool ?? true
    }

    public static var callsEnabled: Bool {
        UserDefaults.standard.object(forKey: callsKey) as? Bool ?? true
    }

    private static var soundEnabled: Bool {
        UserDefaults.standard.object(forKey: soundKey) as? Bool ?? true
    }

    public static func requestPermission() {
        // XCUITests cannot dismiss the system permission alert.
        if ProcessInfo.processInfo.environment["VEIL_UITEST"] == "1" { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    public static func postMessage(title: String, body: String, conversationId: String) {
        guard messagesEnabled else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.userInfo = ["conversationId": conversationId]
        if soundEnabled { content.sound = .default }
        let request = UNNotificationRequest(
            identifier: "msg-\(conversationId)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    public static func postCall(title: String, body: String, callId: String) {
        guard callsEnabled else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.userInfo = ["callId": callId]
        if soundEnabled { content.sound = .default }
        let request = UNNotificationRequest(
            identifier: "call-\(callId)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}
#endif
