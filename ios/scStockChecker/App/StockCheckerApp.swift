import SwiftUI

@main
struct StockCheckerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = Store()
    @AppStorage(AppTheme.storageKey) private var theme: AppTheme = .system
    /// Picked in the size question; opens once that sheet is gone.
    @State private var picked: CartRequest?

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .preferredColorScheme(theme.colorScheme)
                .fullScreenCover(item: Bindable(Push.shared).cartRequest) { StoreCartView(request: $0).id($0.id) }
                .sheet(item: Bindable(Push.shared).sizeChoice, onDismiss: {
                    if let picked { Push.shared.cartRequest = picked }
                    picked = nil
                }) { choice in
                    SizeChoiceView(choice: choice) { picked = $0; Push.shared.sizeChoice = nil }
                        .id(choice.id)
                        .environment(store)
                        .preferredColorScheme(theme.colorScheme)
                }
                .task {
                    #if DEBUG
                    // The owner's own yes, given outside the app: ACCEPT_CONTRACT=1 turns the setting on once.
                    if ProcessInfo.processInfo.environment["ACCEPT_CONTRACT"] == "1" {
                        UserDefaults.standard.set(true, forKey: ZaraAccount.contractKey)
                    }
                    // Try the cart page without a notification: CART_TEST="<url>|<size>[,<size>]".
                    if let raw = ProcessInfo.processInfo.environment["CART_TEST"]?.split(separator: "|"), raw.count == 2,
                       let url = URL(string: String(raw[0])) {
                        Push.shared.cartRequest = CartRequest(url: url, sizes: raw[1].split(separator: ",").map(String.init))
                    }
                    #endif
                    AppDelegate.onToken = { token in Task { await store.saveDeviceToken(token) } }
                    await store.start()
                }
        }
    }
}

struct RootView: View {
    @Environment(Store.self) private var store

    var body: some View {
        if !AppConfig.isConfigured {
            ContentUnavailableView(
                "Sunucu ayarı eksik",
                systemImage: "gearshape.2",
                description: Text("ios/Config/App.xcconfig içindeki SUPABASE_URL ve SUPABASE_ANON_KEY değerlerini doldurun.")
            )
        } else if store.isRestoring {
            SplashView()
        } else if store.userId == nil {
            LoginView()
        } else {
            MainTabView()
        }
    }
}

struct MainTabView: View {
    @Environment(Store.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        TabView {
            ItemsView()
                .tabItem { Label("Takip", systemImage: "bag") }
            LogView()
                .tabItem { Label("Log", systemImage: "waveform.path.ecg") }
            StatsView()
                .tabItem { Label("İstatistik", systemImage: "chart.bar.xaxis") }
            SettingsView()
                .tabItem { Label("Ayarlar", systemImage: "gearshape") }
        }
        // Ask for notification permission once signed in, and register this iPhone.
        .task(id: store.userId) {
            await Push.shared.start()
            if let token = Push.shared.token { await store.saveDeviceToken(token) }
        }
        // A tapped stock notification opens the product.
        .onChange(of: Push.shared.pendingURL) { _, url in
            guard let url else { return }
            Push.shared.pendingURL = nil
            openURL(url)
        }
        // Live: the server pushes each finished check round; the screens update at once.
        .task(id: scenePhase) {
            guard scenePhase == .active, store.userId != nil else { return }
            await store.live()
        }
        // The server checks every 10-30 s; refresh while the app is open so new results show up quickly.
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await store.reload()
                // Safety net when the live connection is down; otherwise live updates do the work.
                try? await Task.sleep(for: .seconds(store.isLive ? 60 : 10))
            }
        }
    }
}
