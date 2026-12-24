import SwiftUI

/// Saves the user's Zara sign-in on this iPhone, for signing in again by itself.
struct ZaraAccountView: View {
    @State private var saved = ZaraAccount.email
    @State private var email = ""
    @State private var password = ""
    @State private var failed = false
    @State private var justSaved = false
    @AppStorage(ZaraAccount.signedInKey) private var isSignedIn = false
    @AppStorage(ZaraAccount.checkedAtKey) private var checkedAt = 0.0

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
                Button(isSignedIn ? "Oturumu kontrol et" : "Şimdi giriş yap", systemImage: "arrow.clockwise") { Self.openSignIn() }
                if isSignedIn {
                    Button("Zara'dan çıkış yap", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        Task { await ZaraAccount.signOut() }
                    }
                }
            } footer: {
                Text("Durum, Zara sayfası en son açıldığında görülen haldir. Çıkış sadece bu uygulamadaki Zara sayfasını etkiler; Zara uygulaman açık kalır.")
            }
            if let saved {
                Section {
                    if justSaved {
                        Label("Kaydedildi, şimdi giriş yapılıyor…", systemImage: "checkmark.circle.fill")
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
                        // Long enough to read "Kaydedildi" before Zara's page covers it.
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            Self.openSignIn()
                        }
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
        .onChange(of: checkedAt) { justSaved = false }
        .alert("Kaydedilemedi, tekrar dene.", isPresented: $failed) {}
    }

    static func openSignIn() {
        guard let logon = URL(string: "https://www.zara.com/tr/tr/logon") else { return }
        Push.shared.cartRequest = CartRequest(url: logon)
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
