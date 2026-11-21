import SwiftUI

/// "Log" tab: is checking alive (pulse panel with the last hour of activity),
/// which products need attention, and a collapsible check history by time range.
struct LogView: View {
    @Environment(Store.self) private var store
    @State private var minuteBars: [RunBucket] = []
    @State private var range: HistoryRange = .hour1
    @State private var history: [RunBucket] = []
    @State private var historyLoaded = false
    @State private var historyOpen = false
    @State private var productsOpen = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        pulse(now: context.date)
                    }
                    products
                    historySection
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .heroPage()
            .refreshable { await refresh() }
            .task {
                // Live updates drive the screen; this slow loop is only a safety net.
                while !Task.isCancelled {
                    await refresh()
                    try? await Task.sleep(for: .seconds(60))
                }
            }
            .onChange(of: store.liveTick) { Task { await refresh() } }
            .onChange(of: range) { Task { await loadHistory() } }
        }
    }

    private func refresh() async {
        minuteBars = await store.runBuckets(since: .now.addingTimeInterval(-3600), bucketSeconds: 60)
        await loadHistory()
    }

    private func loadHistory() async {
        history = await store.runBuckets(since: .now.addingTimeInterval(-range.seconds), bucketSeconds: range.bucketSeconds)
        historyLoaded = true
    }

    // MARK: Pulse panel

    private enum Health { case running, late, failing, paused, blocked }

    private func health(now: Date) -> Health {
        if store.isPaused { return .paused }
        if let until = store.settings?.backoffUntil, until > now { return .blocked }
        let last = store.runs.first
        let stretch = store.settings?.loadStretch ?? 1
        if last.map({ now.timeIntervalSince($0.startedAt) > Double(store.checkInterval) * stretch + 45 }) ?? true { return .late }
        if let last, !last.isHealthy { return .failing }
        return .running
    }

    private func pulse(now: Date) -> some View {
        let state = health(now: now)
        let last = store.runs.first?.startedAt
        let next = store.items.filter(\.active).compactMap(\.nextCheckAt).min()
        let load = store.settings?.loadPerMinute ?? 0
        let loadPct = Int((load / Store.requestBudget * 100).rounded())
        let failedHour = minuteBars.reduce(0) { $0 + $1.failed }

        let status: String = switch state {
        case .running: "Kontrol çalışıyor · son tarama \(agoText(last, now: now))"
        case .late: "Kontrol gecikti · son tarama \(agoText(last, now: now))"
        case .failing: "Bazı ürünler okunamadı"
        case .paused: "Takip kapalı · sunucu bekliyor"
        case .blocked: "Zara'dan engel sinyali · kısa mola"
        }
        let color: Color = switch state {
        case .running: Palette.inStock
        case .late: Palette.warning
        case .failing, .blocked: Palette.soldOut
        case .paused: .gray
        }

        return HeroPanel(
            eyebrow: "Sunucu · son 1 saat",
            title: "Kontrol nabzı",
            status: status,
            statusColor: color,
            statusAnimated: state == .running
        ) {
            EmptyView()
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                ActivityBars(buckets: minuteBars, now: now)
                HeroStats(stats: [
                    .init(value: state == .paused ? "—" : state == .blocked
                          ? untilText(store.settings?.backoffUntil ?? now, now: now)
                          : next.map { untilText($0, now: now) } ?? "—",
                          label: state == .blocked ? "Mola bitişi" : "Sıradaki"),
                    .init(value: state == .paused ? "—" : "%\(loadPct)", label: "Yük",
                          color: loadPct > 100 ? Palette.soldOut : loadPct > 60 ? Palette.warning : Palette.inStock),
                    .init(value: "\(failedHour)", label: "Hata (1 sa)",
                          color: Palette.soldOut, dim: failedHour == 0),
                ])
                if let note = note(state: state) {
                    Label(note.text, systemImage: note.icon)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
        } decoration: {
            EmptyView()
        }
    }

    private func note(state: Health) -> (text: String, icon: String)? {
        switch state {
        case .blocked:
            return ("Hesabınızı korumak için kontroller kısa süre bekliyor; sonra kendiliğinden devam eder.", "hand.raised.fill")
        case .paused:
            return ("Takip Ayarlar'dan açılıp kapatılır.", "pause.circle.fill")
        default:
            if let s = store.settings?.loadStretch, s > 1.05 {
                return (String(format: "Yük yüksek: normal ürünler %.1f kat seyrek kontrol ediliyor.", s), "tortoise.fill")
            }
            return nil
        }
    }

    // MARK: Products needing attention

    private var products: some View {
        let failing = store.items.filter { $0.lastError != nil }
        let fast = store.items.filter { $0.active && $0.lastError == nil && store.interval(of: $0) <= store.hotInterval }
        let pausedCount = store.items.filter { !$0.active }.count
        let fine = store.items.count - failing.count - pausedCount
        return VStack(alignment: .leading, spacing: 8) {
            CollapsibleTitle(title: "Ürünler", expanded: $productsOpen) {
                Text("\(store.items.count)").font(.caption).foregroundStyle(.secondary)
            }
            Card(padding: 0) {
                VStack(spacing: 0) {
                    SummaryRow(icon: failing.isEmpty ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                               color: failing.isEmpty ? Palette.inStock : Palette.warning,
                               text: failing.isEmpty
                                   ? "\(fine) ürün sorunsuz kontrol ediliyor"
                                   : "\(failing.count) ürün okunamıyor",
                               detail: pausedCount > 0 ? "\(pausedCount) durduruldu" : nil)
                    ForEach(failing) { item in
                        Divider().padding(.leading, 44)
                        ProductLogRow(item: item, note: item.lastError, noteColor: Palette.warning)
                    }
                    if productsOpen {
                        ForEach(fast) { item in
                            Divider().padding(.leading, 44)
                            ProductLogRow(item: item, note: item.hotReasonText ?? store.tier(of: item)?.name, noteColor: Palette.priority)
                        }
                        ForEach(store.items.filter { item in !failing.contains(item) && !fast.contains(item) }) { item in
                            Divider().padding(.leading, 44)
                            ProductLogRow(item: item, note: item.active ? nil : "Durduruldu", noteColor: .secondary)
                        }
                        ForEach(store.watchlists) { list in
                            Divider().padding(.leading, 44)
                            HStack(spacing: 12) {
                                Image(systemName: "heart.fill").foregroundStyle(.pink).frame(width: 20)
                                Text(list.name ?? "Liste").font(.footnote.weight(.medium)).lineLimit(1)
                                Spacer()
                                CheckedAgo(date: list.lastSyncedAt, failed: list.lastError != nil)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 10)
                        }
                    }
                }
            }
        }
    }

    // MARK: History

    private var historySection: some View {
        let runs = history.reduce(0) { $0 + $1.runs }
        let failed = history.reduce(0) { $0 + $1.failed }
        let cameIn = history.reduce(0) { $0 + $1.cameIn }
        return VStack(alignment: .leading, spacing: 10) {
            CollapsibleTitle(title: "Kontrol geçmişi", expanded: $historyOpen) { EmptyView() }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(HistoryRange.allCases) { r in
                        Chip(title: r.label, selected: range == r) { range = r }
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.horizontal, -16)
            Card(padding: 0) {
                VStack(spacing: 0) {
                    SummaryRow(icon: failed == 0 ? "waveform.path.ecg" : "xmark.octagon.fill",
                               color: failed == 0 ? Palette.inStock : Palette.soldOut,
                               text: !historyLoaded ? "Yükleniyor…" : runs == 0 ? "Bu aralıkta tarama yok" : "\(runs) tarama, \(failed == 0 ? "hatasız" : "\(failed) hatalı")",
                               detail: cameIn > 0 ? "\(cameIn) stok girişi" : nil)
                    if historyOpen {
                        ForEach(history) { bucket in
                            Divider().padding(.leading, 44)
                            BucketRow(bucket: bucket, seconds: range.bucketSeconds)
                        }
                    }
                }
            }
        }
    }

    private func untilText(_ date: Date, now: Date) -> String {
        let s = Int(date.timeIntervalSince(now))
        return s <= 0 ? "şimdi" : s < 60 ? "\(s) sn" : "\(s / 60) dk"
    }
}

enum HistoryRange: CaseIterable, Identifiable {
    case hour1, hour6, hour12, hour24

    var id: Self { self }
    var hours: Int { switch self { case .hour1: 1; case .hour6: 6; case .hour12: 12; case .hour24: 24 } }
    var label: String { "Son \(hours) saat" }
    var seconds: TimeInterval { TimeInterval(hours * 3600) }
    /// Row size: 5 min for the last hour, 30 min for 6 h, 1 h beyond.
    var bucketSeconds: Int { switch self { case .hour1: 300; case .hour6: 1800; case .hour12, .hour24: 3600 } }
}

/// The last 60 minutes, one bar per minute: height = items checked, red when a run failed.
struct ActivityBars: View {
    let buckets: [RunBucket]
    let now: Date

    var body: some View {
        let byMinute = Dictionary(buckets.map { (Int($0.bucket.timeIntervalSince1970) / 60, $0) }, uniquingKeysWith: { a, _ in a })
        let current = Int(now.timeIntervalSince1970) / 60
        let peak = max(buckets.map(\.items).max() ?? 1, 1)
        VStack(spacing: 4) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach((0..<60).reversed(), id: \.self) { ago in
                    let b = byMinute[current - ago]
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(b == nil ? Color.primary.opacity(0.1)
                              : b!.failed > 0 ? Palette.soldOut
                              : b!.cameIn > 0 ? Palette.soon : Palette.inStock.opacity(0.85))
                        .frame(height: b.map { 6 + 30 * CGFloat($0.items) / CGFloat(peak) } ?? 3)
                }
            }
            .frame(height: 36, alignment: .bottom)
            HStack {
                Text("60 dk önce")
                Spacer()
                Text("şimdi")
            }
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.secondary)
        }
    }
}

private struct SummaryRow: View {
    let icon: String
    let color: Color
    let text: String
    var detail: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 20)
            Text(text).font(.subheadline.weight(.semibold))
            Spacer()
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 12).padding(.vertical, 12)
    }
}

private struct ProductLogRow: View {
    let item: TrackedItem
    let note: String?
    let noteColor: Color

    var body: some View {
        HStack(spacing: 12) {
            ProductImage(url: item.imageUrl, cornerRadius: 5).frame(width: 20, height: 30)
                .saturation(item.active ? 1 : 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name ?? item.url).font(.footnote.weight(.medium)).lineLimit(1)
                if let note { Text(note).font(.caption2).foregroundStyle(noteColor).lineLimit(2) }
            }
            Spacer(minLength: 6)
            CheckedAgo(date: item.lastCheckedAt, failed: item.lastError != nil)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

private struct BucketRow: View {
    let bucket: RunBucket
    let seconds: Int

    var body: some View {
        let end = bucket.bucket.addingTimeInterval(TimeInterval(seconds))
        HStack(spacing: 12) {
            Circle().fill(bucket.failed > 0 ? Palette.soldOut : Palette.inStock).frame(width: 8, height: 8).frame(width: 20)
            Text("\(bucket.bucket.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))")
                .font(.footnote.weight(.medium).monospacedDigit())
            Spacer()
            if bucket.cameIn > 0 {
                Pill(text: "\(bucket.cameIn) stok", systemImage: "bag.fill", color: Palette.soon)
            }
            Text(bucket.failed > 0 ? "\(bucket.runs) tarama · \(bucket.failed) hata" : "\(bucket.runs) tarama")
                .font(.caption.monospacedDigit())
                .foregroundStyle(bucket.failed > 0 ? Palette.soldOut : .secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }
}
