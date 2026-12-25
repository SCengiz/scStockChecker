import SwiftUI

/// "Kartım": saves the card behind Face ID. What was typed is never shown again.
struct CardView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(CardVault.savedKey) private var isSaved = false
    @State private var number = ""
    @State private var expiry = ""
    @State private var holder = ""
    @State private var error: String?

    private var digits: String { number.filter { !$0.isWhitespace } }
    private var canSave: Bool {
        CardVault.isValid(number: digits) && CardVault.isValid(expiry: expiry) && !holder.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        Form {
            if isSaved {
                Section {
                    Label("Kart kayıtlı", systemImage: "checkmark.shield.fill")
                        .font(.body.weight(.semibold)).foregroundStyle(Palette.inStock)
                    Button("Kartı sil", systemImage: "trash", role: .destructive) { CardVault.delete() }
                } footer: {
                    Text("Kart bilgileri burada bir daha gösterilmez. Zara'nın ödeme sayfasında \"Kartımı doldur\"a basınca Face ID ile yazılır.")
                }
            }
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
                Button(isSaved ? "Kartı değiştir" : "Kartı kaydet") { save() }.disabled(!canSave)
            } header: {
                FormHeader(isSaved ? "Kartı değiştir" : "Kart ekle")
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let error { Label(error, systemImage: "exclamationmark.circle.fill").foregroundStyle(Palette.soldOut) }
                    Text("Limiti düşük bir sanal kart kullan. Kart sadece bu iPhone'un Anahtar Zinciri'nde durur, yalnızca Face ID ile açılır; sunucuya ve yedeklere gitmez. CVV kaydedilmez, ödeme sırasında sen yazarsın.")
                }
            }
        }
        .navigationTitle("Kartım")
        .navigationBarTitleDisplayMode(.inline)
        // Not in the app switcher's picture of the screen.
        .overlay { if scenePhase != .active { Color(.systemBackground).ignoresSafeArea() } }
        .onDisappear(perform: clear)
    }

    private func save() {
        do {
            try CardVault.save(.init(number: digits, expiry: expiry, holder: holder.trimmingCharacters(in: .whitespaces)))
            clear()
            error = nil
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
