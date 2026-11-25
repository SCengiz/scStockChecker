import SwiftUI

/// "Bedenlerim": the user's sizes, applied to new products automatically or by hand.
struct MySizesSection: View {
    @Environment(Store.self) private var store
    @State private var letter = ""
    @State private var number = ""
    @State private var shoe = ""
    @State private var message: String?

    var body: some View {
        Section {
            sizeField("Üst / harf", placeholder: "M", text: $letter, icon: "tshirt")
            sizeField("Giyim numarası", placeholder: "38", text: $number, icon: "figure.stand")
            sizeField("Ayakkabı", placeholder: "39", text: $shoe, icon: "shoe")
            Toggle(isOn: Binding(
                get: { store.profile?.autoSizes ?? true },
                set: { on in save { $0.autoSizes = on } }
            )) {
                Label("Yeni ürünlerde otomatik seç", systemImage: "wand.and.stars")
            }
            .tint(Palette.inStock)
            Button {
                Task {
                    let n = (try? await store.applyMySizes(to: store.tracking.filter { $0.wantedSizes.isEmpty })) ?? 0
                    message = n == 0 ? "Bedeni seçilmemiş ve bedenlerinize uyan ürün yok." : "\(n) ürüne bedenleriniz seçildi."
                }
            } label: {
                Label("Bedeni seçilmemiş ürünlere uygula", systemImage: "checkmark.circle")
            }
            .disabled(store.profile?.mySizes.isEmpty ?? true)
        } header: {
            FormHeader("Bedenlerim")
        } footer: {
            Text(message ?? "Otomatik seçim açıksa listeye yeni eklenen ve yeni eklediğiniz ürünlerde bu bedenler seçilir. Kapalıysa ürün detayında \"Bedenlerimi seç\" ya da liste menüsünde \"Bedenlerimi uygula\" ile elle seçersiniz. Ayakkabılar tek numaralı beden dizisinden tanınır.")
        }
        .onAppear(perform: load)
        .onChange(of: store.profile?.sizeLetter) { load() }
    }

    private func sizeField(_ title: String, placeholder: String, text: Binding<String>, icon: String) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            TextField(placeholder, text: text)
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .frame(width: 70)
                .onSubmit(saveSizes)
                .submitLabel(.done)
        }
        .onChange(of: text.wrappedValue) { _, _ in saveSizesSoon() }
    }

    private func load() {
        letter = store.profile?.sizeLetter ?? ""
        number = store.profile?.sizeNumber ?? ""
        shoe = store.profile?.sizeShoe ?? ""
    }

    @State private var pending: Task<Void, Never>?

    /// Saves shortly after typing stops.
    private func saveSizesSoon() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            saveSizes()
        }
    }

    private func saveSizes() {
        guard let p = store.profile,
              p.sizeLetter ?? "" != letter.uppercased() || p.sizeNumber ?? "" != number || p.sizeShoe ?? "" != shoe
        else { return }
        save {
            $0.sizeLetter = letter
            $0.sizeNumber = number
            $0.sizeShoe = shoe
        }
    }

    private func save(_ change: (inout Profile) -> Void) {
        guard var p = store.profile else { return }
        change(&p)
        Task { try? await store.saveProfile(p) }
    }
}

/// "Sessiz saatler": hours with no stock checks at all for this user.
struct QuietHoursSection: View {
    @Environment(Store.self) private var store

    var body: some View {
        Section {
            Toggle(isOn: binding(\.quietEnabled, default: false)) {
                Label("Sessiz saatler", systemImage: "moon.zzz")
            }
            .tint(Palette.priority)
            if store.profile?.quietEnabled == true {
                Picker(selection: binding(\.quietStart, default: 1)) {
                    ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
                } label: {
                    Label("Başlangıç", systemImage: "moon")
                }
                Picker(selection: binding(\.quietEnd, default: 8)) {
                    ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
                } label: {
                    Label("Bitiş", systemImage: "sunrise")
                }
            }
        } header: {
            FormHeader("Sessiz saatler")
        } footer: {
            Text(footer)
        }
    }

    private var footer: String {
        guard let p = store.profile, p.quietEnabled else {
            return "Açınca seçtiğiniz saatlerde ürünleriniz hiç kontrol edilmez: mağazalara istek gitmez, bildirim gelmez. Bitişte kaldığı yerden devam eder."
        }
        let range = String(format: "%02d:00–%02d:00", p.quietStart, p.quietEnd)
        return p.isQuiet() ? "Şu an sessiz saatlerdesiniz (\(range)); kontroller bitişte başlayacak." : "Her gün \(range) arası (Türkiye saati) ürünleriniz kontrol edilmez."
    }

    private func binding<T>(_ path: WritableKeyPath<Profile, T>, default value: T) -> Binding<T> {
        Binding(
            get: { store.profile?[keyPath: path] ?? value },
            set: { new in
                guard var p = store.profile else { return }
                p[keyPath: path] = new
                Task { try? await store.saveProfile(p) }
            }
        )
    }
}
