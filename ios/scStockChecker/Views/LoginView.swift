import SwiftUI

/// Sign in or create an account with just a user name and password (no email).
struct LoginView: View {
    @Environment(Store.self) private var store
    @State private var isSignUp = false
    @State private var username = ""
    @State private var password = ""
    @State private var passwordAgain = ""
    @State private var isLoading = false
    @State private var error: String?

    private var canSubmit: Bool {
        guard !username.isEmpty, !password.isEmpty, !isLoading else { return false }
        return !isSignUp || (password.count >= 6 && password == passwordAgain)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("", selection: $isSignUp.animation()) {
                        Text("Giriş yap").tag(false)
                        Text("Kaydol").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                Section {
                    TextField("Kullanıcı adı", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Şifre", text: $password)
                        .textContentType(isSignUp ? .newPassword : .password)
                    if isSignUp {
                        SecureField("Şifre (tekrar)", text: $passwordAgain)
                            .textContentType(.newPassword)
                    }
                } footer: {
                    if let error {
                        Text(error).foregroundStyle(.red)
                    } else if isSignUp {
                        Text(hint)
                    }
                }

                Section {
                    Button {
                        Task { await submit() }
                    } label: {
                        HStack {
                            Text(isSignUp ? "Hesap oluştur" : "Giriş yap").fontWeight(.semibold)
                            if isLoading { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(!canSubmit)
                }
            }
            .navigationTitle("Stok Takip")
            .onChange(of: isSignUp) { error = nil }
        }
    }

    private var hint: String {
        if !passwordAgain.isEmpty && password != passwordAgain { return "Şifreler aynı değil." }
        return "E-posta gerekmez. Kullanıcı adı 3–20 karakter (harf, rakam, . - _), şifre en az 6 karakter. Şifreni unutursan sıfırlanamaz; bir yere not et."
    }

    private func submit() async {
        isLoading = true
        defer { isLoading = false }
        do {
            if isSignUp {
                try await store.signUp(username: username, password: password)
            } else {
                try await store.signIn(username: username, password: password)
            }
            error = nil
        } catch {
            self.error = isSignUp ? error.localizedDescription : "Giriş yapılamadı: kullanıcı adı veya şifre yanlış."
        }
    }
}
