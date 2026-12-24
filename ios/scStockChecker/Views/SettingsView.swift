import SwiftUI

/// "Ayarlar" tab: tracking on/off, notifications (iPhone push), sizes, quiet hours, appearance, check frequency.
struct SettingsView: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var message: String?
    @State private var isTesting = false
    @AppStorage(AppTheme.storageKey) private var theme: AppTheme = .system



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
                    .disabled(!store.isAdmin)
                } footer: {
                    Text(!store.isAdmin
                         ? "Takibi herkes için açıp kapatmak yöneticiye ait. Kendi ürünlerini ürün detayındaki \"Takip et\" anahtarıyla durdurabilirsin."
                         : store.isPaused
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
                        let row = TierRow(tier: tier, count: store.items.filter { store.tier(of: $0)?.id == tier.id }.count)
                        if store.isAdmin {
                            NavigationLink { TierEditView(tier: tier) } label: { row }
                                .deleteDisabled(tier.isBuiltIn)
                        } else {
                            row.deleteDisabled(true)
                        }
                    }
                    .onDelete { offsets in
                        for tier in offsets.map({ store.tiers[$0] }) where !tier.isBuiltIn {
                            Task { try? await store.deleteTier(tier) }
                        }
                    }
                    if store.isAdmin {
                        NavigationLink {
                            TierEditView(tier: nil)
                        } label: {
                            Label("Sıklık grubu ekle", systemImage: "plus.circle")
                        }
                    }
                } header: {
                    FormHeader("Kontrol sıklığı")
                } footer: {
                    Text("Her ürün bir gruba bağlıdır (varsayılan Normal); ürün detayından, ürüne basılı tutarak veya liste menüsünden (⋯) tüm liste için değiştirebilirsiniz. \"Otomatik öncelik\" açık ürünler; istenen beden yakında olduğunda, son 1 saatte tükendiğinde ya da genelde geldiği saatte Öncelikli hızda kontrol edilir. Silinen gruptaki ürünler Normal'e döner.")
                }

                Section {
                    LabeledContent("Sürüm", value: [
                        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-",
                        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String).map { "(\($0))" } ?? "",
                    ].joined(separator: " "))
                } header: {
                    FormHeader("Uygulama")
                }
            }
            .contentMargins(.top, 4, for: .scrollContent)
            .heroPage()
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {}
        }
    }

    private var push: Push { Push.shared }
    private var pushOn: Bool { Push.isEnabled && (push.status == .authorized || push.status == .provisional) }
    private var anyChannel: Bool { pushOn }

    private var notifications: some View {
        Section {
            if !Push.isEnabled {
                Label("Bu derlemede iPhone bildirimleri kapalı. Ücretli Apple Developer hesabıyla Local.xcconfig'de PUSH_ENABLED = YES yapıp yeniden derleyin.",
                      systemImage: "bell.slash")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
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
            if let logon = URL(string: "https://www.zara.com/tr/tr/logon") {
                Button { Push.shared.cartRequest = CartRequest(url: logon) } label: {
                    Label("Zara hesabına giriş yap", systemImage: "bag")
                }
                NavigationLink { ZaraAccountView() } label: {
                    Label("Otomatik Zara girişi", systemImage: "key")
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
            Text("Bedenin stoğa girince iPhone'una bildirim gelir. Stok bildirimleri \"zamana duyarlı\" gönderilir, Odak modundayken de gelir. Zara'da tek beden geldiyse bildirime basınca o beden sepete eklenir ve Zara uygulaması açılır (önce Zara hesabına giriş yap); test bildirimi de gerçek bir ürünü sepete ekler.")
        }
        .task { await push.refreshStatus() }
    }

    private func sendTest() async {
        guard pushOn else {
            message = Push.isEnabled ? "Önce \"Bildirimlere izin ver\"e dokunun." : "Bu derlemede iPhone bildirimleri kapalı."
            return
        }
        isTesting = true
        defer { isTesting = false }
        do {
            let r = try await store.sendTestNotification()
            if r.sent {
                message = "Test bildirimi gönderildi; birkaç saniye içinde gelmeli."
            } else if r.devices == 0 {
                message = "Bu iPhone sunucuya henüz kaydolmadı. Uygulamayı kapatıp açın, sonra tekrar deneyin."
            } else if !r.push {
                message = "Sunucuda Apple bildirim anahtarı henüz kurulmadı."
            } else {
                message = "Apple bildirimi kabul etmedi; birazdan tekrar deneyin."
            }
        } catch {
            message = "Gönderilemedi: \(error.localizedDescription)"
        }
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
