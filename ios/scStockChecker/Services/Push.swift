import SwiftUI
import UserNotifications

/// Native iPhone notifications (APNs). Only in builds signed with a paid Apple
/// Developer team (PUSH_ENABLED = YES in Local.xcconfig). The device token is
/// stored in Supabase so the server can push.
@MainActor
@Observable
final class Push {
    static let shared = Push()

    static var isEnabled: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "PushEnabled") as? String)?.uppercased() == "YES"
    }

    private(set) var status: UNAuthorizationStatus = .notDetermined
    /// Allowed on this iPhone and built in.
    var isOn: Bool { Self.isEnabled && (status == .authorized || status == .provisional) }
    private(set) var token: String?
    /// Product link from a tapped notification, opened by the main view.
    var pendingURL: URL?
    /// Restock tapped in a notification, shown in the in-app Zara page.
    var cartRequest: CartRequest?
    /// Restock whose size the user picks first, asked by the app.
    var sizeChoice: SizeChoice?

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
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        // Long-press buttons on stock notifications (the server sets category STOCK).
        let open = UNNotificationAction(identifier: "OPEN", title: "Mağazada aç",
                                        options: [.foreground], icon: UNNotificationActionIcon(systemImageName: "bag.fill"))
        let bought = UNNotificationAction(identifier: "BOUGHT", title: "Aldım, takibi bitir",
                                          options: [], icon: UNNotificationActionIcon(systemImageName: "checkmark.circle"))
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "STOCK", actions: [open, bought], intentIdentifiers: []),
        ])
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

    /// Tapping a stock notification (or "Zara'da aç") opens the product; "Aldım" stops tracking it.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        if response.actionIdentifier == "BOUGHT" {
            guard info["test"] == nil, let raw = info["item_id"] as? String, let id = UUID(uuidString: raw) else { return }
            try? await Store.markBought(true, itemId: id)
            return
        }
        CartLog.add("tapped: \(response.actionIdentifier) sizes=\(info["sizes"] ?? "none") url=\(info["url"] ?? "none")")
        guard let link = info["url"] as? String, let url = URL(string: link) else { return }
        // Only the picked size came in at Zara (the server decides): put it in the cart, then the Zara app opens on the cart.
        if let sizes = info["sizes"] as? [String], sizes.count == 1, CartRequest.supports(url) {
            await MainActor.run { Push.shared.cartRequest = CartRequest(url: url, sizes: sizes) }
            return
        }
        // Several or unpicked sizes at Zara: ask which one. "Mağazada aç" still opens the store.
        if response.actionIdentifier != "OPEN", CartRequest.supports(url),
           let raw = info["item_id"] as? String, let id = UUID(uuidString: raw) {
            await MainActor.run { Push.shared.cartRequest = nil; Push.shared.sizeChoice = SizeChoice(itemId: id, url: url) }
            return
        }
        // Everything else goes to the store (its app if installed); the app view is only the fallback.
        let opened = await UIApplication.shared.open(url)
        if !opened { await MainActor.run { Push.shared.pendingURL = url } }
    }
}
