import SwiftUI

/// Top of the Takip tab: radar panel with the live status and the key numbers.
struct TrackingHero: View {
    @Environment(Store.self) private var store
    @State private var spin = false

    private var paused: Bool { store.isPaused }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            let lastCheck = store.tracking.compactMap(\.lastCheckedAt).max()
            let inStock = store.tracking.filter { !$0.availableWanted.isEmpty }.count
            let soon = store.tracking.filter { $0.stockState == .wantedComingSoon }.count
            let fast = store.tracking.filter { $0.active && store.interval(of: $0) <= store.hotInterval }.count
            HeroPanel(
                eyebrow: now.formatted(Date.FormatStyle(locale: Locale(identifier: "tr_TR")).weekday(.wide).day().month(.wide)),
                title: "Stok radarı",
                status: paused
                    ? "Takip kapalı · Ayarlar'dan açabilirsiniz"
                    : store.profile?.isQuiet(at: now) == true
                    ? "Sessiz saatler · \(String(format: "%02d:00", store.profile?.quietEnd ?? 8))'de devam"
                    : "\(store.tracking.filter(\.active).count) ürün izleniyor · son tarama \(agoText(lastCheck, now: now))",
                statusColor: paused || store.profile?.isQuiet(at: now) == true ? .gray : Palette.inStock,
                statusAnimated: !paused && store.profile?.isQuiet(at: now) != true
            ) {
                EmptyView()
            } content: {
                HeroStats(stats: [
                    .init(value: "\(inStock)", label: "Stokta", color: Palette.inStock, dim: inStock == 0),
                    .init(value: "\(soon)", label: "Yakında", color: Palette.soon, dim: soon == 0),
                    .init(value: "\(fast)", label: "Öncelikli", color: Palette.priority, dim: fast == 0),
                ])
            } decoration: {
                radar
            }
        }
    }

    /// Concentric rings with a rotating sweep while checks run.
    private var radar: some View {
        ZStack {
            ForEach(1...4, id: \.self) { ring in
                Circle().stroke(Color.primary.opacity(0.07), lineWidth: 1)
                    .frame(width: CGFloat(ring) * 60, height: CGFloat(ring) * 60)
            }
            if !paused {
                Circle()
                    .fill(AngularGradient(colors: [Palette.inStock.opacity(0.28), .clear, .clear],
                                          center: .center, startAngle: .degrees(0), endAngle: .degrees(360)))
                    .frame(width: 240, height: 240)
                    .rotationEffect(.degrees(spin ? 360 : 0))
                    .onAppear {
                        withAnimation(.linear(duration: 4).repeatForever(autoreverses: false)) { spin = true }
                    }
            }
        }
        .frame(width: 240, height: 240)
        .offset(x: 80, y: -70)
    }
}

/// What the item list shows.
enum ItemFilter: String, CaseIterable, Identifiable {
    case all = "Tümü"
    case inStock = "Stokta"
    case soon = "Yakında"
    case priority = "Öncelikli"
    case paused = "Durdurulan"
    case bought = "Alınanlar"

    var id: Self { self }

    var color: Color {
        switch self {
        case .all: .primary
        case .inStock: Palette.inStock
        case .soon: Palette.soon
        case .priority: Palette.priority
        case .paused: .secondary
        case .bought: Palette.soon
        }
    }

    @MainActor
    func includes(_ item: TrackedItem, store: Store) -> Bool {
        if self == .bought { return item.isBought }
        if item.isBought && self != .all { return false }
        switch self {
        case .all, .bought: return true
        case .inStock: return !item.availableWanted.isEmpty
        case .soon: return item.stockState == .wantedComingSoon
        case .priority: return item.active && store.interval(of: item) <= store.hotInterval
        case .paused: return !item.active
        }
    }
}

/// Horizontal filter chips with counts.
struct FilterChips: View {
    @Environment(Store.self) private var store
    @Binding var selection: ItemFilter

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ItemFilter.allCases) { filter in
                    let count = store.items.filter { filter.includes($0, store: store) }.count
                    if filter == .all || count > 0 {
                        Chip(title: filter.rawValue, count: count, dot: filter == .all ? nil : filter.color,
                             selected: selection == filter) {
                            withAnimation(.snappy) { selection = filter }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.horizontal, -16)
    }
}
