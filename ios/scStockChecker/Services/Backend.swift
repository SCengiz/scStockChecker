import Foundation
import Observation
import Supabase

enum AppConfig {
    static let supabaseURL: URL = {
        let raw = Bundle.main.object(forInfoDictionaryKey: "SupabaseURL") as? String ?? ""
        return URL(string: raw) ?? URL(string: "https://invalid.supabase.co")!
    }()

    static let supabaseKey = Bundle.main.object(forInfoDictionaryKey: "SupabaseAnonKey") as? String ?? ""

    static var isConfigured: Bool { !supabaseURL.absoluteString.contains("YOUR-PROJECT") && !supabaseKey.contains("YOUR-") }

    /// Keychain group shared by the app and its share extension, so both use the same session.
    static let keychainGroup = Bundle.main.object(forInfoDictionaryKey: "KeychainGroup") as? String
}

let supabase = SupabaseClient(
    supabaseURL: AppConfig.supabaseURL,
    supabaseKey: AppConfig.supabaseKey,
    options: SupabaseClientOptions(
        auth: .init(storage: KeychainLocalStorage(service: "supabase.gotrue.swift", accessGroup: AppConfig.keychainGroup))
    )
)

/// App-wide state: the signed-in session and the user's data.
@MainActor
@Observable
final class Store {
    var userId: UUID?
    var isRestoring = true
    var items: [TrackedItem] = []
    var watchlists: [Watchlist] = []
    var profile: Profile?
    var events: [StockEvent] = []
    var runs: [CheckRun] = []
    /// Check-frequency groups, built-in Normal and Öncelikli first.
    var tiers: [CheckTier] = []
    var settings: AppSettings?
    /// Only admins may pause tracking for everyone or edit check tiers (enforced by the database).
    var isAdmin = false
    var errorMessage: String?
    /// Bumped after every live reload, so screens with their own data (Log charts) refresh too.
    var liveTick = 0
    /// True while the live connection to the server is up.
    var isLive = false

    /// Most product requests per minute the server sends (same value as check-stock).
    static let requestBudget = 30.0

    var normalTier: CheckTier? { tiers.first { $0.key == "normal" } }
    var priorityTier: CheckTier? { tiers.first { $0.key == "priority" } }
    /// Seconds between checks for items in the Normal group.
    var checkInterval: Int { normalTier?.intervalSeconds ?? 30 }
    /// Seconds between checks for "hot" items (coming soon, just sold out, usual restock hour).
    var hotInterval: Int { priorityTier?.intervalSeconds ?? 10 }

    /// Items still being tracked (not marked as bought).
    var tracking: [TrackedItem] { items.filter { !$0.isBought } }

    func tier(of item: TrackedItem) -> CheckTier? {
        item.tierId.flatMap { id in tiers.first { $0.id == id } } ?? normalTier
    }

    /// Seconds between checks for an item right now (before load limiting).
    func interval(of item: TrackedItem) -> Int {
        let base = tier(of: item)?.intervalSeconds ?? checkInterval
        return item.hotReason != nil && item.autoPriority ? min(base, hotInterval) : base
    }

    /// Requests per minute the active items need, counting a product tracked twice once.
    /// `override` previews a change (e.g. a group's new interval) before saving it.
    func estimatedLoad(override: (tierId: UUID, seconds: Int)? = nil) -> Double {
        var fastest: [String: Int] = [:]
        for item in items where item.active {
            var base = tier(of: item)?.intervalSeconds ?? checkInterval
            if let override, (item.tierId ?? normalTier?.id) == override.tierId { base = override.seconds }
            var hot = hotInterval
            if let override, override.tierId == priorityTier?.id { hot = override.seconds }
            let iv = item.hotReason != nil && item.autoPriority ? min(base, hot) : base
            // A whole favourites list is checked with one request.
            let keys = item.watchlistIds.isEmpty
                ? [item.productURL?.absoluteString ?? item.url]
                : item.watchlistIds.map { "list:\($0)" }
            for key in keys { fastest[key] = min(fastest[key] ?? .max, iv) }
        }
        return fastest.values.reduce(0) { $0 + 60 / Double(max($1, 1)) }
    }

    /// Events newer than this were not seen in the history screen yet (bell badge).
    var eventsSeenAt: Date = (UserDefaults.standard.object(forKey: "eventsSeenAt") as? Date) ?? .distantPast {
        didSet { UserDefaults.standard.set(eventsSeenAt, forKey: "eventsSeenAt") }
    }
    var unseenEventCount: Int { events.filter { $0.isWanted && $0.startedAt > eventsSeenAt }.count }

    func item(id: UUID?) -> TrackedItem? { id.flatMap { id in items.first { $0.id == id } } }

    /// The session is stored in the keychain by the Supabase SDK, so the user stays
    /// signed in across launches until they sign out.
    func start() async {
        for await (event, session) in supabase.auth.authStateChanges {
            // "Oturumu açık bırak" was off: a new launch starts signed out.
            if event == .initialSession, session != nil, !Self.keepSignedIn {
                await signOut()
                continue // the .signedOut event that follows clears the state
            }
            userId = session?.user.id
            isRestoring = false
            if userId != nil { await reload() } else { clear() }
        }
    }

    /// "Oturumu açık bırak" on the sign-in screen; when off, the next launch asks to sign in again.
    static var keepSignedIn: Bool {
        get { UserDefaults.standard.object(forKey: "keepSignedIn") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "keepSignedIn") }
    }

    /// Users sign in with a short user name (e.g. "admin"); Supabase needs an email,
    /// so a bare name is mapped to <name>@stoktakip.app. Supabase also requires
    /// passwords of 6+ characters, so the typed password is wrapped the same way
    /// every time and accounts are created with the wrapped form.
    func signIn(username: String, password: String) async throws {
        let (email, wrapped) = Self.credentials(username, password)
        try await supabase.auth.signIn(email: email, password: wrapped)
    }

    private static func credentials(_ username: String, _ password: String) -> (email: String, password: String) {
        let name = username.trimmingCharacters(in: .whitespaces).lowercased()
        return (name.contains("@") ? name : "\(name)@stoktakip.app", "sc-\(password)-stoktakip")
    }

    /// Creates the account on the server (no email involved), then signs in.
    func signUp(username: String, password: String) async throws {
        let (email, wrapped) = Self.credentials(username, password)
        do {
            try await supabase.functions.invoke("sign-up", options: .init(body: ["email": email, "password": wrapped]))
        } catch FunctionsError.httpError(_, let data) {
            struct Failure: Decodable { let error: String }
            let message = (try? JSONDecoder().decode(Failure.self, from: data))?.error ?? "Kayıt olunamadı."
            throw NSError(domain: "signUp", code: 0, userInfo: [NSLocalizedDescriptionKey: message])
        }
        try await supabase.auth.signIn(email: email, password: wrapped)
    }

    /// Changes the signed-in user's password after checking the current one.
    /// Other devices signed in to the account are signed out.
    func changePassword(from current: String, to new: String) async throws {
        func failure(_ message: String) -> Error {
            NSError(domain: "changePassword", code: 0, userInfo: [NSLocalizedDescriptionKey: message])
        }
        guard let email = supabase.auth.currentUser?.email else { throw failure("Önce giriş yapmalısın.") }
        do {
            try await supabase.auth.signIn(email: email, password: Self.credentials(email, current).password)
        } catch let error as AuthError where error.errorCode == .invalidCredentials {
            throw failure("Şu anki şifre yanlış.")
        } catch {
            throw failure("Şifre kontrol edilemedi, bağlantını kontrol edip tekrar dene.")
        }
        do {
            try await supabase.auth.update(user: UserAttributes(password: Self.credentials(email, new).password))
        } catch {
            throw failure("Değişiklik onaylanmadı. Biraz sonra tekrar dene; olmazsa yeni şifren geçmiş olabilir.")
        }
        try? await supabase.auth.signOut(scope: .others)
    }

    func signOut() async {
        // This iPhone should stop getting the signed-out user's notifications.
        if let token = Self.deviceToken {
            _ = try? await supabase.from("device_tokens").delete().eq("token", value: token).execute()
        }
        try? await supabase.auth.signOut()
    }

    /// This iPhone's APNs token once registered (set by Push; nil in the share extension).
    static var deviceToken: String?

    /// Xcode builds talk to Apple's sandbox servers, TestFlight/App Store builds to production.
    static var pushEnvironment: String {
        #if DEBUG
        "sandbox"
        #else
        "production"
        #endif
    }

    /// Saves this iPhone's push token for the signed-in user (moves it if another user had it).
    func saveDeviceToken(_ token: String) async {
        guard userId != nil else { return }
        struct Row: Encodable { let token: String; let environment: String; let updated_at: Date }
        _ = try? await supabase.from("device_tokens")
            .upsert(Row(token: token, environment: Self.pushEnvironment, updated_at: .now), onConflict: "token")
            .execute()
    }

    struct TestResult: Decodable { let sent: Bool; let push: Bool; let devices: Int }

    /// Server-side test notification to every channel of the signed-in user.
    func sendTestNotification() async throws -> TestResult {
        try await supabase.functions.invoke("send-test")
    }

    private func clear() {
        items = []; watchlists = []; profile = nil; events = []; runs = []
    }

    func reload() async {
        do {
            async let items: [TrackedItem] = supabase.from("tracked_items")
                .select().order("created_at", ascending: false).execute().value
            async let lists: [Watchlist] = supabase.from("watchlists")
                .select().order("created_at", ascending: false).execute().value
            async let profiles: [Profile] = supabase.from("profiles").select().execute().value
            async let events: [StockEvent] = supabase.from("stock_events")
                .select().order("started_at", ascending: false).limit(200).execute().value
            async let runs: [CheckRun] = supabase.from("check_runs")
                .select().order("started_at", ascending: false).limit(100).execute().value
            async let settings: [AppSettings] = supabase.from("app_settings").select().execute().value
            async let tiers: [CheckTier] = supabase.from("check_tiers")
                .select().order("created_at").execute().value
            struct AdminRow: Decodable { let user_id: UUID }
            async let admins: [AdminRow] = supabase.from("admins").select().execute().value
            (self.items, self.watchlists, self.events, self.runs) = try await (items, lists, events, runs)
            self.settings = try await settings.first
            self.tiers = try await tiers.sorted { ($0.sortRank, $0.intervalSeconds) < ($1.sortRank, $1.intervalSeconds) }
            self.profile = try await profiles.first
            self.isAdmin = !((try? await admins) ?? []).isEmpty
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Live updates: the server announces finished check rounds, stock events and
    /// settings changes; the app reloads at once (changes arriving together are
    /// merged into one reload). Runs until the task is cancelled.
    func live() async {
        let channel = supabase.channel("live-\(UUID().uuidString.prefix(8))")
        let runs = channel.postgresChange(InsertAction.self, schema: "public", table: "check_runs")
        let events = channel.postgresChange(AnyAction.self, schema: "public", table: "stock_events")
        let settings = channel.postgresChange(UpdateAction.self, schema: "public", table: "app_settings")
        do {
            try await channel.subscribeWithError()
        } catch {
            return
        }
        isLive = true
        defer { isLive = false }
        await withTaskCancellationHandler {
            let (signals, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
            await withTaskGroup(of: Void.self) { group in
                group.addTask { for await _ in runs { signal.yield() } }
                group.addTask { for await _ in events { signal.yield() } }
                group.addTask { for await _ in settings { signal.yield() } }
                group.addTask { @MainActor in
                    for await _ in signals {
                        try? await Task.sleep(for: .milliseconds(400)) // let a burst settle
                        await self.reload()
                        self.liveTick += 1
                    }
                }
                await group.waitForAll()
            }
        } onCancel: {
            Task { await channel.unsubscribe() }
        }
    }

    func resolve(_ url: String) async throws -> ResolvedLink {
        try await supabase.functions.invoke("resolve-link", options: .init(body: ["url": url]))
    }

    func addItem(product: ResolvedProduct, color: ResolvedColor, wantedSizes: [String]) async throws {
        struct NewItem: Encodable {
            let brand, url, name: String
            let external_id, color_id, color_name: String
            let image_url: String?
            let price: Double?
            let currency: String?
            let wanted_sizes: [String]
            var standalone = true
        }
        // Already tracked through a list: keep the one row, mark it as added on its own.
        if let existing = items.first(where: { $0.url == product.url && ($0.colorId ?? "") == color.id }) {
            struct Standalone: Encodable { var standalone = true; let wanted_sizes: [String] }
            try await supabase.from("tracked_items").update(Standalone(wanted_sizes: wantedSizes))
                .eq("id", value: existing.id).execute()
            await reload()
            return
        }
        try await supabase.from("tracked_items").insert(NewItem(
            brand: product.brand, url: product.url, name: product.name,
            external_id: product.externalId, color_id: color.id, color_name: color.name,
            image_url: color.imageUrl, price: color.price, currency: product.currency,
            wanted_sizes: wantedSizes
        )).execute()
        await reload()
    }

    func addWatchlist(url: String, brand: String, name: String?, wantedSizes: [String]) async throws {
        struct NewList: Encodable {
            let brand, url: String
            let name: String?
            let wanted_sizes: [String]
        }
        try await supabase.from("watchlists")
            .insert(NewList(brand: brand, url: url, name: name, wanted_sizes: wantedSizes)).execute()
        await reload()
    }

    func updateWantedSizes(item: TrackedItem, sizes: [String]) async throws {
        try await supabase.from("tracked_items").update(["wanted_sizes": sizes]).eq("id", value: item.id).execute()
        await reload()
    }

    func setActive(item: TrackedItem, _ active: Bool) async throws {
        try await supabase.from("tracked_items").update(["active": active]).eq("id", value: item.id).execute()
        await reload()
    }

    func delete(item: TrackedItem) async throws {
        try await supabase.from("tracked_items").delete().eq("id", value: item.id).execute()
        items.removeAll { $0.id == item.id }
    }

    func updateWatchlistSizes(_ list: Watchlist, sizes: [String]) async throws {
        try await supabase.from("watchlists").update(["wanted_sizes": sizes]).eq("id", value: list.id).execute()
        try await supabase.from("tracked_items").update(["wanted_sizes": sizes]).contains("watchlist_ids", value: [list.id.uuidString]).execute()
        await reload()
    }

    func delete(watchlist: Watchlist) async throws {
        try await supabase.from("watchlists").delete().eq("id", value: watchlist.id).execute()
        await reload()
    }

    // MARK: Frequency groups

    func saveTier(id: UUID?, name: String, seconds: Int) async throws {
        struct Row: Encodable { let name: String; let interval_seconds: Int }
        let row = Row(name: name.trimmingCharacters(in: .whitespaces), interval_seconds: seconds)
        if let id {
            try await supabase.from("check_tiers").update(row).eq("id", value: id).execute()
        } else {
            try await supabase.from("check_tiers").insert(row).execute()
        }
        await reload()
    }

    func deleteTier(_ tier: CheckTier) async throws {
        try await supabase.from("check_tiers").delete().eq("id", value: tier.id).execute()
        await reload()
    }

    /// Put items in a group (nil = Normal) and check them under the new rate right away.
    func setTier(_ tierId: UUID?, for itemIds: [UUID]) async throws {
        struct Change: Encodable { let tier_id: UUID?; let next_check_at: Date }
        let id = tierId == normalTier?.id ? nil : tierId
        try await supabase.from("tracked_items").update(Change(tier_id: id, next_check_at: .now))
            .in("id", values: itemIds).execute()
        await reload()
    }

    /// Turns the checks of this user's products off or on; other users are not affected.
    func setPaused(_ paused: Bool) async throws {
        guard let userId else { return }
        struct Patch: Encodable { let paused: Bool }
        try await supabase.from("profiles").update(Patch(paused: paused)).eq("user_id", value: userId).execute()
        await reload()
    }

    var isPaused: Bool { profile?.paused ?? false }

    func setAutoPriority(_ on: Bool, for itemIds: [UUID]) async throws {
        try await supabase.from("tracked_items").update(["auto_priority": on]).in("id", values: itemIds).execute()
        await reload()
    }

    /// In-stock events of one item, newest first.
    /// Check runs per bucket since a date, newest first.
    func runBuckets(since: Date, bucketSeconds: Int) async -> [RunBucket] {
        struct Params: Encodable { let since: Date; let bucket_seconds: Int }
        return (try? await supabase.rpc("check_run_buckets", params: Params(since: since, bucket_seconds: bucketSeconds))
            .execute().value) ?? []
    }

    /// Individual runs since a date (newest first, at most `limit`).
    func runs(since: Date, limit: Int = 300) async -> [CheckRun] {
        (try? await supabase.from("check_runs").select()
            .gte("started_at", value: since.ISO8601Format())
            .order("started_at", ascending: false).limit(limit).execute().value) ?? []
    }

    func restocks(of item: TrackedItem) -> [StockEvent] {
        events.filter { $0.itemId == item.id && $0.kind == .inStock }
    }

    /// "Aldım": stop tracking and move to the bought list (or undo).
    func setBought(_ bought: Bool, item: TrackedItem) async throws {
        try await Self.markBought(bought, itemId: item.id)
        await reload()
    }

    /// Also used by the notification's "Aldım" button, without the app open.
    nonisolated static func markBought(_ bought: Bool, itemId: UUID) async throws {
        struct Patch: Encodable {
            let bought_at: Date?; let active: Bool
            enum CodingKeys: String, CodingKey { case bought_at, active }
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(bought_at, forKey: .bought_at)   // writes null when nil
                try c.encode(active, forKey: .active)
            }
        }
        try await supabase.from("tracked_items")
            .update(Patch(bought_at: bought ? .now : nil, active: !bought)).eq("id", value: itemId).execute()
    }

    /// Hedef fiyat (nil clears it: any price drop notifies again).
    func setTargetPrice(_ price: Double?, item: TrackedItem) async throws {
        struct Patch: Encodable {
            let target_price: Double?
            enum CodingKeys: String, CodingKey { case target_price }
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(target_price, forKey: .target_price)   // writes null when nil
            }
        }
        try await supabase.from("tracked_items")
            .update(Patch(target_price: price)).eq("id", value: item.id).execute()
        await reload()
    }

    /// Ask the server to re-read a favourites list on its next run (within ~10 s).
    func resync(_ list: Watchlist) async throws {
        struct Patch: Encodable {
            enum CodingKeys: String, CodingKey { case last_synced_at }
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encodeNil(forKey: .last_synced_at)
            }
        }
        try await supabase.from("watchlists").update(Patch()).eq("id", value: list.id).execute()
        await reload()
    }

    /// Sets wanted sizes to the user's own sizes on these items (those with a match).
    func applyMySizes(to items: [TrackedItem]) async throws -> Int {
        guard let mine = profile?.mySizes, !mine.isEmpty else { return 0 }
        var changed = 0
        for item in items {
            let matched = mine.matches(in: item.sizes.map(\.name))
            guard !matched.isEmpty, Set(matched) != Set(item.wantedSizes) else { continue }
            try await supabase.from("tracked_items").update(["wanted_sizes": matched]).eq("id", value: item.id).execute()
            changed += 1
        }
        await reload()
        return changed
    }

    struct ProfilePatch: Encodable {
        var size_letter: String?
        var size_number: String?
        var size_shoe: String?
        var auto_sizes: Bool
        var quiet_enabled: Bool
        var quiet_start: Int
        var quiet_end: Int

        enum CodingKeys: String, CodingKey {
            case size_letter, size_number, size_shoe, auto_sizes, quiet_enabled, quiet_start, quiet_end
        }

        // Explicit nulls, so clearing a size really clears it.
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(size_letter, forKey: .size_letter)
            try c.encode(size_number, forKey: .size_number)
            try c.encode(size_shoe, forKey: .size_shoe)
            try c.encode(auto_sizes, forKey: .auto_sizes)
            try c.encode(quiet_enabled, forKey: .quiet_enabled)
            try c.encode(quiet_start, forKey: .quiet_start)
            try c.encode(quiet_end, forKey: .quiet_end)
        }
    }

    func saveProfile(_ p: Profile) async throws {
        guard let userId else { return }
        let clean = { (s: String?) -> String? in
            let t = s?.trimmingCharacters(in: .whitespaces).uppercased() ?? ""
            return t.isEmpty ? nil : t
        }
        let patch = ProfilePatch(size_letter: clean(p.sizeLetter), size_number: clean(p.sizeNumber), size_shoe: clean(p.sizeShoe),
                                 auto_sizes: p.autoSizes, quiet_enabled: p.quietEnabled,
                                 quiet_start: p.quietStart, quiet_end: p.quietEnd)
        try await supabase.from("profiles").update(patch).eq("user_id", value: userId).execute()
        await reload()
    }

}
