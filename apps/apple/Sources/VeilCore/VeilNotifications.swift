import Foundation
#if os(iOS)
import UIKit
#endif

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
        UserDefaults.standard.object(forKey: messagesKey) as? Bool ?? false
    }

    public static var callsEnabled: Bool {
        UserDefaults.standard.object(forKey: callsKey) as? Bool ?? false
    }

    private static var soundEnabled: Bool {
        UserDefaults.standard.object(forKey: soundKey) as? Bool ?? false
    }

    /// System banners are only for a backgrounded/closed app. When Veil is
    /// open the conversation UI is the notification.
    private static var appIsActive: Bool {
        #if os(iOS)
        UIApplication.shared.applicationState == .active
        #else
        false
        #endif
    }

    public static func registerCategories() {
        let center = UNUserNotificationCenter.current()
        let reply = UNTextInputNotificationAction(
            identifier: "reply",
            title: "Reply",
            options: [],
            textInputButtonTitle: "Send",
            textInputPlaceholder: "Message"
        )
        let category = UNNotificationCategory(
            identifier: "message",
            actions: [reply],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
    }

    public static func requestPermission() {
        // XCUITests cannot dismiss the system permission alert.
        if ProcessInfo.processInfo.environment["VEIL_UITEST"] == "1" { return }
        registerCategories()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    public static func postMessage(title: String, body: String, conversationId: String, messageId: String? = nil) {
        guard messagesEnabled, !appIsActive else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.userInfo = ["conversationId": conversationId]
        content.categoryIdentifier = "message"
        if soundEnabled { content.sound = .default }
        let request = UNNotificationRequest(
            identifier: "msg-\(messageId ?? conversationId)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    public static func postCall(title: String, body: String, callId: String) {
        guard callsEnabled, !appIsActive else { return }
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


/// Shows message notifications as banners while Veil is open and sends a text
/// reply typed directly into the notification.
public final class VeilNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    public static let shared = VeilNotificationDelegate()
    public weak var model: AppModel?

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let iOSAppActive: Bool = {
            #if os(iOS)
            UIApplication.shared.applicationState == .active
            #else
            false
            #endif
        }()
        completionHandler(iOSAppActive ? [] : [.banner, .sound, .list])
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let conversationId = response.notification.request.content.userInfo["conversationId"] as? String
        if response.actionIdentifier == "reply",
           let text = (response as? UNTextInputNotificationResponse)?.userText,
           let conversationId,
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Task { @MainActor in
                (self.model ?? AppModel.shared).replyFromNotification(
                    conversationId: conversationId,
                    text: text
                )
                completionHandler()
            }
            return
        }
        // A normal notification tap opens the conversation. Opening it — not
        // merely receiving the notification — is what marks messages read.
        if let conversationId {
            Task { @MainActor in
                (self.model ?? AppModel.shared).openNotificationConversation(conversationId)
                completionHandler()
            }
            return
        }
        completionHandler()
    }
}
