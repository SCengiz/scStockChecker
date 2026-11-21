import SwiftUI

/// Top of the Takip tab: a dark "radar" panel with the live status and the key numbers.
struct TrackingHero: View {
    @Environment(Store.self) private var store
    @State private var spin = false

    private static let ink = LinearGradient(
        colors: [Color(red: 0.07, green: 0.08, blue: 0.14), Color(red: 0.17, green: 0.11, blue: 0.30)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            content(now: context.date)
        }
        .background(Self.ink)
        .overlay(alignment: .topTrailing) { radar.allowsHitTesting(false) }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
        .environment(\.colorScheme, .dark)
    }

    private var active: Int { store.items.filter(\.active).count }
    private var paused: Bool { store.isPaused }

    private func content(now: Date) -> some View {
        let lastCheck = store.items.compactMap(\.lastCheckedAt).max()
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(now.formatted(Date.FormatStyle(locale: Locale(identifier: "tr_TR")).weekday(.wide).day().month(.wide)).uppercased(with: Locale(identifier: "tr_TR")))
                    .font(.caption2.weight(.bold)).tracking(1.4)
                    .foregroundStyle(.white.opacity(0.55))
                Text("Stok radarı")
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                HStack(spacing: 8) {
                    LiveDot(color: paused ? .gray : Palette.inStock, animated: !paused)
                    Text(paused
                         ? "Takip kapalı · hiçbir ürün kontrol edilmiyor"
                         : "\(active) ürün izleniyor · son tarama \(agoText(lastCheck, now: now))")
                        .font(.footnote.weight(.medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(1).minimumScaleFactor(0.8)
                    if paused {
                        Spacer(minLength: 0)
                        Button("Aç") { Task { try? await store.setPaused(false) } }
                            .font(.caption.weight(.bold))
                            .buttonStyle(.borderedProminent).tint(Palette.inStock).controlSize(.mini)
                    }
                }
            }
            HStack(spacing: 0) {
                stat(store.items.filter { !$0.availableWanted.isEmpty }.count, "Stokta", Palette.inStock)
                divider
                stat(store.items.filter { $0.stockState == .wantedComingSoon }.count, "Yakında", Palette.soon)
                divider
                stat(store.items.filter { $0.active && store.interval(of: $0) <= store.hotInterval }.count, "Öncelikli", Palette.priority)
            }
            .padding(.vertical, 12)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stat(_ value: Int, _ label: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(value > 0 ? color : .white.opacity(0.35))
                .contentTransition(.numericText())
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity)
    }

    private var divider: some View {
        Rectangle().fill(.white.opacity(0.12)).frame(width: 1, height: 30)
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
                        let on = selection == filter
                        Button {
                            withAnimation(.snappy) { selection = filter }
                        } label: {
                            HStack(spacing: 5) {
                                if filter != .all { Circle().fill(filter.color).frame(width: 6, height: 6) }
                                Text(filter.rawValue)
                                Text("\(count)").monospacedDigit().opacity(0.6)
                            }
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .foregroundStyle(on ? Color(.systemBackground) : .primary)
                            .background(on ? Color.primary : Palette.card, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.horizontal, -16)
    }
}
