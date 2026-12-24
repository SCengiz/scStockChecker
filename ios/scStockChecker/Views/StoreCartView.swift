import SwiftUI
import WebKit

/// A restock opened from its notification: Zara's own site inside the app, with
/// the user's own sign-in (kept by the web view between launches).
struct CartRequest: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    /// Sizes that came in. Exactly one is added to the cart; otherwise the user picks.
    var sizes: [String] = []

    /// Only Zara for now; other brands keep opening in their own site or app.
    static func supports(_ url: URL) -> Bool {
        url.host() == "www.zara.com" || url.host() == "zara.com"
    }
}

@MainActor
@Observable
final class CartModel {
    enum Status: Equatable { case browsing, adding(String), added(String), pickSize, failed(String) }

    let request: CartRequest
    var status: Status = .browsing
    var isLoading = true
    @ObservationIgnored weak var webView: WKWebView?
    /// The size is added at most once per notification, never again on a reload.
    @ObservationIgnored private var started = false

    init(_ request: CartRequest) { self.request = request }

    var cartURL: URL? {
        // https://www.zara.com/tr/tr/... -> https://www.zara.com/tr/tr/shop/cart
        let store = request.url.pathComponents.dropFirst().prefix(2)
        guard store.count == 2 else { return nil }
        return URL(string: "https://www.zara.com/\(store.joined(separator: "/"))/shop/cart")
    }

    func openCart() {
        guard let cartURL else { return }
        webView?.load(URLRequest(url: cartURL))
    }

    func pageLoaded() {
        // Zara first serves a short untitled page that moves on to the product by itself.
        guard webView?.title?.isEmpty == false else { return }
        isLoading = false
        guard !started else { return }
        started = true
        if request.sizes.count == 1 {
            Task { await add(request.sizes[0]) }
        } else if request.sizes.count > 1 {
            status = .pickSize
        }
    }

    private func add(_ size: String) async {
        guard let webView else { return }
        status = .adding(size)
        var result: String?
        do {
            result = try await webView.callAsyncJavaScript(
                Self.addScript, arguments: ["size": size], in: nil, contentWorld: .defaultClient
            ) as? String
        } catch {
            result = "error: \((error as NSError).userInfo)"
        }
        #if DEBUG
        print("CART result:", result ?? "nil", "|", webView.url?.absoluteString ?? "", "|", webView.title ?? "")
        #endif
        if result == "added" {
            status = .added(size)
            openCart()
            #if DEBUG
            try? await Task.sleep(for: .seconds(8))
            let cart = try? await webView.evaluateJavaScript("document.body.innerText.slice(0, 500).replace(/\\s+/g, ' ')")
            print("CART page:", webView.url?.path ?? "", cart ?? "nil")
            #endif
        } else {
            // Never retried: the product page stays open and the user picks the size.
            status = .failed(size)
        }
    }

    /// Presses the page's own "Ekle" and the size, then waits for the cart count to go up.
    private static let addScript = """
    const wait = ms => new Promise(r => setTimeout(r, ms));
    const until = async (fn, ms) => {
      for (const end = Date.now() + ms; Date.now() < end; await wait(200)) { const v = fn(); if (v) return v; }
      return null;
    };
    const count = () => Math.max(0, ...[...document.querySelectorAll('a[href*="/shop/cart"]')]
      .map(a => parseInt(a.innerText.trim(), 10) || 0));
    const norm = s => s.toLocaleLowerCase('tr').replace(/\\s+/g, ' ').trim();
    const short = s => norm(s).replace(/\\s*\\(.*\\)$/, '');

    const add = await until(() => document.querySelector(
      'button[data-qa-action="open-size-selector"], button[data-qa-action="direct-add-to-cart"]'), 12000);
    if (!add) return 'no-add-button';
    await wait(800);
    const before = count();
    add.click();
    // One-size products (bags) go to the cart without a size list.
    if (add.dataset.qaAction === 'direct-add-to-cart') return await until(() => count() > before, 8000) ? 'added' : 'not-added';
    const rows = await until(() => {
      const found = [...document.querySelectorAll('button.size-selector-sizes-size__button')];
      return found.length ? found : null;
    }, 6000);
    if (!rows) return 'no-sizes';
    const label = b => b.querySelector('[data-qa-qualifier="size-selector-sizes-size-label"]')?.innerText ?? '';
    let hits = rows.filter(b => norm(label(b)) === norm(size));
    if (!hits.length) hits = rows.filter(b => short(label(b)) === short(size));
    if (hits.length !== 1) return 'size-not-found';
    if (!/in-stock|low-on-stock/.test(hits[0].dataset.qaAction ?? '')) return 'sold-out';
    hits[0].click();
    return await until(() => count() > before, 8000) ? 'added' : 'not-added';
    """
}

struct StoreCartView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var model: CartModel

    init(request: CartRequest) { _model = State(initialValue: CartModel(request)) }

    var body: some View {
        NavigationStack {
            StoreWebView(model: model)
                .ignoresSafeArea(edges: .bottom)
                .safeAreaInset(edge: .top, spacing: 0) { banner }
                .overlay { if model.isLoading { ProgressView().controlSize(.large) } }
                .navigationTitle("Zara")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Kapat") { dismiss() } }
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button("Zara uygulamasında aç", systemImage: "arrow.up.forward.app") { openURL(model.request.url) }
                        Button("Sepet", systemImage: "bag") { model.openCart() }
                    }
                }
        }
    }

    @ViewBuilder private var banner: some View {
        switch model.status {
        case .browsing: EmptyView()
        case .adding(let size): note("\(size) beden sepete ekleniyor…", "hourglass", .secondary)
        case .added(let size): note("\(size) beden sepete eklendi", "checkmark.circle.fill", Palette.inStock)
        case .pickSize: note("Stokta: \(model.request.sizes.joined(separator: ", ")). Bedenini seç.", "hand.tap.fill", Palette.inStock)
        case .failed(let size): note("\(size) beden otomatik eklenemedi. Sayfadan kendin ekleyebilirsin.", "exclamationmark.triangle.fill", Palette.warning)
        }
    }

    private func note(_ text: String, _ icon: String, _ color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10).padding(.horizontal, 16)
            .background(.bar)
    }
}

private struct StoreWebView: UIViewRepresentable {
    let model: CartModel

    func makeCoordinator() -> Coordinator { Coordinator(model) }

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        model.webView = view
        view.load(URLRequest(url: model.request.url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let model: CartModel
        init(_ model: CartModel) { self.model = model }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { model.pageLoaded() }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { model.isLoading = false }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            model.isLoading = false
        }

        /// Links meant for a new tab open in the same page.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.targetFrame == nil { webView.load(action.request) }
            return nil
        }
    }
}
