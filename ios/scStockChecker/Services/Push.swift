import SwiftUI
import UserNotifications

/// Native iPhone notifications (APNs). Only in builds signed with a paid Apple
/// Developer team (PUSH_ENABLED = YES in Local.xcconfig); other builds keep
/// using ntfy. The device token is stored in Supabase so the server can push.
@MainActor
@Observable
final class Push {
    static let shared = Push()

    static var isEnabled: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "PushEnabled") as? String)?.uppercased() == "YES"
    }

    private(set) var status: UNAuthorizationStatus = .notDetermined
    private(set) var token: String?
    /// Product link from a tapped notification, opened by the main view.
    var pendingURL: URL?

    /// Asks once for permission, then registers with Apple; called after sign-in.
    func start() async {
        guard Self.isEnabled else { return }
        let center = UNUserNotificationCenter.current()
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
        await refreshStatus()
        if status == .authorized || status == .provisional {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    func refreshStatus() async {
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func didRegister(_ deviceToken: Data) {
        token = deviceToken.map { String(format: "%02x", $0) }.joined()
        Store.deviceToken = token
    }
}

/// Receives the device token and notification taps.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Set by the app so a new token can be saved for the signed-in user.
    @MainActor static var onToken: ((String) -> Void)?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in
            Push.shared.didRegister(deviceToken)
            if let token = Push.shared.token { AppDelegate.onToken?(token) }
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        print("APNs registration failed:", error.localizedDescription)
    }

    /// Show notifications while the app is open too.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    /// Tapping a stock notification opens the product.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let link = response.notification.request.content.userInfo["url"] as? String,
              let url = URL(string: link) else { return }
        await MainActor.run { Push.shared.pendingURL = url }
    }
}
