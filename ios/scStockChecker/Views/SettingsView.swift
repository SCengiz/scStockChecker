import SwiftUI

/// "Ayarlar" tab: tracking on/off, notifications (ntfy), appearance, check frequency, app expiry.
struct SettingsView: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var topic = ""
    @State private var message: String?
    @AppStorage(AppTheme.storageKey) private var theme: AppTheme = .system


    private var savedTopic: String? { store.profile?.ntfyTopic.flatMap { $0.isEmpty ? nil : $0 } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HeroPanel(
                        eyebrow: "Uygulama",
                        title: "Ayarlar",
                        status: store.isPaused ? "Takip kapalı"
                            : savedTopic == nil ? "Takip açık · bildirim kurulmadı" : "Takip açık · bildirimler bağlı",
                        statusColor: store.isPaused ? .gray : savedTopic == nil ? Palette.warning : Palette.inStock,
                        statusAnimated: !store.isPaused
                    ) {
                        EmptyView()
                    } content: {
                        let loadPct = Int((store.estimatedLoad() / Store.requestBudget * 100).rounded())
                        let daysLeft = AppExpiry.date.map { max(0, Int(ceil($0.timeIntervalSinceNow / 86400))) }
                        HeroStats(stats: [
                            .init(value: "%\(loadPct)", label: "Yük",
                                  color: LoadLevel(ratio: Double(loadPct) / 100).color),
                            .init(value: "\(store.tiers.count)", label: "Sıklık grubu"),
                            .init(value: daysLeft.map { "\($0)" } ?? "—", label: "Gün kaldı",
                                  color: (daysLeft ?? 7) <= 1 ? Palette.soldOut : (daysLeft ?? 7) <= 2 ? Palette.warning : .primary),
                        ])
                    } decoration: {
                        Image(systemName: "gearshape.2.fill")
                            .font(.system(size: 54)).foregroundStyle(Palette.priority.opacity(0.12))
                            .padding(18)
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

                Section {
                    Toggle(isOn: Binding(
                        get: { !store.isPaused },
                        set: { on in Task { try? await store.setPaused(!on) } }
                    )) {
                        Label("Stok takibi", systemImage: store.isPaused ? "pause.circle" : "dot.radiowaves.left.and.right")
                    }
                    .tint(Palette.inStock)
                } footer: {
                    Text(store.isPaused
                         ? "Takip kapalı: sunucu hiçbir ürünü kontrol etmiyor ve bildirim göndermiyor. Tek tek ürünleri ürün detayından veya ürüne basılı tutarak da durdurabilirsiniz."
                         : "Kapatınca tüm kontroller durur. Tek bir ürünü durdurmak için ürün detayındaki \"Takip et\" anahtarını veya ürüne basılı tutunca açılan menüyü kullanın.")
                }

                notifications

                Section(header: FormHeader("Görünüm")) {
                    Picker(selection: $theme) {
                        ForEach(AppTheme.allCases) { Text($0.label).tag($0) }
                    } label: {
                        Label("Tema", systemImage: "circle.lefthalf.filled")
                    }
                    .pickerStyle(.menu)
                }

                Section {
                    LoadGauge()
                    ForEach(store.tiers) { tier in
                        NavigationLink {
                            TierEditView(tier: tier)
                        } label: {
                            TierRow(tier: tier, count: store.items.filter { store.tier(of: $0)?.id == tier.id }.count)
                        }
                        .deleteDisabled(tier.isBuiltIn)
                    }
                    .onDelete { offsets in
                        for tier in offsets.map({ store.tiers[$0] }) where !tier.isBuiltIn {
                            Task { try? await store.deleteTier(tier) }
                        }
                    }
                    NavigationLink {
                        TierEditView(tier: nil)
                    } label: {
                        Label("Sıklık grubu ekle", systemImage: "plus.circle")
                    }
                } header: {
                    FormHeader("Kontrol sıklığı")
                } footer: {
                    Text("Her ürün bir gruba bağlıdır (varsayılan Normal); ürün detayından, ürüne basılı tutarak veya liste menüsünden (⋯) tüm liste için değiştirebilirsiniz. \"Otomatik öncelik\" açık ürünler; istenen beden yakında olduğunda, son 1 saatte tükendiğinde ya da genelde geldiği saatte Öncelikli hızda kontrol edilir. Silinen gruptaki ürünler Normal'e döner.")
                }

                Section {
                    if let expiry = AppExpiry.date {
                        AppExpiryRow(expiry: expiry)
                    }
                    LabeledContent("Sürüm", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-")
                } header: {
                    FormHeader("Uygulama")
                }
            }
            .contentMargins(.top, 4, for: .scrollContent)
            .heroPage()
            .onAppear { topic = savedTopic ?? "" }
            .onChange(of: store.profile?.ntfyTopic) { _, new in topic = new ?? "" }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {}
        }
    }

    private var notifications: some View {
        Section {
            HStack {
                Label("Durum", systemImage: "bell.badge")
                Spacer()
                Pill(text: savedTopic == nil ? "Kurulmadı" : "Bağlı",
                     systemImage: savedTopic == nil ? "xmark" : "checkmark",
                     color: savedTopic == nil ? Palette.warning : Palette.inStock)
            }
            HStack {
                TextField("Kanal adı", text: $topic)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())
                Button("Yeni") { topic = Self.randomTopic() }.buttonStyle(.bordered).controlSize(.small)
            }
            if topic != (savedTopic ?? "") && !topic.isEmpty {
                Button("Kanalı kaydet") {
                    Task {
                        try? await store.saveNtfyTopic(topic.trimmingCharacters(in: .whitespaces))
                        message = "Kaydedildi. Şimdi ntfy'da abone olun."
                    }
                }
            }
            if let current = savedTopic {
                Button {
                    if let url = URL(string: "ntfy://ntfy.sh/\(current)") { openURL(url) }
                } label: { Label("ntfy uygulamasında abone ol", systemImage: "arrow.up.forward.app") }
            }
            Button {
                if let current = savedTopic {
                    Task { await sendTest(topic: current) }
                } else {
                    message = "Önce bildirim kanalını kurun:\n1. App Store'dan ücretsiz \"ntfy\" uygulamasını kurun.\n2. Burada \"Yeni\" ve \"Kanalı kaydet\"e dokunun.\n3. \"ntfy uygulamasında abone ol\"a dokunun.\nSonra test butonuna tekrar basın."
                }
            } label: {
                Label("Test bildirimi gönder", systemImage: "paperplane.fill")
                    .font(.body.weight(.semibold))
            }
        } header: {
            FormHeader("Bildirimler")
        } footer: {
            Text("App Store'dan ücretsiz \"ntfy\" uygulamasını kurun, \"Yeni\" ile kanal oluşturup kaydedin, sonra abone olun. Kanal adını bilen herkes bildirimleri görebilir; paylaşmayın.")
        }
    }

    private func sendTest(topic: String) async {
        var request = URLRequest(url: URL(string: "https://ntfy.sh")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let example = store.items.first
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "topic": topic,
            "title": "🟢 Test: \(example?.name ?? "Stok Takip")",
            "message": "Bildirimler çalışıyor. Dokununca ürün açılır.",
            "click": example?.productURL?.absoluteString ?? "https://www.zara.com/tr/",
            "priority": 5,
            "tags": ["shopping_bags"],
        ])
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            message = (response as? HTTPURLResponse)?.statusCode == 200
                ? "Test bildirimi gönderildi. Birkaç saniye içinde telefonunuza gelmeli; gelmezse ntfy uygulamasında bu kanala abone olduğunuzdan ve ntfy bildirim izninin açık olduğundan emin olun."
                : "Gönderilemedi."
        } catch {
            message = "Gönderilemedi: \(error.localizedDescription)"
        }
    }

    static func randomTopic() -> String {
        let chars = Array("abcdefghijkmnopqrstuvwxyz23456789")
        return "stok-" + String((0..<16).map { _ in chars.randomElement()! })
    }
}

enum AppTheme: String, CaseIterable, Identifiable {
    case system, light, dark

    static let storageKey = "appTheme"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "Sistem"
        case .light: "Açık"
        case .dark: "Koyu"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Days left before the free-Apple-ID install expires and must be rebuilt from Xcode.
struct AppExpiryRow: View {
    let expiry: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let seconds = expiry.timeIntervalSince(context.date)
            let days = Int(ceil(seconds / 86400))
            let color: Color = days <= 1 ? Palette.soldOut : days <= 2 ? Palette.warning : Palette.inStock
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Uygulama süresi", systemImage: "hourglass")
                    Spacer()
                    Text(seconds <= 0 ? "Doldu" : seconds < 86400 ? "\(Int(seconds / 3600)) saat kaldı" : "\(days) gün kaldı")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(color)
                }
                ProgressView(value: max(0, min(seconds / (7 * 86400), 1)))
                    .tint(color)
                Text("\(expiry.formatted(Date.FormatStyle(locale: Locale(identifier: "tr_TR")).day().month(.wide).hour().minute()))'de sona erer. Ondan önce Mac'te Xcode ile yeniden yükleyin; takip sunucuda devam ettiği için ürünleriniz ve ayarlarınız kaybolmaz.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        }
    }
}
