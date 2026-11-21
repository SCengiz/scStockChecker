import SwiftUI

/// "İstatistik" tab: what the tracking has found over time.
/// Restock hours, current stock picture, products that restock most, system load.
struct StatsView: View {
    @Environment(Store.self) private var store
    @State private var runs24h: [RunBucket] = []

    private var restocks: [StockEvent] { store.events.filter { $0.kind == .inStock } }
    private var weekRestocks: [StockEvent] {
        restocks.filter { $0.startedAt > .now.addingTimeInterval(-7 * 86400) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    hero
                    hours
                    stockMix
                    topProducts
                    system
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .heroPage()
            .refreshable { await load() }
            .task { await load() }
            .onChange(of: store.liveTick) {
                Task { runs24h = await store.runBuckets(since: .now.addingTimeInterval(-86400), bucketSeconds: 3600) }
            }
        }
    }

    private func load() async {
        await store.reload()
        runs24h = await store.runBuckets(since: .now.addingTimeInterval(-86400), bucketSeconds: 3600)
    }

    // MARK: Hero

    private var hero: some View {
        let durations = restocks.compactMap { e in e.endedAt.map { $0.timeIntervalSince(e.startedAt) } }
        let avgMinutes = durations.isEmpty ? nil : Int(durations.reduce(0, +) / Double(durations.count) / 60)
        return HeroPanel(
            eyebrow: "Son 7 gün",
            title: "İstatistik",
            status: weekRestocks.isEmpty ? "Bu hafta stoğa giriş yok" : "\(weekRestocks.count) kez bir beden stoğa girdi",
            statusColor: weekRestocks.isEmpty ? .gray : Palette.inStock,
            statusAnimated: false
        ) {
            EmptyView()
        } content: {
            HeroStats(stats: [
                .init(value: "\(store.items.count)", label: "Takipte"),
                .init(value: "\(weekRestocks.count)", label: "Stok girişi", color: Palette.inStock, dim: weekRestocks.isEmpty),
                .init(value: avgMinutes.map { $0 < 60 ? "\($0) dk" : "\($0 / 60) sa" } ?? "—", label: "Stokta kalma"),
            ])
        } decoration: {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 54)).foregroundStyle(Palette.priority.opacity(0.12))
                .padding(18)
        }
    }

    // MARK: Restock hours

    private var hours: some View {
        let counts = Dictionary(grouping: restocks, by: { Calendar.current.component(.hour, from: $0.startedAt) })
            .mapValues(\.count)
        let peak = counts.max { $0.value < $1.value }
        let top = max(counts.values.max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Stoğa giriş saatleri")
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    if let peak {
                        Text(String(format: "En çok %02d:00–%02d:00 arası geliyor", peak.key, (peak.key + 1) % 24))
                            .font(.subheadline.weight(.semibold))
                    } else {
                        Text("Henüz stoğa giriş olmadı; geldikçe burada saatleri göreceksiniz.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(0..<24, id: \.self) { hour in
                            let n = counts[hour] ?? 0
                            RoundedRectangle(cornerRadius: 2)
                                .fill(n == 0 ? Color.primary.opacity(0.08) : hour == peak?.key ? Palette.inStock : Palette.inStock.opacity(0.5))
                                .frame(height: n == 0 ? 3 : 8 + 52 * CGFloat(n) / CGFloat(top))
                        }
                    }
                    .frame(height: 60, alignment: .bottom)
                    HStack {
                        ForEach(["00", "06", "12", "18", "24"], id: \.self) { label in
                            Text(label)
                            if label != "24" { Spacer() }
                        }
                    }
                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Current stock picture

    private var stockMix: some View {
        let states: [(TrackedItem.StockState, String)] = [
            (.wantedInStock, "Bedenin stokta"), (.wantedComingSoon, "Yakında"),
            (.otherSizesInStock, "Başka beden"), (.soldOut, "Tükendi"),
        ]
        let counts = states.map { state in (state, store.items.filter { $0.stockState == state.0 }.count) }
        let total = max(counts.reduce(0) { $0 + $1.1 }, 1)
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Şu anki durum")
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            ForEach(counts.filter { $0.1 > 0 }, id: \.0.1) { entry in
                                Rectangle().fill(entry.0.0.color)
                                    .frame(width: max(4, geo.size.width * CGFloat(entry.1) / CGFloat(total) - 2))
                            }
                        }
                    }
                    .frame(height: 12)
                    .clipShape(Capsule())
                    FlowLayout(spacing: 12) {
                        ForEach(counts, id: \.0.1) { entry in
                            HStack(spacing: 5) {
                                Circle().fill(entry.0.0.color).frame(width: 8, height: 8)
                                Text(entry.0.1).font(.caption)
                                Text("\(entry.1)").font(.caption.weight(.semibold).monospacedDigit())
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Products that restock most

    private struct Ranked: Identifiable {
        let id: UUID
        let count: Int
        /// Average minutes in stock, when it sold out again at least once.
        let avg: Int?
    }

    private func rankedProducts() -> [Ranked] {
        var byItem: [UUID: [StockEvent]] = [:]
        for e in restocks { if let id = e.itemId { byItem[id, default: []].append(e) } }
        let list: [Ranked] = byItem.map { id, events in
            let spans: [TimeInterval] = events.compactMap { e in e.endedAt?.timeIntervalSince(e.startedAt) }
            let avg: Int? = spans.isEmpty ? nil : Int(spans.reduce(0, +) / Double(spans.count) / 60)
            return Ranked(id: id, count: events.count, avg: avg)
        }
        return Array(list.sorted { $0.count > $1.count }.prefix(5))
    }

    private func stayText(_ m: Int) -> String {
        m < 1 ? "1 dk'dan az" : m < 60 ? "\(m) dk" : "\(m / 60) sa"
    }

    @ViewBuilder
    private var topProducts: some View {
        let ranked = rankedProducts()
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("En çok gelip gidenler")
            Card(padding: 0) {
                VStack(spacing: 0) {
                    if ranked.isEmpty {
                        Text("Henüz veri yok.").font(.footnote).foregroundStyle(.secondary).padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(Array(ranked.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { Divider().padding(.leading, 56) }
                        let item = store.item(id: entry.id)
                        HStack(spacing: 12) {
                            ProductImage(url: item?.imageUrl, cornerRadius: 6).frame(width: 32, height: 48)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item?.name ?? "Silinmiş ürün").font(.footnote.weight(.medium)).lineLimit(1)
                                if let avg = entry.avg {
                                    Text("Ortalama \(stayText(avg)) stokta kalıyor")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Text("\(entry.count) kez").font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(Palette.inStock)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                    }
                }
            }
        }
    }

    // MARK: System

    private var system: some View {
        let loadPct = Int((store.estimatedLoad() / Store.requestBudget * 100).rounded())
        let scans = runs24h.reduce(0) { $0 + $1.runs }
        let failed = runs24h.reduce(0) { $0 + $1.failed }
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Sistem")
            HStack(spacing: 10) {
                StatTile(value: "%\(loadPct)", label: "Yük", color: LoadLevel(ratio: Double(loadPct) / 100).color)
                StatTile(value: "\(scans)", label: failed > 0 ? "Tarama · \(failed) hata" : "Tarama (24 sa)",
                         color: failed > 0 ? Palette.soldOut : .primary)
                StatTile(value: "\(store.watchlists.count)", label: "Liste")
            }
        }
    }
}
