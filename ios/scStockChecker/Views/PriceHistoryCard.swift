import Charts
import SwiftUI

struct PricePoint: Decodable, Identifiable {
    let id: Int
    let price: Double
    let recordedAt: Date

    enum CodingKeys: String, CodingKey {
        case id, price
        case recordedAt = "recorded_at"
    }
}

/// How the price moved since the product is tracked: "is this discount real?"
struct PriceHistoryCard: View {
    let item: TrackedItem
    @State private var points: [PricePoint]?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Fiyat geçmişi")
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    if let points, let first = points.first, let last = points.last {
                        if points.count > 1 {
                            chart(points)
                            summary(points, now: last.price)
                        } else {
                            Text("\(day(first.recordedAt)) tarihinden beri değişmedi: \(money(first.price))")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(points == nil ? "Yükleniyor…" : "Henüz fiyat kaydı yok.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task(id: item.price) {
            points = (try? await supabase.from("price_history").select("id, price, recorded_at")
                .eq("item_id", value: item.id).order("recorded_at").execute().value) ?? points ?? []
        }
    }

    private func chart(_ points: [PricePoint]) -> some View {
        let low = points.map(\.price).min() ?? 0, high = points.map(\.price).max() ?? 0
        let pad = max((high - low) * 0.15, 1)
        // The last known price holds until the last successful check.
        let end = max(item.lastCheckedAt ?? .now, points.last?.recordedAt ?? .now)
        return Chart {
            ForEach(points) { p in
                LineMark(x: .value("Tarih", p.recordedAt), y: .value("Fiyat", p.price))
                    .interpolationMethod(.stepEnd)
                PointMark(x: .value("Tarih", p.recordedAt), y: .value("Fiyat", p.price)).symbolSize(28)
            }
            if let last = points.last {
                LineMark(x: .value("Tarih", end), y: .value("Fiyat", last.price)).interpolationMethod(.stepEnd)
            }
        }
        .foregroundStyle(Palette.priority)
        .chartYScale(domain: (low - pad)...(high + pad))
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
        .environment(\.locale, Locale(identifier: "tr_TR"))
        .frame(height: 150)
        .accessibilityLabel("Fiyat grafiği")
    }

    @ViewBuilder
    private func summary(_ points: [PricePoint], now: Double) -> some View {
        if let low = points.min(by: { $0.price < $1.price }), let high = points.max(by: { $0.price < $1.price }) {
            Label(now <= low.price ? "Şu an takipteki en düşük fiyatında" : "Daha önce \(money(low.price)) olmuştu (\(day(low.recordedAt)))",
                  systemImage: now <= low.price ? "arrow.down.circle.fill" : "info.circle")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(now <= low.price ? Palette.inStock : Palette.warning)
            Text("En düşük \(money(low.price)) · En yüksek \(money(high.price)) · \(points.count - 1) değişiklik")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func money(_ v: Double) -> String { formatPrice(v, item.currency) ?? "\(v)" }
    private func day(_ d: Date) -> String { d.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "tr_TR"))) }
}
