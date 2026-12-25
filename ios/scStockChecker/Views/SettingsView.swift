import SwiftUI

/// "Ayarlar" tab: a short list of topics with their current state; each opens its own page.
struct SettingsView: View {
    @Environment(Store.self) private var store
    @State private var showGuide = false
    @AppStorage(AppTheme.storageKey) private var theme: AppTheme = .system
    @AppStorage(ZaraAccount.signedInKey) private var isSignedIn = false
    @AppStorage(ZaraAccount.checkoutKey) private var goesToCheckout = false
    @AppStorage(CardVault.savedKey) private var hasCard = false

    private var pushOn: Bool { Push.shared.isOn }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HeroPanel(
                        eyebrow: "Uygulama",
                        title: "Ayarlar",
                        status: store.isPaused ? "Takip kapalı"
                            : pushOn ? "Takip açık · bildirimler bağlı" : "Takip açık · bildirim kurulmadı",
                        statusColor: store.isPaused ? .gray : pushOn ? Palette.inStock : Palette.warning,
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
                        SettingsLabel("Stok takibi", icon: "dot.radiowaves.left.and.right", color: store.isPaused ? .gray : .green)
                    }
                    .tint(Palette.inStock)
                } footer: {
                    Text(store.isPaused ? "Kapalı: ürünlerin kontrol edilmiyor, bildirim gelmiyor." : "Açık: ürünlerin düzenli olarak kontrol ediliyor.")
                }

                Section(header: FormHeader("Takip")) {
                    NavigationLink { NotificationSettingsView() } label: {
                        SettingsLabel("Bildirimler", icon: "bell.badge.fill", color: .red,
                                      value: pushOn ? "Açık" : "Kapalı", needsAttention: !pushOn)
                    }
                    NavigationLink { MySizesView() } label: {
                        SettingsLabel("Bedenlerim", icon: "ruler.fill", color: .orange, value: sizes)
                    }
                    NavigationLink { QuietHoursView() } label: {
                        SettingsLabel("Sessiz saatler", icon: "moon.fill", color: .indigo, value: quiet)
                    }
                    NavigationLink { FrequencySettingsView() } label: {
                        SettingsLabel("Kontrol sıklığı", icon: "timer", color: .blue)
                    }
                }

                Section(header: FormHeader("Zara alışverişi")) {
                    NavigationLink { ZaraAccountView() } label: {
                        SettingsLabel("Zara hesabı", icon: "person.fill", color: .black,
                                      value: isSignedIn ? "Bağlı" : "Bağlı değil", needsAttention: !isSignedIn)
                    }
                    NavigationLink { CheckoutSettingsView() } label: {
                        SettingsLabel("Stok gelince", icon: "bag.fill", color: .pink, value: goesToCheckout ? "Ödemeye ilerle" : "Sepete ekle")
                    }
                    NavigationLink { CardView() } label: {
                        SettingsLabel("Kartım", icon: "creditcard.fill", color: .teal, value: hasCard ? "Kayıtlı" : "Yok")
                    }
                }

                Section(header: FormHeader("Uygulama")) {
                    Picker(selection: $theme) {
                        ForEach(AppTheme.allCases) { Text($0.label).tag($0) }
                    } label: {
                        SettingsLabel("Tema", icon: "circle.lefthalf.filled", color: .gray)
                    }
                    .pickerStyle(.menu)
                    NavigationLink { ChangePasswordView() } label: {
                        SettingsLabel("Şifre değiştir", icon: "key.fill", color: .gray)
                    }
                    Button { showGuide = true } label: {
                        SettingsLabel("Nasıl kullanılır", icon: "questionmark", color: .gray)
                    }
                    .tint(.primary)
                    SettingsLabel("Sürüm", icon: "info", color: .gray, value: version)
                }
            }
            .contentMargins(.top, 4, for: .scrollContent)
            .heroPage()
            .sheet(isPresented: $showGuide) { GuideView() }
            .task { await Push.shared.refreshStatus() }
        }
    }

    private var sizes: String {
        let all = [store.profile?.sizeLetter, store.profile?.sizeNumber, store.profile?.sizeShoe].compactMap { $0 }.filter { !$0.isEmpty }
        return all.isEmpty ? "Seçilmedi" : all.joined(separator: " · ")
    }

    private var quiet: String {
        guard let p = store.profile, p.quietEnabled else { return "Kapalı" }
        return String(format: "%02d:00–%02d:00", p.quietStart, p.quietEnd)
    }

    private var version: String {
        [Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-",
         (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String).map { "(\($0))" } ?? ""].joined(separator: " ")
    }
}

/// One settings row: coloured icon, name and the current value.
struct SettingsLabel: View {
    let title: String
    let icon: String
    let color: Color
    var value: String?
    var needsAttention = false

    init(_ title: String, icon: String, color: Color, value: String? = nil, needsAttention: Bool = false) {
        self.title = title
        self.icon = icon
        self.color = color
        self.value = value
        self.needsAttention = needsAttention
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(color.gradient, in: .rect(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.15)) }
                .accessibilityHidden(true)
            Text(title).foregroundStyle(.primary)
            Spacer(minLength: 8)
            if let value {
                Text(value)
                    .font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(needsAttention ? Palette.warning : .secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct NotificationSettingsView: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var message: String?
    @State private var isTesting = false

    private var push: Push { Push.shared }
    private var pushOn: Bool { push.isOn }

    var body: some View {
        Form {
            Section {
                if !Push.isEnabled {
                    Label("Bu derlemede iPhone bildirimleri kapalı. Ücretli Apple Developer hesabıyla Local.xcconfig'de PUSH_ENABLED = YES yapıp yeniden derle.",
                          systemImage: "bell.slash")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    HStack {
                        Text("iPhone bildirimleri")
                        Spacer()
                        Pill(text: pushOn ? "Açık" : push.status == .denied ? "Kapalı" : "İzin yok",
                             systemImage: pushOn ? "checkmark" : "xmark",
                             color: pushOn ? Palette.inStock : Palette.warning)
                    }
                    if push.status == .denied {
                        Button("iPhone Ayarları'nda izin ver") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    } else if !pushOn {
                        Button("Bildirimlere izin ver") { Task { await push.start() } }
                    }
                }
            } footer: {
                Text("Bedenin stoğa girince haber verir. Odak modundayken de gelir.")
            }
            Section {
                Button { Task { await sendTest() } } label: {
                    HStack {
                        Text("Test bildirimi gönder")
                        if isTesting { Spacer(); ProgressView() }
                    }
                }
                .disabled(isTesting)
            } footer: {
                Text("Dikkat: Test bildirimine dokununca listendeki gerçek bir ürün Zara sepetine eklenebilir.")
            }
        }
        .navigationTitle("Bildirimler")
        .navigationBarTitleDisplayMode(.inline)
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {}
        .task { await push.refreshStatus() }
    }

    private func sendTest() async {
        guard pushOn else {
            message = Push.isEnabled ? "Önce \"Bildirimlere izin ver\"e dokun." : "Bu derlemede iPhone bildirimleri kapalı."
            return
        }
        isTesting = true
        defer { isTesting = false }
        do {
            let r = try await store.sendTestNotification()
            if r.sent {
                message = "Test bildirimi gönderildi; birkaç saniye içinde gelmeli."
            } else if r.devices == 0 {
                message = "Bu iPhone sunucuya henüz kaydolmadı. Uygulamayı kapatıp aç, sonra tekrar dene."
            } else if !r.push {
                message = "Sunucuda Apple bildirim anahtarı henüz kurulmadı."
            } else {
                message = "Apple bildirimi kabul etmedi; birazdan tekrar dene."
            }
        } catch {
            message = "Gönderilemedi: \(error.localizedDescription)"
        }
    }
}

struct MySizesView: View {
    var body: some View {
        Form { MySizesSection() }
            .navigationTitle("Bedenlerim").navigationBarTitleDisplayMode(.inline)
    }
}

struct QuietHoursView: View {
    var body: some View {
        Form { QuietHoursSection() }
            .navigationTitle("Sessiz saatler").navigationBarTitleDisplayMode(.inline)
    }
}

struct FrequencySettingsView: View {
    @Environment(Store.self) private var store

    var body: some View {
        Form {
            Section { LoadGauge() }
            Section {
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
                    NavigationLink { TierEditView(tier: nil) } label: { Label("Grup ekle", systemImage: "plus.circle") }
                }
            } header: {
                FormHeader("Gruplar")
            } footer: {
                Text("Her ürün bir gruptadır, başlangıçta Normal. Grubunu ürünün sayfasından değiştirebilirsin. \"Otomatik öncelik\" açık ürünler, bedenin gelme ihtimali artınca kendiliğinden daha sık kontrol edilir.")
            }
        }
        .navigationTitle("Kontrol sıklığı")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What a restock of a picked size does in Zara: stop at the cart, or go on to the payment.
struct CheckoutSettingsView: View {
    @AppStorage(ZaraAccount.checkoutKey) private var goesToCheckout = false
    @AppStorage(ZaraAccount.contractKey) private var acceptsContract = false
    @AppStorage(ZaraAccount.addressLabelKey) private var address = ""

    var body: some View {
        Form {
            Section {
                choice("Sepete ekle", "Beden sepete eklenir, Zara uygulaması sepetle açılır.", selected: !goesToCheckout) { goesToCheckout = false }
                choice("Ödemeye ilerle", "Sepete eklenir; seçtiğin adresle ödemeye doğru ilerler.", selected: goesToCheckout) { goesToCheckout = true }
            } header: {
                FormHeader("Bildirime basınca")
            } footer: {
                Text("Seçtiğin tek beden geldiyse doğrudan yapılır. Beden seçmediysen ya da birden fazla beden geldiyse uygulama önce hangi bedeni istediğini sorar.")
            }
            if goesToCheckout {
                Section {
                    NavigationLink { AddressView() } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Teslimat adresi")
                            Text(address.isEmpty ? "Seçilmedi: Zara'nın seçtiği adres kullanılır" : address)
                                .font(.footnote).foregroundStyle(address.isEmpty ? Palette.warning : .secondary)
                        }
                    }
                    Toggle("Satış sözleşmesini de onayla", isOn: $acceptsContract).tint(Palette.inStock)
                } footer: {
                    Text(acceptsContract
                         ? "Uygulama her siparişte Zara'nın Mesafeli Satış Sözleşmesi'ni senin adına onaylar ve doğrudan kart ekranını açar."
                         : "Kapalıyken sözleşme ekranında durur, \"Onayla\"ya sen basarsın.")
                }
            }
            Section(header: FormHeader("Ödemeye ilerlerken")) {
                Label("Uygulama \"Devam et\"e basar. Bu, Zara'nın Satın Alma Koşulları'nı senin adına kabul etmek sayılır.", systemImage: "doc.text")
                Label("Kartın kayıtlıysa Face ID ile yazılır. CVV'yi sen girersin, \"Ödemeyi onayla\"ya her zaman sen basarsın.", systemImage: "hand.tap")
                Label("Bir adım takılırsa Zara'da sepetin açılır.", systemImage: "arrow.uturn.backward")
            }
            .font(.footnote).foregroundStyle(.secondary)
        }
        .navigationTitle("Stok gelince")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ title: String, _ detail: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                    Text(detail).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(selected ? Palette.inStock : .secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
