import SwiftUI

/// An address saved in the user's Zara account. Read from Zara when this page opens;
/// only the chosen one's number and a short label are kept, on this iPhone.
struct ZaraAddress: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let line: String
    let place: String
    let isPrimary: Bool
}

/// "Teslimat adresi": which of the Zara account's addresses the checkout uses.
struct AddressView: View {
    @AppStorage(ZaraAccount.addressIdKey) private var chosenId = ""
    @AppStorage(ZaraAccount.addressLabelKey) private var chosenLabel = ""
    @State private var model: CartModel?
    @State private var addresses: [ZaraAddress]?
    @State private var failed = false

    var body: some View {
        Form {
            if let addresses, !addresses.isEmpty {
                Section {
                    ForEach(addresses) { address in
                        Button {
                            chosenId = address.id
                            chosenLabel = "\(address.name) · \(address.place)"
                        } label: { row(address) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(address.id == chosenId ? .isSelected : [])
                    }
                } footer: {
                    Text("Ödemeye ilerlerken bu adres kullanılır. Seçmezsen Zara'nın önerdiği adres geçerli olur. Adresler Zara hesabından okunur. Yeni adres eklemek ya da düzeltmek için Zara'yı kullan, sonra bu sayfayı yeniden aç.")
                }
            } else if addresses != nil {
                ContentUnavailableView("Kayıtlı adres yok", systemImage: "house", description: Text("Önce Zara hesabına bir adres ekle."))
            } else if failed {
                ContentUnavailableView {
                    Label("Adresler okunamadı", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("Ayarlar › Zara hesabı'nda oturumun açık olduğundan emin ol.")
                } actions: {
                    Button("Tekrar dene") { start() }.mainButton()
                }
            } else {
                HStack(spacing: 10) { ProgressView(); Text("Zara hesabından adreslerin okunuyor…").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Teslimat adresi")
        .navigationBarTitleDisplayMode(.inline)
        .background { hiddenPage }
        .onAppear { if addresses == nil, model == nil { start() } }
    }

    private func row(_ address: ZaraAddress) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(address.name).font(.body.weight(.medium))
                Text(address.line).font(.footnote).foregroundStyle(.secondary)
                Text(address.place).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Image(systemName: address.id == chosenId ? "checkmark.circle.fill" : "circle")
                .font(.title3).foregroundStyle(address.id == chosenId ? Palette.inStock : .secondary)
        }
        .contentShape(.rect)
    }

    private func start(at page: URL = ZaraAccount.sessionPage) {
        failed = false
        let new = CartModel(CartRequest(url: page))
        new.status = .signingIn
        model = new
    }

    /// Zara's page has to be in the window to run; it is laid out full size but never seen.
    @ViewBuilder private var hiddenPage: some View {
        if let model {
            StoreWebView(model: model)
                .frame(width: 390, height: 760)
                .opacity(0.01)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .id(model.request.id)
                .task(id: model.status) {
                    switch model.status {
                    case .signedIn:
                        let found = await model.savedAddresses()
                        // Not signed in after all: once more through the sign-in page.
                        if found == nil, model.request.url == ZaraAccount.sessionPage, ZaraAccount.canSignIn {
                            start(at: ZaraAccount.logon)
                        } else {
                            finish(found)
                        }
                    case .signingIn:
                        try? await Task.sleep(for: .seconds(60))
                        if !Task.isCancelled { finish(nil) }
                    default: finish(nil)
                    }
                }
        }
    }

    private func finish(_ found: [ZaraAddress]?) {
        model = nil
        addresses = found
        failed = found == nil
        // The chosen one was deleted at Zara.
        if let found, !chosenId.isEmpty, !found.contains(where: { $0.id == chosenId }) {
            chosenId = ""
            chosenLabel = ""
        }
    }
}
