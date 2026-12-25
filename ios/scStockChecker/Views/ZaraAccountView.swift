import SwiftUI

/// Saves the user's Zara sign-in on this iPhone, for signing in again by itself.
struct ZaraAccountView: View {
    @State private var saved = ZaraAccount.email
    @State private var email = ""
    @State private var password = ""
    @State private var failed = false
    @State private var justSaved = false
    /// A sign-in running out of sight.
    @State private var signIn: CartModel?
    @State private var isChecking = false
    @AppStorage(ZaraAccount.signedInKey) private var isSignedIn = false
    @AppStorage(ZaraAccount.checkedAtKey) private var checkedAt = 0.0
    @AppStorage(ZaraAccount.checkoutKey) private var goesToCheckout = false

    private var trimmed: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section {
                HStack {
                    Label("Zara oturumu", systemImage: "bag")
                    Spacer()
                    ZaraStatusPill()
                }
                if checkedAt > 0 {
                    LabeledContent("Son kontrol", value: Date(timeIntervalSince1970: checkedAt).formatted(.relative(presentation: .named)))
                }
                switch signIn?.status {
                case nil:
                    Button(isSignedIn ? "Oturumu kontrol et" : "Giriş yap", systemImage: "arrow.clockwise") { startSignIn() }
                case .signedIn:
                    Label(isChecking ? "Oturum açık" : "Giriş yapıldı", systemImage: "checkmark.circle.fill")
                        .font(.body.weight(.semibold)).foregroundStyle(Palette.inStock)
                        .task {
                            // Back to the button after it has been read.
                            try? await Task.sleep(for: .seconds(4))
                            if !Task.isCancelled { signIn = nil }
                        }
                case .preparing, .signingIn:
                    HStack(spacing: 10) { ProgressView(); Text(isChecking ? "Kontrol ediliyor…" : "Giriş yapılıyor…").foregroundStyle(.secondary) }
                default:
                    Label("Giriş yapılamadı", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Palette.warning)
                    Button("Zara sayfasında kendim gireyim", systemImage: "safari") { openPage() }
                }
                if isSignedIn {
                    Button("Zara'dan çıkış yap", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        Task { signIn = nil; await ZaraAccount.signOut() }
                    }
                }
            } footer: {
                Text("Durum, Zara sayfası en son açıldığında görülen haldir. Çıkış sadece bu uygulamadaki Zara sayfasını etkiler; Zara uygulaman açık kalır.")
            }
            Section {
                Toggle(isOn: $goesToCheckout) { Label("Ödemeye kadar ilerle", systemImage: "arrow.right.circle") }
                    .tint(Palette.inStock)
                NavigationLink { CardView() } label: { Label("Kartım", systemImage: "creditcard") }
            } footer: {
                Text("Açıkken seçtiğin beden sepete eklenince uygulama sadece o ürünle, Zara'daki kayıtlı adresine göre sözleşme ekranına kadar ilerler. Bunun için \"Devam et\"e basar; bu, Zara'nın Satın Alma Koşulları'nı senin adına kabul etmek sayılır. Sözleşmeyi, kartını ve ödemeyi her zaman sen onaylarsın. Bir adım takılırsa Zara'da sepetin açılır.")
            }
            if let saved {
                Section {
                    if justSaved {
                        Label("Kaydedildi", systemImage: "checkmark.circle.fill")
                            .font(.body.weight(.semibold)).foregroundStyle(Palette.inStock)
                    }
                    LabeledContent("Kayıtlı hesap", value: saved)
                    Button("Bilgileri sil", systemImage: "trash", role: .destructive) {
                        ZaraAccount.delete()
                        self.saved = nil
                        justSaved = false
                    }
                } footer: {
                    Text(ZaraAccount.isBlocked
                         ? "Son otomatik giriş tamamlanmadı, bu yüzden tekrar denenmiyor. Bilgileri yeniden kaydet ya da Zara sayfasında bir kez kendin giriş yap."
                         : "Zara oturumu kapanırsa uygulama bu hesapla yeniden giriş yapar.")
                }
            }
            Section {
                TextField("E-posta", text: $email)
                    .textContentType(.username).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Zara şifresi", text: $password).textContentType(.password)
                Button("Kaydet ve giriş yap") {
                    if ZaraAccount.save(email: trimmed, password: password) {
                        saved = ZaraAccount.email
                        email = ""
                        password = ""
                        justSaved = true
                        startSignIn()
                    } else {
                        failed = true
                    }
                }
                .disabled(!trimmed.contains("@") || password.isEmpty)
            } header: {
                FormHeader(saved == nil ? "Hesabını ekle" : "Hesabı değiştir")
            } footer: {
                Text("Bilgiler sadece bu iPhone'un Anahtar Zinciri'nde saklanır; sunucuya gönderilmez ve şifre bir daha gösterilmez. Yalnızca Zara'nın kendi giriş sayfasına yazılır. Zara doğrulama kodu isterse onu sen girersin.")
            }
        }
        .navigationTitle("Zara hesabı")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: justSaved) { _, new in new }
        .sensoryFeedback(.success, trigger: signIn?.status) { _, new in new == .signedIn }
        .background { hiddenPage }
        .alert("Kaydedilemedi, tekrar dene.", isPresented: $failed) {}
    }

    private static let logon = URL(string: "https://www.zara.com/tr/tr/logon")!

    private func startSignIn() {
        // Without a usable saved account only the user can sign in.
        guard ZaraAccount.canSignIn || isSignedIn else { return openPage() }
        isChecking = isSignedIn && !justSaved
        signIn = CartModel(CartRequest(url: Self.logon))
        signIn?.status = .signingIn
    }

    private func openPage() {
        signIn = nil
        Push.shared.cartRequest = CartRequest(url: Self.logon, isManual: true)
    }

    /// Zara's page has to be in the window to run; it is laid out full size but never seen.
    @ViewBuilder private var hiddenPage: some View {
        if let signIn, signIn.status == .signingIn {
            StoreWebView(model: signIn)
                .frame(width: 390, height: 760)
                .opacity(0.01)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .id(signIn.request.id)
                .task {
                    try? await Task.sleep(for: .seconds(60))
                    if !Task.isCancelled { signIn.showPage() }
                }
        }
    }
}

struct ZaraStatusPill: View {
    @AppStorage(ZaraAccount.signedInKey) private var isSignedIn = false

    var body: some View {
        Pill(text: isSignedIn ? "Giriş yapıldı" : "Giriş yok",
             systemImage: isSignedIn ? "checkmark" : "xmark",
             color: isSignedIn ? Palette.inStock : Palette.warning)
    }
}
