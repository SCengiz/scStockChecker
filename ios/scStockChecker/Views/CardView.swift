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
                            Text("Sadece bu iPhone'da duruyor").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                } footer: {
                    Text("Zara'nın ödeme sayfası açılınca kendiliğinden yazılır. CVV'yi kaydetmediysen onu sen girersin. \"Ödemeyi onayla\"ya her zaman sen basarsın.")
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
                        Button("Kart ekle") { isEditing = true }.mainButton().controlSize(.large)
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
    @State private var month = 0
    @State private var year = 0
    @State private var cvv = ""
    @State private var holder = ""
    @State private var error: String?

    private var digits: String { number.filter { !$0.isWhitespace } }
    /// The card's own "MM/YY".
    private var expiry: String { String(format: "%02d/%02d", month, year % 100) }
    private var isExpired: Bool { month > 0 && year > 0 && !CardVault.isValid(expiry: expiry) }
    private static let years = { let now = Calendar(identifier: .gregorian).component(.year, from: .now); return Array(now...(now + 15)) }()
    private var canSave: Bool {
        CardVault.isValid(number: digits) && month > 0 && year > 0 && !isExpired && (cvv.isEmpty || CardVault.isValid(cvv: cvv)) && !holder.trimmingCharacters(in: .whitespaces).isEmpty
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
                Picker("Son kullanma ayı", selection: $month) {
                    Text("Seç").tag(0)
                    ForEach(1...12, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                }
                Picker("Son kullanma yılı", selection: $year) {
                    Text("Seç").tag(0)
                    ForEach(Self.years, id: \.self) { Text(String($0)).tag($0) }
                }
                TextField("Kart sahibi", text: $holder)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                SecureField("CVV (isteğe bağlı)", text: $cvv).keyboardType(.numberPad)
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let error { Label(error, systemImage: "exclamationmark.circle.fill").foregroundStyle(Palette.soldOut) }
                    if isExpired { Label("Bu tarih geçmiş.", systemImage: "exclamationmark.circle.fill").foregroundStyle(Palette.soldOut) }
                    Label("Sadece bu iPhone'da saklanır, sunucuya gönderilmez.", systemImage: "lock.fill")
                    Text("CVV'yi boş bırakırsan ödeme sırasında sen yazarsın. Bu daha güvenlidir.")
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
            try CardVault.save(.init(number: digits, expiry: expiry, holder: holder.trimmingCharacters(in: .whitespaces),
                                      cvv: cvv.isEmpty ? nil : cvv))
            clear()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func clear() { number = ""; month = 0; year = 0; holder = ""; cvv = "" }
}
