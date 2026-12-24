import CoreLocation
import MapKit
import SwiftUI
import WebKit

struct NearbyStore: Decodable, Identifiable {
    struct Size: Decodable { let name: String; let stock: Int }
    let id: Int
    let name, city, address: String
    let latitude, longitude: Double
    let hours: String?
    let sizes: [Size]

    /// Street shops come without a name; their address stands in.
    var title: String { name.isEmpty ? address : name }
    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
}

/// "Yakındaki mağazalar": which Zara shops have the product now. Asked only on a tap.
struct StoreStockCard: View {
    let item: TrackedItem
    @AppStorage("storeStockPlace") private var place = ""
    @State private var stores: [NearbyStore]?
    @State private var searched = 0
    @State private var origin: CLLocation?
    @State private var isLoading = false
    @State private var error: String?
    @State private var locator = Locator()
    @State private var page: ZaraStorePage?
    @FocusState private var focused: Bool

    static func supports(_ item: TrackedItem) -> Bool { item.brand == "zara" && item.colorId != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Yakındaki mağazalar")
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        TextField("Semt veya şehir (ör. Kadıköy)", text: $place)
                            .textFieldStyle(.roundedBorder).submitLabel(.search).autocorrectionDisabled()
                            .focused($focused)
                            .onSubmit { search(useLocation: false) }
                        Button("Ara") { search(useLocation: false) }
                            .buttonStyle(.borderedProminent)
                            .disabled(isLoading || place.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Button { search(useLocation: true) } label: {
                        Label("Konumuma göre bak", systemImage: "location")
                    }
                    .font(.subheadline).disabled(isLoading)
                    if isLoading {
                        HStack(spacing: 10) { ProgressView(); Text("Mağazalara bakılıyor…").font(.footnote).foregroundStyle(.secondary) }
                    } else if let error {
                        Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Palette.warning)
                    } else if stores != nil {
                        results
                    }
                    Text("Zara'nın mağaza stoğu bilgi amaçlıdır; gitmeden önce mağazayı aramak iyi olur.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        // Zara's page has to be in the window to run; it is never seen.
        .background {
            if let page {
                ZaraStoreWebView(page: page)
                    .frame(width: 390, height: 700).opacity(0.01)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private var results: some View {
        let found = (stores ?? []).filter { s in s.sizes.contains { item.isWanted($0.name) } }
        if found.isEmpty {
            Text(searched == 0 ? "Bu civarda Zara mağazası bulunamadı."
                 : "Yakındaki \(searched) mağazada \(item.wantedSizes.isEmpty ? "bu üründen" : "seçtiğin bedenden") yok.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        ForEach(found) { store in
            Button { openMap(store) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(store.title).font(.subheadline.weight(.semibold))
                        Spacer()
                        if let origin {
                            Text(distance(store.location.distance(from: origin))).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    Text(store.sizes.filter { item.isWanted($0.name) }
                        .map { "\(TrackedItem.shortSize($0.name)): \($0.stock) adet" }.joined(separator: " · "))
                        .font(.footnote.weight(.medium)).foregroundStyle(Palette.inStock)
                    Text([store.name.isEmpty ? nil : store.address, store.hours.map { "Bugün \($0)" }].compactMap(\.self).joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Haritada açar")
            if store.id != found.last?.id { Divider() }
        }
    }

    private func search(useLocation: Bool) {
        focused = false
        isLoading = true
        error = nil
        Task {
            defer { isLoading = false }
            do {
                let here = useLocation ? try await locator.current() : try await geocode(place)
                guard let url = item.productURL, let productId = item.colorId else { return }
                let page = ZaraStorePage(url: url)
                self.page = page
                defer { self.page = nil }
                let answer = try await page.stores(productId: productId, near: here.coordinate)
                origin = here
                searched = answer.searched
                stores = answer.stores.sorted { $0.location.distance(from: here) < $1.location.distance(from: here) }
            } catch let e as PlaceError {
                error = e.message
            } catch {
                self.error = "Mağaza stoğu okunamadı, biraz sonra tekrar dene."
            }
        }
    }

    private func geocode(_ text: String) async throws -> CLLocation {
        guard let found = try? await CLGeocoder().geocodeAddressString("\(text), Türkiye").first?.location else {
            throw PlaceError(message: "\"\(text)\" bulunamadı. Semt ya da şehir adı yaz.")
        }
        return found
    }

    private func distance(_ meters: Double) -> String {
        meters < 1000 ? "\(Int((meters / 100).rounded()) * 100) m"
            : "\((meters / 1000).formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "tr_TR")))) km"
    }

    private func openMap(_ store: NearbyStore) {
        let target = MKMapItem(placemark: MKPlacemark(coordinate: store.location.coordinate))
        target.name = "Zara \(store.title)"
        target.openInMaps()
    }
}

struct PlaceError: Error { let message: String }

/// Zara answers store stock only to its own pages, so the question is asked from the
/// product page, on this iPhone, once per tap. The place goes to Zara alone.
@MainActor
final class ZaraStorePage: NSObject, WKNavigationDelegate {
    struct Answer: Decodable { let searched: Int; let stores: [NearbyStore] }

    let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
    private let url: URL
    private var isReady = false

    init(url: URL) {
        self.url = url
        super.init()
        webView.navigationDelegate = self
    }

    func stores(productId: String, near: CLLocationCoordinate2D) async throws -> Answer {
        let failed = PlaceError(message: "Zara şu an mağaza stoğunu vermiyor, biraz sonra tekrar dene.")
        webView.load(URLRequest(url: url))
        for _ in 0..<100 where !isReady { try await Task.sleep(for: .milliseconds(200)) }
        guard isReady else { throw failed }
        let day = Date.now.formatted(.verbatim("\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)",
                                               timeZone: .current, calendar: .init(identifier: .gregorian)))
        let result = try? await webView.callAsyncJavaScript(Self.script, arguments: [
            "productId": productId, "today": day,
            // About 1 km is enough to find shops.
            "lat": (near.latitude * 100).rounded() / 100, "lng": (near.longitude * 100).rounded() / 100,
        ], in: nil, contentWorld: .defaultClient) as? String
        CartLog.add("stores: \(result.map { $0.hasPrefix("{") ? "ok" : $0 } ?? "nil")")
        guard let data = result?.data(using: .utf8), let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw failed }
        return answer
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // The first, blank-titled page moves on by itself.
        if webView.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false { isReady = true }
    }

    private static let script = """
    const base = '/' + location.pathname.split('/').slice(1, 3).join('/');
    const get = async path => {
      const r = await fetch(base + path, { headers: { accept: 'application/json' } });
      if (!r.ok) throw new Error('HTTP ' + r.status);
      return r.json();
    };
    try {
      const far = s => (s.latitude - lat) ** 2 + ((s.longitude - lng) * Math.cos(lat * Math.PI / 180)) ** 2;
      const near = (await get(`/stores-locator/search?lat=${lat}&lng=${lng}&isGlobalSearch=false&showOnlyPickup=false&isDonationOnly=false&ajax=true`))
        .filter(s => s.kind === 'Zara' && s.isShowable !== false && s.latitude != null)
        .sort((a, b) => far(a) - far(b)).slice(0, 15);
      if (!near.length) return JSON.stringify({ searched: 0, stores: [] });
      const stock = await get(`/store-product-availability?productId=${productId}&${near.map(s => 'physicalStoreIds=' + s.id).join('&')}&ajax=true`);
      const sizes = Object.fromEntries((stock.sizesAvailableAndLocationsByPhysicalStores ?? [])
        .map(a => [a.physicalStoreId, (a.sizesAvailability ?? []).filter(z => z.stock > 0).map(z => ({ name: String(z.size), stock: z.stock }))]));
      return JSON.stringify({ searched: near.length, stores: near.filter(s => sizes[s.id]?.length).map(s => {
        const open = (s.openingHours ?? []).find(h => h.date === today)?.openingHoursInterval?.[0];
        return { id: s.id, name: s.name ?? '', city: s.city ?? '', latitude: s.latitude, longitude: s.longitude,
          address: (s.addressLines?.[0] ?? '').replace(/\\s+/g, ' ').trim(),
          hours: open ? `${open.openTime}–${open.closeTime}` : null, sizes: sizes[s.id] };
      }) });
    } catch (e) { return String(e.message ?? e); }
    """
}

private struct ZaraStoreWebView: UIViewRepresentable {
    let page: ZaraStorePage
    func makeUIView(context: Context) -> WKWebView { page.webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

/// One location reading, asked for only when the user wants shops near them.
@MainActor
final class Locator: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<CLLocation, Error>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func current() async throws -> CLLocation {
        guard waiting == nil else { throw CancellationError() }
        return try await withCheckedThrowingContinuation { continuation in
            waiting = continuation
            if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() } else { proceed() }
        }
    }

    private func proceed() {
        guard waiting != nil else { return }
        switch manager.authorizationStatus {
        case .notDetermined: break
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        default: finish(.failure(PlaceError(message: "Konum izni kapalı. Semt yazarak arayabilirsin.")))
        }
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        waiting?.resume(with: result)
        waiting = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in proceed() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in finish(.success(last)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in finish(.failure(PlaceError(message: "Konum alınamadı. Semt yazarak arayabilirsin."))) }
    }
}
