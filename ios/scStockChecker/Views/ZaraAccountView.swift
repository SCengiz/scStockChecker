import SwiftUI

/// Saves the user's Zara sign-in on this iPhone, for signing in again by itself.
struct ZaraAccountView: View {
    @State private var saved = ZaraAccount.email
    @State private var isEditing = false
    @State private var confirmsRemoval = false
    @State private var justSaved = false
    /// A sign-in running out of sight.
    @State private var signIn: CartModel?
    @State private var isChecking = false
    @AppStorage(ZaraAccount.signedInKey) private var isSignedIn = false
    @AppStorage(ZaraAccount.checkedAtKey) private var checkedAt = 0.0

    var body: some View {
        Form {
            if saved != nil || isSignedIn { account } else { intro }
            if saved != nil || isSignedIn { actions }
        }
        .sheet(isPresented: $isEditing) {
            ZaraSignInForm(isChange: saved != nil) {
                saved = ZaraAccount.email
                justSaved = true
                startSignIn()
            }
        }
        .confirmationDialog("Zara hesabını kaldır", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("Hesabı kaldır", role: .destructive) {
                signIn = nil
                ZaraAccount.delete()
                saved = nil
                justSaved = false
                Task { await ZaraAccount.signOut() }
            }
        } message: {
            Text("Kayıtlı bilgiler silinir ve bu uygulamadaki Zara oturumu kapanır. Zara uygulaman etkilenmez.")
        }
        .navigationTitle("Zara hesabı")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: justSaved) { _, new in new }
        .sensoryFeedback(.success, trigger: signIn?.status) { _, new in new == .signedIn }
        .background { hiddenPage }
    }

    /// Nothing connected yet: what it is for, and one button.
    private var intro: some View {
        Section {
            VStack(spacing: 12) {
                Image(systemName: "bag.badge.plus").font(.system(size: 40)).foregroundStyle(Palette.priority)
                Text("Zara hesabını bağla").font(.title3.bold())
                Text("Seçtiğin beden stoğa girince uygulama onu doğrudan senin sepetine ekler.")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Hesabı bağla") { isEditing = true }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                Button("Zara'nın sayfasında kendim gireyim") { openPage() }.font(.footnote).buttonStyle(.borderless)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 14)
        }
    }

    private var account: some View {
        Section {
            HStack(spacing: 14) {
                Image(systemName: isSignedIn ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.system(size: 34)).foregroundStyle(isSignedIn ? Palette.inStock : Palette.warning)
                VStack(alignment: .leading, spacing: 3) {
                    Text(isSignedIn ? "Hesabın bağlı" : "Oturum kapalı").font(.headline)
                    if let saved { Text(saved).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                    progress
                }
            }
            .padding(.vertical, 6)
        } footer: {
            if saved == nil {
                Text("Oturum kapanırsa kendiliğinden açılması için hesabını kaydet.")
            } else if ZaraAccount.isBlocked {
                Text("Son otomatik giriş tamamlanmadı, bu yüzden tekrar denenmiyor. Hesabını yeniden gir ya da Zara'nın sayfasında kendin giriş yap.")
            } else {
                Text("Oturum kapanırsa uygulama kendiliğinden yeniden giriş yapar.")
            }
        }
    }

    /// The running or last check, in one line under the account.
    @ViewBuilder private var progress: some View {
        switch signIn?.status {
        case nil:
            if checkedAt > 0 {
                Text("Son kontrol: \(Date(timeIntervalSince1970: checkedAt).formatted(.relative(presentation: .named).locale(Locale(identifier: "tr_TR"))))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .signedIn:
            Text(isChecking ? "Kontrol edildi, oturum açık" : "Giriş yapıldı")
                .font(.caption.weight(.semibold)).foregroundStyle(Palette.inStock)
                .task {
                    try? await Task.sleep(for: .seconds(4))
                    if !Task.isCancelled { signIn = nil }
                }
        case .preparing, .signingIn:
            HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(isChecking ? "Kontrol ediliyor…" : "Giriş yapılıyor…") }
                .font(.caption).foregroundStyle(.secondary)
        default:
            Text("Giriş yapılamadı").font(.caption.weight(.semibold)).foregroundStyle(Palette.warning)
        }
    }

    private var isBusy: Bool { signIn?.status == .signingIn || signIn?.status == .preparing }

    private var actions: some View {
        Section {
            Button(isSignedIn ? "Oturumu kontrol et" : "Giriş yap") { startSignIn() }.disabled(isBusy)
            if !isSignedIn { Button("Zara'nın sayfasında kendim gireyim") { openPage() }.disabled(isBusy) }
            Button(saved == nil ? "Hesabı kaydet" : "Hesabı değiştir") { isEditing = true }.disabled(isBusy)
            Button("Hesabı kaldır", role: .destructive) { confirmsRemoval = true }
        }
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

/// The sign-in form, only on screen while an account is being added or changed.
private struct ZaraSignInForm: View {
    @Environment(\.dismiss) private var dismiss
    let isChange: Bool
    let onSaved: () -> Void
    @State private var email = ""
    @State private var password = ""
    @State private var failed = false

    private var trimmed: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("E-posta", text: $email)
                        .textContentType(.username).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Zara şifresi", text: $password).textContentType(.password)
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if failed { Label("Kaydedilemedi, tekrar dene.", systemImage: "exclamationmark.circle.fill").foregroundStyle(Palette.soldOut) }
                        Label("Sadece bu iPhone'da saklanır, sunucuya gönderilmez.", systemImage: "lock.fill")
                    }
                }
            }
            .navigationTitle(isChange ? "Hesabı değiştir" : "Zara hesabı")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Bağla") {
                        guard ZaraAccount.save(email: trimmed, password: password) else { failed = true; return }
                        password = ""
                        dismiss()
                        onSaved()
                    }
                    .disabled(!trimmed.contains("@") || password.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
