import SwiftUI

/// "Kartım": saves the card on this iPhone. Only the last digits, date and name are shown again.
struct CardView: View {
    @AppStorage(CardVault.savedKey) private var isSaved = false
    @State private var isEditing = false
    @State private var confirmsRemoval = false
    @State private var summary: Summary?

    /// All that is shown of the saved card; the full number and the CVV stay in the Keychain.
    private struct Summary { let lastDigits: String; let holder: String; let expiry: String; let hasCVV: Bool }

    var body: some View {
        Form {
            if isSaved {
                Section {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Label("Kartın kayıtlı", systemImage: "checkmark.shield.fill").font(.subheadline.weight(.semibold))
                            Spacer()
                            Image(systemName: "creditcard.fill").font(.title2)
                        }
                        Text("••••  ••••  ••••  \(summary?.lastDigits ?? "••••")")
                            .font(.title3.monospacedDigit().weight(.semibold))
                            .accessibilityLabel("Son dört hane \(summary?.lastDigits ?? "okunamadı")")
                        HStack(alignment: .bottom) {
                            detail("Kart sahibi", summary?.holder ?? "–")
                            Spacer()
                            detail("Son kullanma", summary?.expiry ?? "–")
                            Spacer()
                            detail("CVV", summary.map { $0.hasCVV ? "Kayıtlı" : "Yok" } ?? "–")
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(18)
                    .background(LinearGradient(colors: [Color(red: 0.42, green: 0.25, blue: 0.75), Color(red: 0.20, green: 0.13, blue: 0.42)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: 16))
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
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
        .sheet(isPresented: $isEditing, onDismiss: { Task { await load() } }) { CardForm(isChange: isSaved) }
        .task { await load() }
        .confirmationDialog("Kart silinsin mi?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("Kartı sil", role: .destructive) { CardVault.delete(); summary = nil }
        }
    }

    private func detail(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).opacity(0.75)
            Text(value).font(.footnote.weight(.semibold)).lineLimit(1)
        }
    }

    private func load() async {
        guard isSaved, let card = try? await CardVault.open() else { summary = nil; return }
        let date = card.expiry.split(separator: "/")
        summary = Summary(lastDigits: String(card.number.suffix(4)), holder: card.holder,
                          expiry: date.count == 2 ? "\(date[0])/20\(date[1])" : card.expiry, hasCVV: card.cvv != nil)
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
                    .textInputAutocapitalization(.words).autocorrectionDisabled()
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
