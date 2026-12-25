import SwiftUI

/// "Kartım": saves the card behind Face ID. What was typed is never shown again.
struct CardView: View {
    @AppStorage(CardVault.savedKey) private var isSaved = false
    @State private var isEditing = false
    @State private var confirmsRemoval = false

    var body: some View {
        Form {
            if isSaved {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: "checkmark.shield.fill").font(.system(size: 34)).foregroundStyle(Palette.inStock)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Kartın kayıtlı").font(.headline)
                            Text("Face ID ile korunuyor").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                } footer: {
                    Text("Zara'nın ödeme sayfasında \"Kartımı doldur\"a basınca yazılır. CVV'yi her seferinde sen girersin.")
                }
                Section {
                    Button("Kartı değiştir") { isEditing = true }
                    Button("Kartı sil", role: .destructive) { confirmsRemoval = true }
                }
            } else {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "creditcard.and.123").font(.system(size: 40)).foregroundStyle(Palette.priority)
                        Text("Kartını ekle").font(.title3.bold())
                        Text("Zara'da öderken kart numaranı elle yazmazsın. Limiti düşük bir sanal kart kullan.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button("Kart ekle") { isEditing = true }.buttonStyle(.borderedProminent).controlSize(.large)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                }
            }
        }
        .navigationTitle("Kartım")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isEditing) { CardForm(isChange: isSaved) }
        .confirmationDialog("Kart silinsin mi?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("Kartı sil", role: .destructive) { CardVault.delete() }
        }
    }
}

private struct CardForm: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    let isChange: Bool
    @State private var number = ""
    @State private var expiry = ""
    @State private var holder = ""
    @State private var error: String?

    private var digits: String { number.filter { !$0.isWhitespace } }
    private var canSave: Bool {
        CardVault.isValid(number: digits) && CardVault.isValid(expiry: expiry) && !holder.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
        Form {
            Section {
                HStack {
                    // Secure fields also keep third-party keyboards and screen recordings out.
                    SecureField("Kart numarası", text: $number).keyboardType(.numberPad)
                    if !digits.isEmpty {
                        Image(systemName: CardVault.isValid(number: digits) ? "checkmark.circle.fill" : "ellipsis.circle")
                            .foregroundStyle(CardVault.isValid(number: digits) ? Palette.inStock : .secondary)
                            .accessibilityLabel(CardVault.isValid(number: digits) ? "Numara doğru" : "Numara eksik ya da yanlış")
                    }
                }
                TextField("Son kullanma (AA/YY)", text: $expiry).keyboardType(.numberPad)
                    .onChange(of: expiry) { old, new in expiry = Self.formatted(new, was: old) }
                TextField("Kart sahibi", text: $holder)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let error { Label(error, systemImage: "exclamationmark.circle.fill").foregroundStyle(Palette.soldOut) }
                    Label("Sadece bu iPhone'da, Face ID ile korunur. CVV kaydedilmez.", systemImage: "lock.fill")
                }
            }
        }
        .navigationTitle(isChange ? "Kartı değiştir" : "Kart ekle")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Kaydet") { save() }.disabled(!canSave) }
        }
        }
        // Not in the app switcher's picture of the screen.
        .overlay { if scenePhase != .active { Color(.systemBackground).ignoresSafeArea() } }
        .onDisappear(perform: clear)
    }

    private func save() {
        do {
            try CardVault.save(.init(number: digits, expiry: expiry, holder: holder.trimmingCharacters(in: .whitespaces)))
            clear()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func clear() { number = ""; expiry = ""; holder = "" }

    /// "1228" -> "12/28", without fighting the delete key.
    private static func formatted(_ new: String, was old: String) -> String {
        let digits = String(new.filter { $0.isASCII && $0.isNumber }.prefix(4))
        if new.count < old.count, digits.count <= 2 { return digits }
        return digits.count > 2 ? "\(digits.prefix(2))/\(digits.dropFirst(2))" : digits
    }
}
