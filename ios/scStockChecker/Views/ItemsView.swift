import SwiftUI

/// "Takip" tab: radar header, filter chips, single products as cards, favourites lists as compact groups.
/// Search filters by name, colour or frequency group.
struct ItemsView: View {
    @Environment(Store.self) private var store
    @State private var showAdd = false
    @State private var showHistory = false
    @State private var showProfile = false
    @State private var editingList: Watchlist?
    @State private var query = ""
    @State private var filter: ItemFilter = .all

    private func matches(_ item: TrackedItem) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        return [item.name, item.colorName, store.tier(of: item)?.name].contains { $0?.localizedCaseInsensitiveContains(q) == true }
    }

    private var visible: [TrackedItem] { store.items.filter { matches($0) && filter.includes($0, store: store) } }
    private var isFiltering: Bool { !query.isEmpty || filter != .all }
    private var singles: [TrackedItem] { visible.filter { $0.watchlistIds.isEmpty } }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if let message = store.errorMessage {
                        Label(message, systemImage: "wifi.exclamationmark")
                            .font(.footnote).foregroundStyle(Palette.soldOut)
                    }
                    if query.isEmpty { TrackingHero() }
                    if !store.items.isEmpty { FilterChips(selection: $filter) }
                    if store.items.isEmpty && store.watchlists.isEmpty {
                        emptyState
                    } else if visible.isEmpty {
                        if query.isEmpty {
                            ContentUnavailableView("Bu filtrede ürün yok", systemImage: "line.3.horizontal.decrease.circle")
                        } else {
                            ContentUnavailableView.search(text: query)
                        }
                    }
                    if !singles.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionTitle("Ürünler") { Text("\(singles.count)").font(.caption).foregroundStyle(.secondary) }
                            ForEach(singles) { item in
                                NavigationLink(value: item) { ItemCard(item: item) }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        if let url = item.productURL { Link("Mağazada aç", destination: url) }
                                        Button(item.active ? "Takibi durdur" : "Takibi başlat",
                                               systemImage: item.active ? "pause.circle" : "play.circle") {
                                            Task { try? await store.setActive(item: item, !item.active) }
                                        }
                                        Button(item.isBought ? "Alınmadı olarak işaretle" : "Aldım", systemImage: item.isBought ? "arrow.uturn.backward" : "bag.fill.badge.plus") {
                                            Task { try? await store.setBought(!item.isBought, item: item) }
                                        }
                                        TierMenuItems(itemIds: [item.id])
                                        Button("Takipten çıkar", systemImage: "trash", role: .destructive) {
                                            Task { try? await store.delete(item: item) }
                                        }
                                    }
                            }
                        }
                    }
                    ForEach(store.watchlists) { list in
                        let items = visible.filter { $0.watchlistIds.contains(list.id) }
                        if !isFiltering || !items.isEmpty {
                            WatchlistGroup(list: list, items: items) {
                                editingList = list
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 90)
            }
            .heroPage()
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Ürün, renk veya grup ara")
            .refreshable { await store.reload() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showProfile = true } label: {
                        Avatar(name: store.profile?.displayName ?? "K", size: 32)
                    }
                    .accessibilityLabel("Profil")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showHistory = true } label: { BellIcon(count: store.unseenEventCount) }
                        .accessibilityLabel("Stok geçmişi")
                }
            }
            .overlay(alignment: .bottomTrailing) {
                AddButton { showAdd = true }.padding(.trailing, 20).padding(.bottom, 16)
            }
            .sheet(isPresented: $showAdd) { AddLinkView() }
            .sheet(isPresented: $showProfile) { ProfileView() }
            .sheet(isPresented: $showHistory) { HistoryView() }
            .sheet(item: $editingList) { WatchlistSizesView(list: $0) }
            .navigationDestination(for: TrackedItem.self) { ItemDetailView(itemId: $0.id) }
        }
    }

    private var emptyState: some View {
        Card {
            VStack(spacing: 10) {
                Image(systemName: "bag.badge.plus").font(.largeTitle).foregroundStyle(.secondary)
                Text("Henüz ürün yok").font(.headline)
                Text("Sağ alttaki pembe + ile bir ürün ya da favori listesi linki ekleyin; Zara ya da Mango'da Paylaş menüsünden de ekleyebilirsiniz.")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Link ekle") { showAdd = true }.buttonStyle(.borderedProminent).padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }
}

/// Full card for a product added one by one.
struct ItemCard: View {
    let item: TrackedItem

    var body: some View {
        Card(padding: 12) {
            HStack(alignment: .top, spacing: 14) {
                RibbonImage(item: item, width: 84, height: 126)
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.brand.brandDisplayName.uppercased())
                        .font(.caption2.weight(.bold)).tracking(1).foregroundStyle(.secondary)
                    Text(item.name ?? "Yükleniyor…")
                        .font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text([item.colorName, formatPrice(item.price, item.currency)].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                    SizeChips(item: item)
                    HStack(spacing: 6) {
                        ItemBadges(item: item)
                        Spacer(minLength: 0)
                        CheckedAgo(date: item.lastCheckedAt, failed: item.lastError != nil)
                    }
                }
            }
        }
        .stockFrame(item.stockState)
    }
}

struct ItemBadges: View {
    @Environment(Store.self) private var store
    let item: TrackedItem

    var body: some View {
        if item.stockState != .unknown {
            Pill(text: item.stockState.label, color: item.stockState.color)
        }
        if let tier = store.tier(of: item), tier.key != "normal" {
            Pill(text: tier.name, systemImage: tier.icon, color: Palette.priority)
        } else if item.hotReason != nil && item.autoPriority {
            Pill(text: "Öncelikli", systemImage: "bolt.fill", color: Palette.priority)
        }
        if item.isBought {
            Pill(text: "Alındı", systemImage: "checkmark", color: Palette.soon)
        } else if !item.active {
            Pill(text: "Duraklatıldı", systemImage: "pause.fill")
        }
    }
}

/// A favourites list: header plus one compact row per product, in a single card.
struct WatchlistGroup: View {
    @Environment(Store.self) private var store
    let list: Watchlist
    let items: [TrackedItem]
    let onEdit: () -> Void
    @State private var showAll = false
    private static let previewCount = 8

    private var shown: [TrackedItem] { showAll ? items : Array(items.prefix(Self.previewCount)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(list.name ?? "\(list.brand.brandDisplayName) listesi") {
                HStack(spacing: 10) {
                    if let change = list.recentChange {
                        Pill(text: change, systemImage: "arrow.triangle.2.circlepath", color: Palette.soon)
                    } else {
                        Text("\(items.count) ürün").font(.caption).foregroundStyle(.secondary)
                    }
                    Menu {
                        Button("Şimdi güncelle", systemImage: "arrow.clockwise") {
                            Task { try? await store.resync(list) }
                        }
                        Button("Bedenleri düzenle", systemImage: "ruler", action: onEdit)
                        if store.profile?.mySizes.isEmpty == false {
                            Button("Bedenlerimi uygula", systemImage: "person.crop.circle.badge.checkmark") {
                                Task { _ = try? await store.applyMySizes(to: items) }
                            }
                        }
                        TierMenuItems(itemIds: items.map(\.id))
                        if let url = URL(string: list.url) { Link("Listeyi Zara'da aç", destination: url) }
                        Button("Listeyi sil", systemImage: "trash", role: .destructive) {
                            Task { try? await store.delete(watchlist: list) }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.subheadline)
                    }
                }
            }
            VStack(spacing: 8) {
                if items.isEmpty {
                    Card {
                        Text(list.lastError ?? (store.isPaused
                            ? "Takip kapalı. Liste, Ayarlar'dan takibi açınca okunur."
                            : "Liste okunuyor…"))
                            .font(.caption)
                            .foregroundStyle(list.lastError == nil && !store.isPaused ? Color.secondary : Palette.warning)
                    }
                }
                ForEach(shown) { item in
                    NavigationLink(value: item) { CompactItemRow(item: item) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if let url = item.productURL { Link("Mağazada aç", destination: url) }
                            Button(item.active ? "Takibi durdur" : "Takibi başlat",
                                   systemImage: item.active ? "pause.circle" : "play.circle") {
                                Task { try? await store.setActive(item: item, !item.active) }
                            }
                            Button(item.isBought ? "Alınmadı olarak işaretle" : "Aldım", systemImage: item.isBought ? "arrow.uturn.backward" : "bag.fill.badge.plus") {
                                Task { try? await store.setBought(!item.isBought, item: item) }
                            }
                            TierMenuItems(itemIds: [item.id])
                        }
                }
                if items.count > Self.previewCount {
                    Button {
                        withAnimation(.snappy) { showAll.toggle() }
                    } label: {
                        Label(showAll ? "Daha az göster" : "Tümünü göster (\(items.count - Self.previewCount) ürün daha)",
                              systemImage: showAll ? "chevron.up" : "chevron.down")
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity).padding(.vertical, 11)
                            .background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                }
            }
        }
        // One grey frame around the whole list so its products read as a group.
        .padding(10)
        .padding(.top, 2)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1.5)
        )
    }
}

/// Smaller card for products that come from a favourites list: own frame, stock ribbon on the photo.
struct CompactItemRow: View {
    let item: TrackedItem

    var body: some View {
        HStack(spacing: 12) {
            RibbonImage(item: item, width: 52, height: 78, cornerRadius: 8, compact: true)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    if item.isNew {
                        Text("YENİ").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white)
                            .padding(.horizontal, 4).padding(.vertical, 1.5)
                            .background(Palette.soon, in: Capsule())
                    }
                    if item.hotReason != nil && item.autoPriority {
                        Image(systemName: "bolt.fill").font(.system(size: 9)).foregroundStyle(Palette.priority)
                    }
                    Text(item.name ?? "Yükleniyor…")
                        .font(.footnote.weight(.semibold)).lineLimit(1)
                }
                if let price = formatPrice(item.price, item.currency) {
                    Text([item.colorName, price].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                SizeChips(item: item, compact: true)
                HStack(spacing: 6) {
                    if item.stockState != .unknown {
                        Pill(text: item.stockState.label, color: item.stockState.color)
                    }
                    if item.isBought {
                        Pill(text: "Alındı", systemImage: "checkmark", color: Palette.soon)
                    } else if !item.active {
                        Pill(text: "Duraklatıldı", systemImage: "pause.fill")
                    }
                    Spacer(minLength: 0)
                    CheckedAgo(date: item.lastCheckedAt, failed: item.lastError != nil)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .stockFrame(item.stockState, cornerRadius: 14)
        .contentShape(Rectangle())
    }
}

/// Product photo with a coloured stock-state band along its bottom edge.
struct RibbonImage: View {
    let item: TrackedItem
    let width: CGFloat
    let height: CGFloat
    var cornerRadius: CGFloat = 10
    var compact = false

    var body: some View {
        ProductImage(url: item.imageUrl, cornerRadius: 0)
            .frame(width: width, height: height)
            .overlay(alignment: .bottom) {
                if item.stockState != .unknown {
                    Text(ribbonText)
                        .font(.system(size: compact ? 7 : 9, weight: .heavy)).tracking(compact ? 0.4 : 0.8)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, compact ? 3 : 4)
                        .background(item.stockState.color.gradient)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .saturation(item.active ? 1 : 0)
    }

    private var ribbonText: String {
        switch item.stockState {
        case .wantedInStock: "STOKTA"
        case .wantedComingSoon: "YAKINDA"
        case .soldOut: "TÜKENDİ"
        case .otherSizesInStock: "BAŞKA BEDEN"
        case .unknown: ""
        }
    }
}
