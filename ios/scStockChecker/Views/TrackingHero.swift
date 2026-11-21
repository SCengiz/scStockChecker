import SwiftUI

/// Top of the Takip tab: radar panel with the live status and the key numbers.
struct TrackingHero: View {
    @Environment(Store.self) private var store
    @State private var spin = false

    private var paused: Bool { store.isPaused }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            let lastCheck = store.items.compactMap(\.lastCheckedAt).max()
            let inStock = store.items.filter { !$0.availableWanted.isEmpty }.count
            let soon = store.items.filter { $0.stockState == .wantedComingSoon }.count
            let fast = store.items.filter { $0.active && store.interval(of: $0) <= store.hotInterval }.count
            HeroPanel(
                eyebrow: now.formatted(Date.FormatStyle(locale: Locale(identifier: "tr_TR")).weekday(.wide).day().month(.wide)),
                title: "Stok radarı",
                status: paused
                    ? "Takip kapalı · hiçbir ürün kontrol edilmiyor"
                    : "\(store.items.filter(\.active).count) ürün izleniyor · son tarama \(agoText(lastCheck, now: now))",
                statusColor: paused ? .gray : Palette.inStock,
                statusAnimated: !paused
            ) {
                if paused { HeroButton(title: "Aç") { Task { try? await store.setPaused(false) } } }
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
                Circle().stroke(.white.opacity(0.07), lineWidth: 1)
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

    var id: Self { self }

    var color: Color {
        switch self {
        case .all: .primary
        case .inStock: Palette.inStock
        case .soon: Palette.soon
        case .priority: Palette.priority
        case .paused: .secondary
        }
    }

    @MainActor
    func includes(_ item: TrackedItem, store: Store) -> Bool {
        switch self {
        case .all: true
        case .inStock: !item.availableWanted.isEmpty
        case .soon: item.stockState == .wantedComingSoon
        case .priority: item.active && store.interval(of: item) <= store.hotInterval
        case .paused: !item.active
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
