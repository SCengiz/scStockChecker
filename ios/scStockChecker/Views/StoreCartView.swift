import SwiftUI
import WebKit

/// A one-size restock opened from its notification. Zara's own site, inside the app and
/// with the user's own sign-in (kept by the web view), puts the size in the account's
/// cart; then the Zara app opens on that cart.
struct CartRequest: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    /// The size to add; empty just shows the page (signing in).
    var sizes: [String] = []

    /// Only Zara for now; other brands keep opening in their own site or app.
    static func supports(_ url: URL) -> Bool {
        url.host() == "www.zara.com" || url.host() == "zara.com"
    }
}

/// Steps of the last cart attempts, kept on this iPhone only (Library/Caches/cart.log).
enum CartLog {
    static func add(_ text: String) {
        #if DEBUG
        let file = URL.cachesDirectory.appending(path: "cart.log")
        let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        try? (String(old.suffix(8000)) + "\(Date.now.formatted(.iso8601)) \(text)\n").write(to: file, atomically: true, encoding: .utf8)
        print("CART \(text)")
        #endif
    }
}

@MainActor
@Observable
final class CartModel {
    enum Status: Equatable { case browsing, adding(String), added(String), guest(String) }

    let request: CartRequest
    var status: Status = .browsing
    var isLoading = true
    /// The Zara app took over; the page can close.
    var isDone = false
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
        CartLog.add("page: \(webView?.title ?? "nil") | \(webView?.url?.path ?? "")")
        // Zara first serves a short untitled page that moves on to the product by itself.
        guard webView?.title?.isEmpty == false else { return }
        isLoading = false
        if case .guest(let size) = status { Task { await finishIfSignedIn(size) } }
        guard !started else { return }
        started = true
        if request.sizes.count == 1 { Task { await add(request.sizes[0]) } }
    }

    func signIn() {
        guard let logon = cartURL?.deletingLastPathComponent().deletingLastPathComponent().appending(path: "logon") else { return }
        webView?.load(URLRequest(url: logon))
    }

    /// After the user signs in here, the cart is the account's own: hand over to the app.
    private func finishIfSignedIn(_ size: String) async {
        let state = try? await webView?.evaluateJavaScript("""
        /logon|signup|identity|oauth/.test(location.pathname) || !document.querySelector('a[href*="/shop/cart"]') ? 'signing-in'
          : document.querySelector('a[href$="/logon"]') ? 'guest' : 'signed-in'
        """) as? String
        CartLog.add("sign-in: \(state ?? "nil") | \(webView?.url?.path ?? "")")
        guard state == "signed-in", case .guest = status else { return }
        status = .added(size)
        await openCartInZaraApp()
    }

    /// Zara's app takes /shop/cart links; without the app the cart stays in this page.
    func openCartInZaraApp() async {
        if let cartURL, await UIApplication.shared.open(cartURL, options: [.universalLinksOnly: true]) {
            isDone = true
        } else {
            openCart()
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
        CartLog.add("result: \(result ?? "nil") | \(size) | \(webView.url?.absoluteString ?? "") | \(webView.title ?? "")")
        switch result {
        case "added":
            status = .added(size)
            await openCartInZaraApp()
        case "added-guest":
            // A signed-out cart exists only in this page; the Zara app would show an empty one.
            // Signing in moves it to the account's cart.
            status = .guest(size)
            signIn()
        default:
            // Never retried: the product opens in the Zara app and the user picks the size.
            _ = await UIApplication.shared.open(request.url)
            isDone = true
        }
    }

    /// Presses the page's own "Ekle" and the size, then waits for the cart count to go up.
    private static let addScript = """
    const wait = ms => new Promise(r => setTimeout(r, ms));
    const until = async (fn, ms) => {
      for (const end = Date.now() + ms; Date.now() < end; await wait(200)) { const v = fn(); if (v) return v; }
      return null;
    };
    // The header offers "GİRİŞ YAP" only while signed out.
    const done = ok => !ok ? 'not-added' : document.querySelector('a[href$="/logon"]') ? 'added-guest' : 'added';
    // Asks the shop itself: the number in the header can lag behind.
    const count = async () => {
      try {
        const store = location.pathname.split('/').slice(1, 3).join('/');
        return (await (await fetch(`/${store}/cart/count?ajax=true`)).json()).totalCount ?? -1;
      } catch { return -1; }
    };
    const more = async before => {
      for (let i = 0; i < 8; i++) { await wait(1000); if (await count() > before) return true; }
      return false;
    };
    const norm = s => s.toLocaleLowerCase('tr').replace(/\\s+/g, ' ').trim();
    const short = s => norm(s).replace(/\\s*\\(.*\\)$/, '');

    const add = await until(() => document.querySelector(
      'button[data-qa-action="open-size-selector"], button[data-qa-action="direct-add-to-cart"]'), 12000);
    if (!add) return 'no-add-button';
    await wait(800);
    const before = await count();
    add.click();
    // One-size products (bags) go to the cart without a size list.
    if (add.dataset.qaAction === 'direct-add-to-cart') return done(await more(before));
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
    return done(await more(before));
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
                .onChange(of: model.isDone) { _, done in if done { dismiss() } }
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
        case .guest(let size):
            VStack(spacing: 0) {
                note("\(size) beden eklendi. Zara uygulamasındaki sepetine geçmesi için aynı hesapla burada bir kez giriş yap.", "person.crop.circle.badge.exclamationmark", Palette.warning)
                HStack {
                    Button("Giriş yap") { model.signIn() }.buttonStyle(.borderedProminent)
                    Button("Zara'da sepeti aç") { Task { await model.openCartInZaraApp() } }.buttonStyle(.bordered)
                }
                .controlSize(.small)
                .frame(maxWidth: .infinity).padding(.bottom, 10).background(.bar)
            }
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
