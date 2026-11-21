import SwiftUI

// One look for the top of every tab: a dark panel with a small caps eyebrow,
// a big rounded title, a live status line, then the page's key numbers.
// Below it, pages use Palette.page with Card sections and Chip filters.

struct HeroPanel<Accessory: View, Content: View, Decoration: View>: View {
    let eyebrow: String
    let title: String
    let status: String
    var statusColor: Color = Palette.inStock
    var statusAnimated = true
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content
    @ViewBuilder var decoration: Decoration

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(eyebrow.uppercased(with: Locale(identifier: "tr_TR")))
                    .font(.caption2.weight(.bold)).tracking(1.4)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                HStack(spacing: 8) {
                    LiveDot(color: statusColor, animated: statusAnimated)
                    Text(status)
                        .font(.footnote.weight(.medium).monospacedDigit())
                        .foregroundStyle(.primary.opacity(0.75))
                        .lineLimit(1).minimumScaleFactor(0.75)
                    Spacer(minLength: 0)
                    accessory
                }
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.ink)
        .overlay(alignment: .topTrailing) { decoration.allowsHitTesting(false) }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.inkEdge, lineWidth: 1))
        .shadow(color: Palette.priority.opacity(0.08), radius: 16, y: 6)
    }
}

/// Up to three big numbers in a translucent strip inside a HeroPanel.
struct HeroStats: View {
    struct Stat: Identifiable {
        let value: String
        let label: String
        var color: Color = .primary
        var dim = false
        var id: String { label }
    }

    let stats: [Stat]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
                if index > 0 { Rectangle().fill(Color.primary.opacity(0.1)).frame(width: 1, height: 30) }
                VStack(spacing: 2) {
                    Text(stat.value)
                        .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(stat.dim ? Color.secondary.opacity(0.6) : stat.color)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .contentTransition(.numericText())
                    Text(stat.label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 12)
        .background(Palette.inkStrip, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Capsule filter chip shared by all tabs.
struct Chip: View {
    let title: String
    var count: Int?
    var dot: Color?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
                Text(title)
                if let count { Text("\(count)").monospacedDigit().opacity(0.6) }
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .foregroundStyle(selected ? Color(.systemBackground) : .primary)
            .background(selected ? Color.primary : Palette.card, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Section heading that opens and closes its content, with a rotating chevron.
struct CollapsibleTitle<Trailing: View>: View {
    let title: String
    @Binding var expanded: Bool
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text(title.uppercased(with: Locale(identifier: "tr_TR")))
                        .font(.caption.weight(.semibold)).tracking(0.6)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
            trailing
        }
        .padding(.horizontal, 4)
    }
}

extension View {
    /// Same page chrome on every tab: no bar title (the hero is the title).
    func heroPage() -> some View {
        self.background(Palette.page)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// Form section header in the same small caps style as SectionTitle.
struct FormHeader: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title.uppercased(with: Locale(identifier: "tr_TR")))
            .font(.caption.weight(.semibold)).tracking(0.6)
            .foregroundStyle(.secondary)
    }
}

enum HeroPanelLayout {
    /// Space above the panel on tabs without a search bar, so it sits as low as on Takip
    /// (where the toolbar buttons and the search field are above it).
    static let topInset: CGFloat = 118
}
