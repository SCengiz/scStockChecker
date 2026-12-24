import SwiftUI

/// "Şifre değiştir": typed only here, sent straight to the sign-in server, never stored or logged.
struct ChangePasswordView: View {
    @Environment(Store.self) private var store
    @State private var current = ""
    @State private var new = ""
    @State private var again = ""
    @State private var isSaving = false
    @State private var isDone = false
    @State private var error: String?

    private var hint: String? {
        if !new.isEmpty, new.count < 6 { return "Yeni şifre en az 6 karakter olmalı." }
        if !new.isEmpty, new == current { return "Yeni şifre eskisinden farklı olmalı." }
        if !again.isEmpty, new != again { return "Yeni şifreler aynı değil." }
        return nil
    }
    private var canSave: Bool { !isSaving && !current.isEmpty && !new.isEmpty && !again.isEmpty && hint == nil }

    var body: some View {
        Form {
            if isDone {
                Section {
                    Label("Şifren değişti", systemImage: "checkmark.circle.fill")
                        .font(.headline).foregroundStyle(Palette.inStock)
                } footer: {
                    Text("Bu telefonda oturumun açık kalır. Bir dahaki girişte yeni şifreni yaz.")
                }
            } else {
                Section {
                    SecureField("Şu anki şifre", text: $current).textContentType(.password)
                }
                Section {
                    SecureField("Yeni şifre", text: $new).textContentType(.newPassword)
                    SecureField("Yeni şifre (tekrar)", text: $again).textContentType(.newPassword)
                } footer: {
                    if let text = error ?? hint {
                        Label(text, systemImage: "exclamationmark.circle.fill").foregroundStyle(Palette.soldOut)
                    } else {
                        Text("En az 6 karakter. Unutursan sıfırlanamaz; iPhone'un Parolalar uygulamasına kaydet.")
                    }
                }
                Section {
                    Button { Task { await save() } } label: {
                        HStack {
                            Text(isSaving ? "Değiştiriliyor…" : "Şifreyi değiştir")
                            Spacer()
                            if isSaving { ProgressView() }
                        }
                    }
                    .disabled(!canSave)
                }
            }
        }
        .navigationTitle("Şifre değiştir")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: [current, new, again]) { error = nil }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await store.changePassword(from: current, to: new)
            current = ""; new = ""; again = ""
            isDone = true
        } catch {
            self.error = error.localizedDescription
        }
    }
}
