import SwiftUI
import BackgroundTasks
import VeilCore
import VeilUI

@main
struct VeilIOSApp: App {
    @UIApplicationDelegateAdaptor(VeilAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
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
}
