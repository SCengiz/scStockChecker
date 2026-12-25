import SwiftUI

struct ItemDetailView: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    let itemId: UUID

    private var item: TrackedItem? { store.items.first { $0.id == itemId } }
    private let columns = [GridItem(.adaptive(minimum: 72), spacing: 8)]

    var body: some View {
        if let item {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header(item)
                    sizes(item)
                    PriceHistoryCard(item: item)
                    TargetPriceCard(item: item)
                    frequency(item)
                    history(item)
                    settings(item)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Palette.page)
            .navigationTitle(item.brand.brandDisplayName)
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await store.reload() }
        } else {
            ContentUnavailableView("Ürün bulunamadı", systemImage: "questionmark")
        }
    }

    private func header(_ item: TrackedItem) -> some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    ProductImage(url: item.imageUrl).frame(width: 110, height: 165)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.name ?? "")
                            .font(.title3.weight(.semibold))
                        if let color = item.colorName { Text(color).foregroundStyle(.secondary) }
                        if let price = formatPrice(item.price, item.currency) {
                            Text(price).font(.headline)
                        }
                        Spacer(minLength: 0)
                        ItemBadges(item: item)
                        CheckedAgo(date: item.lastCheckedAt, failed: item.lastError != nil)
                    }
                }
                if let url = item.productURL {
                    let inStock = item.stockState == .wantedInStock
                    let cartSize = CartRequest.supports(url) ? item.cartSize : nil
                    let asksSize = CartRequest.supports(url) && inStock && cartSize == nil
                    Button {
                        if let cartSize {
                            Push.shared.cartRequest = CartRequest(url: url, sizes: [cartSize])
                        } else if asksSize {
                            Push.shared.sizeChoice = SizeChoice(itemId: item.id, url: url)
                        } else {
                            openURL(url)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: inStock ? "bag.fill.badge.plus" : "bag.fill")
                            Text(cartSize.map { "\(TrackedItem.shortSize($0)) stokta! Sepete ekle" } ?? (asksSize ? "Stokta! Beden seç" : inStock ? "Stokta! \(item.brand.brandDisplayName)'da aç" : "\(item.brand.brandDisplayName)'da aç"))
                            Image(systemName: "arrow.up.right").font(.subheadline.weight(.bold)).opacity(0.8)
                        }
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(
                            inStock
                                ? LinearGradient(colors: [Color(red: 0.2, green: 0.8, blue: 0.47), Palette.inStock],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing)
                                : Brand.gradient,
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                        .shadow(color: (inStock ? Palette.inStock : Brand.rose).opacity(0.3), radius: 10, y: 5)
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    Task { try? await store.setBought(!item.isBought, item: item) }
                } label: {
                    Label(item.isBought
                          ? "Alındı · \(item.boughtAt!.formatted(.dateTime.day().month())) · geri al"
                          : "Aldım, takibi bitir",
                          systemImage: item.isBought ? "arrow.uturn.backward" : "checkmark.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
                .tint(item.isBought ? .secondary : Palette.soon)
            }
        }
        .stockFrame(item.stockState)
    }

    private func sizes(_ item: TrackedItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Takip edilen bedenler") {
                if let mine = store.profile?.mySizes, !mine.matches(in: item.sizes.map(\.name)).isEmpty,
                   Set(mine.matches(in: item.sizes.map(\.name))) != Set(item.wantedSizes) {
                    Button("Bedenlerimi seç") { Task { _ = try? await store.applyMySizes(to: [item]) } }
                        .font(.caption.weight(.semibold))
                }
                if !item.wantedSizes.isEmpty {
                    Button("Temizle") { Task { try? await store.updateWantedSizes(item: item, sizes: []) } }
                        .font(.caption)
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    if item.sizes.isEmpty {
                        Text("İlk kontrol bekleniyor…").font(.footnote).foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(item.sizes, id: \.name) { size in
                            SizeToggle(size: size, selected: !item.wantedSizes.isEmpty && item.isWanted(size.name)) {
                                Task { await toggle(size.name, in: item) }
                            }
                        }
                    }
                    Text(item.wantedSizes.isEmpty
                         ? "Beden seçilmedi: herhangi bir beden stoğa girince bildirim gelir."
                         : "Seçili bedenlerden biri stoğa girince veya \"yakında\" olunca bildirim gelir.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func frequency(_ item: TrackedItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Kontrol sıklığı")
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Picker(selection: Binding(
                        get: { store.tier(of: item)?.id },
                        set: { id in Task { try? await store.setTier(id, for: [item.id]) } }
                    )) {
                        ForEach(store.tiers) { tier in
                            Text("\(tier.name) · \(intervalText(tier.intervalSeconds))").tag(Optional(tier.id))
                        }
                    } label: {
                        Label("Grup", systemImage: store.tier(of: item)?.icon ?? "clock")
                    }
                    .pickerStyle(.menu)
                    Divider()
                    Toggle(isOn: Binding(
                        get: { item.autoPriority },
                        set: { value in Task { try? await store.setAutoPriority(value, for: [item.id]) } }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Otomatik öncelik")
                            Text("Beden yakında, yeni tükenmiş veya genelde geldiği saatteyse \(intervalText(store.hotInterval))'de bir kontrol edilir.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Divider()
                    HStack {
                        Text("Şu anki aralık").font(.subheadline)
                        Spacer()
                        Text(intervalText(store.interval(of: item)))
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                    }
                    if let reason = item.hotReasonText, item.autoPriority {
                        Label("Öncelikli: \(reason)", systemImage: "bolt.fill")
                            .font(.footnote.weight(.medium)).foregroundStyle(Palette.priority)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func history(_ item: TrackedItem) -> some View {
        let restocks = store.restocks(of: item)
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Stok geçmişi")
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    if restocks.isEmpty {
                        Text("Takibe alındığından beri hiçbir bedeni stoğa girip çıkmadı.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Label(summary(restocks), systemImage: "arrow.triangle.2.circlepath")
                            .font(.footnote.weight(.semibold))
                        if let pattern = hourPattern(restocks) {
                            Label(pattern, systemImage: "clock").font(.footnote.weight(.medium))
                        }
                        ForEach(restocks.prefix(8)) { event in
                            HStack {
                                Text("Beden \(TrackedItem.shortSize(event.sizeName))").font(.footnote.weight(.medium))
                                    .foregroundStyle(event.isWanted ? .primary : .secondary)
                                if !event.isWanted {
                                    Image(systemName: "bell.slash").font(.caption2).foregroundStyle(.tertiary)
                                }
                                Spacer()
                                Text(event.startedAt.formatted(.dateTime.day().month().hour().minute()))
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                if let end = event.endedAt {
                                    Text("· \(minutes(event.startedAt, end))").font(.caption).foregroundStyle(Palette.soldOut)
                                } else {
                                    Text("· stokta").font(.caption).foregroundStyle(Palette.inStock)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// "5 kez stoğa girdi · ortalama 3 dk stokta kaldı"
    private func summary(_ events: [StockEvent]) -> String {
        let spans = events.compactMap { e in e.endedAt.map { $0.timeIntervalSince(e.startedAt) } }
        var text = "\(events.count) kez stoğa girdi"
        if !spans.isEmpty {
            text += " · ortalama \(stay(spans.reduce(0, +) / Double(spans.count))) stokta kaldı"
        }
        return text
    }

    private func settings(_ item: TrackedItem) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Takip et", isOn: Binding(
                    get: { item.active },
                    set: { value in Task { try? await store.setActive(item: item, value) } }
                ))
                if let error = item.lastError {
                    Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Palette.warning)
                }
                if item.watchlistIds.isEmpty {
                    Divider()
                    Button("Takipten çıkar", role: .destructive) {
                        Task {
                            try? await store.delete(item: item)
                            dismiss()
                        }
                    }
                } else {
                    Text(item.watchlistIds.count > 1
                         ? "Bu ürün \(item.watchlistIds.count) favori listesinde; tek kayıt olarak bir kez kontrol edilir. Hepsinden çıkarınca takipten de çıkar."
                         : "Bu ürün bir favori listesinden geliyor; listeden çıkarınca takipten de çıkar.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// "Genelde 09:00–10:00 arası geliyor" when restocks cluster in one hour.
    private func hourPattern(_ events: [StockEvent]) -> String? {
        guard events.count >= 2 else { return nil }
        let hours = events.map { Calendar.current.component(.hour, from: $0.startedAt) }
        let counts = Dictionary(grouping: hours, by: { $0 }).mapValues(\.count)
        guard let (hour, count) = counts.max(by: { $0.value < $1.value }), count >= 2 else { return nil }
        return String(format: "%d kez stoğa girdi, genelde %02d:00–%02d:00 arası", events.count, hour, (hour + 1) % 24)
    }

    private func stay(_ seconds: TimeInterval) -> String {
        let m = Int(seconds / 60)
        return m < 1 ? "1 dk'dan az" : m < 60 ? "\(m) dk" : "\(m / 60) sa \(m % 60) dk"
    }

    private func minutes(_ start: Date, _ end: Date) -> String {
        let m = Int(end.timeIntervalSince(start) / 60)
        return m < 1 ? "<1 dk kaldı" : m < 60 ? "\(m) dk kaldı" : "\(m / 60) sa kaldı"
    }

    private func toggle(_ size: String, in item: TrackedItem) async {
        // Match the way sizes are compared ("M" selects "M (US M)"), and keep the product's size order.
        let key = TrackedItem.sizeKey(size)
        var sizes = item.wantedSizes
        if sizes.contains(where: { TrackedItem.sizeKey($0) == key }) {
            sizes.removeAll { TrackedItem.sizeKey($0) == key }
        } else {
            sizes.append(size)
        }
        let order = item.sizes.map(\.name)
        sizes.sort { (order.firstIndex(of: $0) ?? .max) < (order.firstIndex(of: $1) ?? .max) }
        try? await store.updateWantedSizes(item: item, sizes: sizes)
    }
}

/// A size tile: name, availability, and whether it is tracked.
struct SizeToggle: View {
    let size: StoredSize
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(TrackedItem.shortSize(size.name)).font(.subheadline.weight(.semibold)).lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(size.availability.label).font(.system(size: 10, weight: .medium))
                    .foregroundStyle(availabilityColor(size.availability))
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(selected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1.5)
            )
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill").font(.caption).padding(4)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

/// "Hedef fiyat": price drops notify only once the price reaches this.
private struct TargetPriceCard: View {
    @Environment(Store.self) private var store
    let item: TrackedItem
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Fiyat bildirimi")
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Hedef fiyat", systemImage: "target")
                        Spacer()
                        TextField("Yok", text: $text)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .focused($focused)
                            .frame(maxWidth: 110)
                        Text(symbol).foregroundStyle(.secondary)
                    }
                    Text(hint)
                        .font(.caption).foregroundStyle(.secondary)
                    if let target = item.targetPrice, let price = item.price, price <= target {
                        Label("Şu an zaten hedefin altında", systemImage: "checkmark.seal.fill")
                            .font(.caption.weight(.medium)).foregroundStyle(Palette.inStock)
                    }
                }
            }
        }
        .onAppear { text = item.targetPrice.map(Self.format) ?? "" }
        .onChange(of: focused) { if !focused { save() } }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if focused {
                    if item.targetPrice != nil { Button("Kaldır") { text = ""; focused = false } }
                    Spacer()
                    Button("Tamam") { focused = false }
                }
            }
        }
    }

    private var symbol: String { item.currency == "TRY" || item.currency == nil ? "TL" : item.currency! }

    private var hint: String {
        item.targetPrice == nil
            ? "Boşken her fiyat düşüşünde bildirim gelir. Bir tutar yazarsan sadece fiyat o tutara inince haber veririm."
            : "Fiyat bu tutara ya da altına inince bildirim gelir. Daha küçük düşüşler sessizce geçmişe yazılır."
    }

    private func save() {
        let cleaned = text.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        let value = Double(cleaned).flatMap { $0 > 0 ? $0 : nil }
        text = value.map(Self.format) ?? ""
        guard value != item.targetPrice else { return }
        Task { try? await store.setTargetPrice(value, item: item) }
    }

    private static func format(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "tr_TR")))
    }
}
