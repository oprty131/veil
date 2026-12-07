import SwiftUI
import BackgroundTasks
import Intents
import VeilCore
import VeilUI

@main
struct VeilIOSApp: App {
    @UIApplicationDelegateAdaptor(VeilAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onContinueUserActivity("INStartCallIntent") { activity in
                    startCall(from: activity)
                }
                .onContinueUserActivity("INStartAudioCallIntent") { activity in
                    startCall(from: activity)
                }
                .onContinueUserActivity("INStartVideoCallIntent") { activity in
                    startCall(from: activity)
                }
        }
    }
}

/// Handles Phone > Recents redials and Siri "Call <name> on Veil" requests.
@MainActor
private func startCall(from activity: NSUserActivity) {
    guard let intent = activity.interaction?.intent else { return }
    let handles: [INPersonHandle] = {
        if let call = intent as? INStartCallIntent {
            return call.contacts?.compactMap(\.personHandle) ?? []
        }
        if let call = intent as? INStartAudioCallIntent {
            return call.contacts?.compactMap(\.personHandle) ?? []
        }
        if let call = intent as? INStartVideoCallIntent {
            return call.contacts?.compactMap(\.personHandle) ?? []
        }
        return []
    }()
    guard let value = handles.compactMap(\.value).first else { return }
    Task { await AppModel.shared.startCall(withHandle: value) }
}

/// Registers the background refresher so local notifications can still be
/// posted while Veil is backgrounded. Force-quitting the app disables this;
/// guaranteed delivery with the app closed requires an APNs key.
@MainActor
final class VeilAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: "app.veil.refresh", using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            let work = Task { @MainActor in
                await AppModel.shared.performBackgroundRefresh()
                refresh.setTaskCompleted(success: true)
            }
            refresh.expirationHandler = { work.cancel() }
        }
        return true
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        AppModel.shared.scheduleBackgroundRefresh()
    }

    func applicationWillTerminate(_ application: UIApplication) {
        AppModel.shared.disconnectForAppClose()
    }
}
