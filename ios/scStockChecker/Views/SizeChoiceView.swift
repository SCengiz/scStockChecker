import SwiftUI

/// A Zara product whose size the user still has to pick before it goes in the cart.
struct SizeChoice: Identifiable {
    let id = UUID()
    let itemId: UUID
    let url: URL
}

/// "Hangi beden?": the sizes in stock right now. The picked one goes on to the cart.
struct SizeChoiceView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage(ZaraAccount.checkoutKey) private var goesToCheckout = false
    let choice: SizeChoice
    let onPick: (CartRequest) -> Void
    @State private var isLoading = true

    private var item: TrackedItem? { store.items.first { $0.id == choice.itemId } }
    private var sizes: [StoredSize] { item?.availableWanted ?? [] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let item {
                        HStack(spacing: 14) {
                            ProductImage(url: item.imageUrl).frame(width: 60, height: 90)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.name ?? "").font(.headline)
                                if let color = item.colorName { Text(color).font(.subheadline).foregroundStyle(.secondary) }
                                if let price = formatPrice(item.price, item.currency) { Text(price).font(.subheadline.weight(.semibold)) }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    if isLoading {
                        ProgressView("Stoktaki bedenlere bakılıyor…").frame(maxWidth: .infinity).padding(.vertical, 20)
                    } else if sizes.isEmpty {
                        Label(item == nil ? "Ürün bilgisi alınamadı." : "Şu an stokta istediğin beden görünmüyor.", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.secondary)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                            ForEach(sizes, id: \.name) { size in
                                Button { onPick(CartRequest(url: choice.url, sizes: [size.name])) } label: {
                                    VStack(spacing: 2) {
                                        Text(TrackedItem.shortSize(size.name)).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                                        if size.availability == .lowOnStock { Text(size.availability.label).font(.caption2) }
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                }
                                .buttonStyle(.borderedProminent).tint(Palette.inStock)
                            }
                        }
                        Text(goesToCheckout ? "Seçtiğin beden sepete eklenir ve ödemeye ilerlenir." : "Seçtiğin beden sepete eklenir.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button("Zara'da ürün sayfasını aç", systemImage: "arrow.up.right") {
                        openURL(choice.url)
                        dismiss()
                    }
                    .font(.subheadline)
                }
                .padding(20)
            }
            .navigationTitle("Hangi beden?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .task {
            // Opened from a notification the app may still be signing in.
            for _ in 0..<40 where store.userId == nil && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(250)) }
            if store.userId != nil { await store.reload() }
            isLoading = false
        }
    }
}
