import SwiftUI

/// "Ayarlar" tab: tracking on/off, notifications (iPhone push / ntfy), sizes, quiet hours, appearance, check frequency.
struct SettingsView: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var topic = ""
    @State private var message: String?
    @State private var showNtfy = false
    @State private var isTesting = false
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
                            : anyChannel ? "Takip açık · bildirimler bağlı" : "Takip açık · bildirim kurulmadı",
                        statusColor: store.isPaused ? .gray : anyChannel ? Palette.inStock : Palette.warning,
                        statusAnimated: !store.isPaused
                    ) {
                        EmptyView()
                    } content: {
                        EmptyView()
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

                MySizesSection()

                QuietHoursSection()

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

    private var push: Push { Push.shared }
    private var pushOn: Bool { Push.isEnabled && (push.status == .authorized || push.status == .provisional) }
    private var anyChannel: Bool { pushOn || savedTopic != nil }

    private var notifications: some View {
        Section {
            if Push.isEnabled {
                HStack {
                    Label("iPhone bildirimleri", systemImage: "iphone.radiowaves.left.and.right")
                    Spacer()
                    Pill(text: pushOn ? "Açık" : push.status == .denied ? "Kapalı" : "İzin yok",
                         systemImage: pushOn ? "checkmark" : "xmark",
                         color: pushOn ? Palette.inStock : Palette.warning)
                }
                if push.status == .denied {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: { Label("iPhone Ayarlar'ında izin ver", systemImage: "gear") }
                } else if !pushOn {
                    Button { Task { await push.start() } } label: {
                        Label("Bildirimlere izin ver", systemImage: "bell.badge")
                    }
                }
            }
            DisclosureGroup(isExpanded: $showNtfy) {
                HStack {
                    TextField("Kanal adı", text: $topic)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.callout.monospaced())
                    Button("Yeni") { topic = Self.randomTopic() }.buttonStyle(.bordered).controlSize(.small)
                }
                if topic != (savedTopic ?? "") {
                    Button(topic.isEmpty ? "Kanalı kaldır" : "Kanalı kaydet") {
                        Task {
                            try? await store.saveNtfyTopic(topic.trimmingCharacters(in: .whitespaces))
                            message = topic.isEmpty ? "ntfy kanalı kaldırıldı." : "Kaydedildi. Şimdi ntfy'da abone olun."
                        }
                    }
                }
                if let current = savedTopic {
                    Button {
                        if let url = URL(string: "ntfy://ntfy.sh/\(current)") { openURL(url) }
                    } label: { Label("ntfy uygulamasında abone ol", systemImage: "arrow.up.forward.app") }
                }
            } label: {
                HStack {
                    Label("ntfy", systemImage: "bell")
                    Spacer()
                    Text(savedTopic == nil ? (Push.isEnabled ? "İsteğe bağlı" : "Kurulmadı") : "Bağlı")
                        .font(.subheadline).foregroundStyle(savedTopic == nil ? Color.secondary : Palette.inStock)
                }
            }
            Button {
                Task { await sendTest() }
            } label: {
                HStack {
                    Label("Test bildirimi gönder", systemImage: "paperplane.fill")
                        .font(.body.weight(.semibold))
                    if isTesting { Spacer(); ProgressView() }
                }
            }
            .disabled(isTesting)
        } header: {
            FormHeader("Bildirimler")
        } footer: {
            Text(Push.isEnabled
                 ? "Stok gelince iPhone'una doğrudan bildirim gelir; stok bildirimleri Odak modunu delecek şekilde \"zamana duyarlı\" gönderilir. ntfy isteğe bağlı ikinci kanaldır."
                 : "App Store'dan ücretsiz \"ntfy\" uygulamasını kurun, \"Yeni\" ile kanal oluşturup kaydedin, sonra abone olun. Kanal adını bilen herkes bildirimleri görebilir; paylaşmayın.")
        }
        .task { await push.refreshStatus() }
        .onAppear { if !Push.isEnabled { showNtfy = true } }
    }

    private func sendTest() async {
        guard anyChannel else {
            message = Push.isEnabled
                ? "Önce \"Bildirimlere izin ver\"e dokunun."
                : "Önce bildirim kanalını kurun:\n1. App Store'dan ücretsiz \"ntfy\" uygulamasını kurun.\n2. Burada \"Yeni\" ve \"Kanalı kaydet\"e dokunun.\n3. \"ntfy uygulamasında abone ol\"a dokunun.\nSonra test butonuna tekrar basın."
            return
        }
        isTesting = true
        defer { isTesting = false }
        do {
            let r = try await store.sendTestNotification()
            if r.sent {
                message = "Test bildirimi gönderildi; birkaç saniye içinde gelmeli."
            } else if pushOn && r.devices == 0 {
                message = "Bu iPhone sunucuya henüz kaydolmadı. Uygulamayı kapatıp açın, sonra tekrar deneyin."
            } else if pushOn && !r.push {
                message = "Sunucuda Apple bildirim anahtarı henüz kurulmadı."
            } else {
                message = "Gönderilemedi. ntfy kullanıyorsanız kanala abone olduğunuzdan emin olun."
            }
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
