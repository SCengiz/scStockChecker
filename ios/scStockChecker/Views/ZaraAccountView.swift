import SwiftUI

/// Saves the user's Zara sign-in on this iPhone, for signing in again by itself.
struct ZaraAccountView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var saved = ZaraAccount.email
    @State private var email = ""
    @State private var password = ""
    @State private var failed = false

    private var trimmed: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            if let saved {
                Section {
                    LabeledContent("Kayıtlı hesap", value: saved)
                    Button("Bilgileri sil", systemImage: "trash", role: .destructive) {
                        ZaraAccount.delete()
                        self.saved = nil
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
                Button("Kaydet") {
                    if ZaraAccount.save(email: trimmed, password: password) {
                        password = ""
                        dismiss()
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
        .alert("Kaydedilemedi, tekrar dene.", isPresented: $failed) {}
    }
}
