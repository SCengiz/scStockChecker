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
    /// The user signs in on the page themself.
    var isManual = false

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
    enum Status: Equatable { case browsing, preparing, signingIn, signInNeeded, signedIn, adding(String), added(String), guest(String), checkingOut, paying, stopped(String) }

    let request: CartRequest
    var status: Status = .browsing
    var isLoading = true
    /// Zara's card form is on screen.
    var isPaymentPage = false
    var cardNote: String?
    /// The size is in the cart, only the way to the payment stopped.
    var canContinue = false
    /// The Zara app took over; the page can close.
    var isDone = false
    @ObservationIgnored weak var webView: WKWebView?
    /// What the next shop page is for. The size is added at most once per notification.
    private enum Step { case start, signIn, add, guestSignIn, idle }
    @ObservationIgnored private var step = Step.start
    @ObservationIgnored private var isAutoSigningIn = false
    @ObservationIgnored private var hasRetried = false
    @ObservationIgnored private var hasRestartedSignIn = false
    @ObservationIgnored private var hasPreparedCard = false

    init(_ request: CartRequest) {
        self.request = request
        status = request.sizes.count == 1 ? .preparing : ZaraAccount.canSignIn && !request.isManual ? .signingIn : .browsing
    }

    /// Zara's pages stay behind the progress screen until the user is needed.
    var isCovered: Bool {
        switch status {
        case .preparing, .signingIn, .adding, .added, .signedIn, .checkingOut: true
        case .browsing, .signInNeeded, .guest, .paying, .stopped: false
        }
    }

    func showPage() { if isCovered, status != .signedIn { status = .browsing } }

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

    private var size: String? { request.sizes.count == 1 ? request.sizes[0] : nil }

    func pageLoaded() {
        let url = webView?.url
        isPaymentPage = url?.host() == "payments.zara.com"
        // The payment page's address belongs to one order; it is not written down.
        CartLog.add("page: \(webView?.title ?? "nil") | \(url?.host() ?? "")\(isPaymentPage ? "" : url?.path ?? "")")
        if isPaymentPage, status == .paying || status == .checkingOut {
            status = .paying
            isLoading = false
            Task { await prepareCard() }
            return
        }
        // A signed-in time that ran out: Zara stops on this empty page instead of asking again.
        if url?.path.hasSuffix("/error/invalid-session") == true {
            Task { await restartSignIn() }
            return
        }
        if isSignInPage {
            isLoading = false
            if step == .start || (step == .idle && size == nil) { step = .signIn }
            if !request.isManual { Task { await autoSignIn() } }
            return
        }
        // Zara first serves a short page with a blank title that moves on by itself, and
        // /logon only leads to the sign-in page.
        guard webView?.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
              url?.lastPathComponent != "logon" else { return }
        isLoading = false
        Task { await shopPageLoaded() }
    }

    private func shopPageLoaded() async {
        switch step {
        case .start:
            step = .idle
            guard let size else {
                // Opened from Settings while still signed in: Zara goes straight to the account.
                switch await signInState() {
                case "signed-in": status = .signedIn
                case "guest":
                    if ZaraAccount.canSignIn, !request.isManual {
                        step = .signIn
                        status = .signingIn
                        signIn()
                    } else {
                        status = .browsing
                    }
                default: step = .start // Still on the way; the next page decides.
                }
                return
            }
            // Signed out with a saved account: sign in first, so the size goes to its cart.
            if ZaraAccount.canSignIn, await signInState() == "guest" {
                step = .signIn
                status = .signingIn
                signIn()
            } else {
                await add(size)
            }
        case .signIn:
            let state = await signInState()
            guard state == "signed-in" else {
                if state == "guest", step == .signIn { status = .signInNeeded }
                return
            }
            guard step == .signIn else { return }
            if size == nil {
                step = .idle
                status = .signedIn
            } else {
                step = .add
                status = .preparing
                webView?.load(URLRequest(url: request.url))
            }
        case .add:
            step = .idle
            if let size { await add(size) }
        case .guestSignIn:
            // After the user signs in here, the cart is the account's own: hand over to the app.
            guard case .guest(let size) = status, await signInState() == "signed-in", step == .guestSignIn else { return }
            step = .idle
            status = .added(size)
            await openCartInZaraApp()
        case .idle:
            break
        }
    }

    func signIn() {
        guard let logon = cartURL?.deletingLastPathComponent().deletingLastPathComponent().appending(path: "logon") else { return }
        webView?.load(URLRequest(url: logon))
        // Stopped on the way to the sign-in page, whatever the reason: start over once.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard let self, status == .signingIn, step == .signIn, !isSignInPage, webView?.url?.host() == "www.zara.com" else { return }
            await restartSignIn()
        }
    }

    /// Forgets Zara's old session (the saved account stays) and signs in afresh, once.
    private func restartSignIn() async {
        // Already added: signing in again would add it twice.
        guard step != .idle || size == nil else { return }
        guard !hasRestartedSignIn else {
            status = .signInNeeded
            return
        }
        hasRestartedSignIn = true
        CartLog.add("sign-in: old session cleared, starting over")
        step = .signIn
        status = .signingIn
        await ZaraAccount.signOut()
        signIn()
    }

    private func signInState() async -> String {
        let state = try? await webView?.callAsyncJavaScript("""
        for (let i = 0; i < 25 && !document.querySelector('a[href*="/shop/cart"]'); i++) await new Promise(r => setTimeout(r, 200));
        return /logon|signup/.test(location.pathname) || !document.querySelector('a[href*="/shop/cart"]') ? 'unknown'
          : document.querySelector('a[href$="/logon"]') ? 'guest' : 'signed-in';
        """, arguments: [:], in: nil, contentWorld: .defaultClient) as? String
        CartLog.add("sign-in: \(state ?? "nil") | \(webView?.url?.path ?? "")")
        if state == "signed-in" || state == "guest" { ZaraAccount.note(signedIn: state == "signed-in") }
        return state ?? "unknown"
    }

    /// The password is typed here and nowhere else.
    private var isSignInPage: Bool {
        webView?.url?.scheme == "https" && webView?.url?.host() == "account.zara.com"
    }

    /// Fills Zara's form (address, "Şifre ile giriş yapın" instead of a code, password), each at most once. A code or a
    /// robot check is left to the user, and a refused password is not tried again.
    private func autoSignIn() async {
        guard !isAutoSigningIn, ZaraAccount.canSignIn, let account = ZaraAccount.load() else {
            if !isAutoSigningIn, step == .signIn { status = .signInNeeded }
            return
        }
        isAutoSigningIn = true
        defer { isAutoSigningIn = false }
        if step == .signIn { status = .signingIn }
        var sent: Set<String> = []
        var triedPasswordPage = false
        var waits = 0
        for _ in 0..<50 {
            guard isSignInPage, let webView else { return }
            // A refused password stays on its own page. Past it Zara sometimes stops half way
            // although the session is open: go on to the shop and look there.
            if sent.contains("password"), webView.url?.path.hasSuffix("/init-authorize") == true {
                waits += 1
                if waits == 8 {
                    CartLog.add("auto sign-in: stopped after the password, going on to the shop")
                    ZaraAccount.isBlocked = false
                    webView.load(URLRequest(url: ZaraAccount.sessionPage))
                    return
                }
                try? await Task.sleep(for: .milliseconds(500))
                continue
            }
            let field = await fill(webView, "", nil)
            // Sending only the address makes Zara email a code; its password page asks for both at once.
            if field == "email", !triedPasswordPage, let url = webView.url,
               var page = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                triedPasswordPage = true
                page.path = "/login/password"
                if let url = page.url { webView.load(URLRequest(url: url)) }
                CartLog.add("auto sign-in: password page")
                try? await Task.sleep(for: .seconds(1))
                continue
            }
            if let field, !sent.contains(field) {
                sent.insert(field)
                if field == "password" { ZaraAccount.isBlocked = true }
                let done = await fill(webView, field, account)
                CartLog.add("auto sign-in: \(field) \(done == nil ? "page changed" : "sent")")
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        guard isSignInPage else { return }
        // Field kinds only, never what is in them.
        let seen = try? await webView?.callAsyncJavaScript("""
        return location.pathname + ' ' + [...document.querySelectorAll('input')].filter(e => e.getClientRects().length)
          .map(e => `${e.type}/${e.name}/${e.autocomplete}`).join(', ')
          + ' | ' + [...document.querySelectorAll('button, a, [role="link"]')].filter(e => e.getClientRects().length)
          .map(e => e.innerText.trim().slice(0, 40)).filter(t => t && !t.includes('@')).slice(0, 12).join(' ; ');
        """, arguments: [:], in: nil, contentWorld: .defaultClient) as? String
        CartLog.add("auto sign-in: stopped, steps sent: \(sent.sorted()) | \(seen ?? "")")
        if step == .signIn { status = .signInNeeded }
    }

    /// With no account: which field the form asks for now. With one: types it and submits.
    private func fill(_ webView: WKWebView, _ field: String, _ account: ZaraAccount.Credentials?) async -> String? {
        (try? await webView.callAsyncJavaScript(Self.signInScript, arguments: [
            "field": field, "email": account?.email ?? "",
            "password": field == "password" ? account?.password ?? "" : "",
        ], in: nil, contentWorld: .defaultClient)) as? String
    }

    private static let signInScript = """
    if (location.origin !== 'https://account.zara.com') return null;
    const shown = q => [...document.querySelectorAll(q)].filter(e => e.getClientRects().length && !e.disabled);
    const passwords = shown('input[type="password"]');
    // Zara asks for an emailed code first; the page itself offers the password instead.
    const method = passwords.length || /register/.test(location.pathname) ? null
      : shown('a, button, [role="link"], [role="button"]').find(e => e.getAttribute('aria-label') === 'Parola ile giriş yap'
        || /^(şifre|parola)(yle|n[iı]z)? ?(ile)? giriş/i.test(e.textContent.trim().toLocaleLowerCase('tr'))
        || /^(log|sign) ?in with (a |your )?password/i.test(e.textContent.trim()));
    if (method) {
      if (field === 'method') method.click();
      return 'method';
    }
    const emails = shown('input[type="email"], input[name="identity"]').filter(e => !e.readOnly);
    const others = shown('input[type="text"], input[type="tel"], input:not([type])').filter(e => !emails.includes(e));
    // Any other field means a sign-up form or a code: the user's to fill.
    if (others.length || passwords.length > 1 || passwords[0]?.autocomplete === 'new-password') return null;
    const now = passwords.length ? 'password' : emails.length === 1 ? 'email' : null;
    if (!field || now !== field) return now;
    const button = (field === 'password' ? passwords[0] : emails[0]).form?.querySelector('button[type="submit"]');
    if (!button) return null;
    const type = (input, value) => {
      input.focus();
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, value);
      input.dispatchEvent(new Event('input', { bubbles: true }));
      input.dispatchEvent(new Event('change', { bubbles: true }));
    };
    // Some layouts ask for both on one page.
    if (emails.length === 1) type(emails[0], email);
    if (field === 'password') type(passwords[0], password);
    await new Promise(r => setTimeout(r, 400));
    button.click();
    return field;
    """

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
            if ZaraAccount.goesToCheckout, let color = colorId {
                await checkOut(color: color, size: size)
            } else {
                status = .added(size)
                await openCartInZaraApp()
            }
        case "added-guest":
            // A signed-out cart exists only in this page; the Zara app would show an empty one.
            // Signing in moves it to the account's cart.
            status = .guest(size)
            step = .guestSignIn
            signIn()
        case "not-added" where !hasRetried:
            // Zara's own count says nothing went in: one more try on a fresh page.
            hasRetried = true
            step = .add
            webView.load(URLRequest(url: request.url))
        case _ where ZaraAccount.goesToCheckout:
            status = .stopped(result == "sold-out" ? "\(size) beden tükenmiş." : "\(size) beden sepete eklenemedi. Bedeni bu sayfadan seçebilirsin.")
        default:
            // Not tried again: the product opens in the Zara app and the user picks the size.
            _ = await UIApplication.shared.open(request.url)
            isDone = true
        }
    }

    /// The payment page came up: the saved card is written; without one the
    /// empty card form is opened. Once per order, the button is there for another try.
    private func prepareCard() async {
        guard !hasPreparedCard else { return }
        hasPreparedCard = true
        if UserDefaults.standard.bool(forKey: CardVault.savedKey) {
            await fillCard()
        } else if isOnPaymentPage {
            CartLog.add("card: none saved")
            _ = try? await webView?.callAsyncJavaScript(Self.cardScript, arguments: ["number": "", "expiry": "", "holder": "", "cvv": ""],
                                                        in: nil, contentWorld: .defaultClient)
        }
    }

    /// Writes the saved card into Zara's payment page, with the security code
    /// only if it was saved. "Ödemeyi onayla" is always left to the user. Nothing is written on any other address.
    func fillCard() async {
        cardNote = nil
        do {
            guard isOnPaymentPage, let webView else {
                CartLog.add("card: not on the payment page")
                return
            }
            let card = try CardVault.open()
            let result = (try? await webView.callAsyncJavaScript(Self.cardScript, arguments: [
                "number": card.number, "expiry": card.expiry, "holder": card.holder, "cvv": card.cvv ?? "",
            ], in: nil, contentWorld: .defaultClient)) as? String
            CartLog.add("card: \(result ?? "page changed")")
            cardNote = result == "filled" ? (card.cvv == nil ? "Kart yazıldı. CVV'yi gir, tutarı kontrol et." : "Kart yazıldı. Tutarı kontrol et; siparişi sen \"Ödemeyi onayla\"ya basınca verirsin.") : "Kart yazılamadı. \"Kredi/Banka kartı\"nı seçip tekrar dene ya da elle gir."
        } catch {
            CartLog.add("card: could not be opened")
            cardNote = error.localizedDescription
        }
    }

    private var isOnPaymentPage: Bool {
        webView?.url?.scheme == "https" && webView?.url?.host() == "payments.zara.com"
    }

    private static let cardScript = """
    if (location.origin !== 'https://payments.zara.com' || window.top !== window) return 'wrong-page';
    const wait = ms => new Promise(r => setTimeout(r, ms));
    const field = n => [...document.querySelectorAll(`input[name="${n}"]`)].find(e => e.getClientRects().length && !e.disabled);
    const option = () => document.querySelector('[data-qa-id="payment-method-item__option__credit_cards"], [data-qa-action="payment-method-item__option__credit_cards"]');
    for (let i = 0; i < 40 && !field('CARD_PAN') && !option(); i++) await wait(200);
    if (!field('CARD_PAN')) {
      option()?.click();
      for (let i = 0; i < 20 && !field('CARD_PAN'); i++) await wait(200);
      await wait(300);
    }
    if (!number) return 'form';
    const values = { CARD_PAN: number, CARD_MONTH: expiry, CARD_HOLDER: holder, ...(cvv ? { CARD_CVV: cvv } : {}) };
    if (Object.keys(values).some(n => !field(n))) return 'no-form';
    for (const [name, value] of Object.entries(values)) {
      const input = field(name);
      input.focus();
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, value);
      input.dispatchEvent(new Event('input', { bubbles: true }));
      input.dispatchEvent(new Event('change', { bubbles: true }));
      input.blur();
      await wait(150);
    }
    if (!cvv) field('CARD_CVV')?.focus();
    const only = s => s.replace(/\\D/g, '');
    return only(field('CARD_PAN')?.value ?? '') === only(number) && only(field('CARD_MONTH')?.value ?? '') === only(expiry) ? 'filled' : 'not-kept';
    """

    private var colorId: String? {
        URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v1" }?.value
    }

    /// The addresses in the signed-in Zara account, asked from Zara's own page. Nil when it did not answer.
    func savedAddresses() async -> [ZaraAddress]? {
        let json = (try? await webView?.callAsyncJavaScript("""
        const store = location.pathname.split('/').slice(1, 3).join('/');
        const r = await fetch(`/${store}/user/address?ajax=true`);
        if (!r.ok) return null;
        const list = (await r.json()).addresses;
        if (!Array.isArray(list)) return null;
        const text = (...parts) => parts.filter(Boolean).join(' ').replace(/\\s+/g, ' ').trim();
        return JSON.stringify(list.filter(a => !a.isIncomplete).map(a => ({
          id: String(a.id), name: text(a.firstName, a.lastName), line: text(...(a.addressLines ?? [])),
          place: [a.district, a.city].filter(Boolean).join(', '), isPrimary: !!a.isPrimary })));
        """, arguments: [:], in: nil, contentWorld: .defaultClient)) as? String
        let found = json.flatMap { try? JSONDecoder().decode([ZaraAddress].self, from: Data($0.utf8)) }
        CartLog.add("addresses: \(found.map { "\($0.count)" } ?? "not read")")
        return found
    }

    /// Opted in ("Ödemeye kadar ilerle"): from the cart to Zara's sales contract, with only
    /// this item, sent to the address chosen in Settings. The contract is the user's own tap
    /// unless they turned that on too; the payment always is.
    /// Anything unexpected stops here, on the page where it happened, and says why.
    private func checkOut(color: String, size: String) async {
        status = .checkingOut
        openCart()
        var lastPath = ""
        var cartVisits = 0
        var reason = ""
        let end = Date.now.addingTimeInterval(50)
        while Date.now < end {
            try? await Task.sleep(for: .milliseconds(400))
            // The user took over or closed the page.
            guard status == .checkingOut, let webView else { return }
            // Zara moves between these steps without loading a new page.
            guard let url = webView.url else { continue }
            // Zara asked to sign in again; afterwards it returns to the cart.
            guard url.host() == "www.zara.com" else { lastPath = ""; continue }
            guard url.path != lastPath else { continue }
            let stage = url.path.hasSuffix("/shop/cart") ? "cart"
                : url.path.hasSuffix("/shipping/method-selection") ? "delivery"
                : url.path.hasSuffix("/order/summary") ? "summary" : nil
            guard let stage else { continue }
            if stage == "cart" { cartVisits += 1 }
            guard cartVisits <= 2 else { break }
            let result = (try? await webView.callAsyncJavaScript(
                Self.checkoutScript, arguments: ["stage": stage, "color": color, "size": size, "addressId": ZaraAccount.addressId,
                                                     "undoExtra": !canContinue],
                in: nil, contentWorld: .defaultClient)) as? String
            CartLog.add("checkout: \(stage) \(result ?? "page changed")")
            guard status == .checkingOut else { return }
            // Nil: the page was still being replaced; look again.
            guard let result else { continue }
            if result == "contract" {
                if ZaraAccount.acceptsContract {
                    let pressed = (try? await webView.callAsyncJavaScript(Self.contractScript, arguments: [:], in: nil, contentWorld: .defaultClient)) as? Bool
                    CartLog.add("checkout: contract \(pressed == true ? "accepted, as set by the user" : "left to the user")")
                    // Covered until the card form is there; if it does not come, the user sees why.
                    if pressed == true {
                        for _ in 0..<40 where status == .checkingOut { try? await Task.sleep(for: .milliseconds(400)) }
                        guard status == .checkingOut else { return }
                    }
                }
                status = .paying
                return
            }
            guard result == "next" else { reason = result; break }
            lastPath = url.path
        }
        guard status == .checkingOut else { return }
        CartLog.add("checkout: stopped at \(lastPath) \(reason)")
        canContinue = true
        let text = switch reason {
        case "more-than-one": "Sepetinde bu üründen birden fazla var. Adedi 1'e indir, sonra \"Devam et\"e bas."
        case "address-not-found", "address-not-changed", "no-saved-address": "Teslimat adresi seçilemedi. Ayarlar › Teslimat adresi'ni kontrol et."
        case "payment-already-chosen": "Zara'da ödeme yöntemi zaten seçili. Buradan kendin devam et."
        default: "Ödemeye ilerlenemedi. \"Devam et\" ile tekrar dene ya da bu sayfadan kendin ilerle."
        }
        status = .stopped(text)
    }

    /// The size is already in the cart: goes on to the payment without adding it again.
    func continueCheckOut() async {
        guard case .stopped = status, let size, let color = colorId else { return }
        await checkOut(color: color, size: size)
    }

    /// Only for users who turned it on, and only on the shop's own summary page.
    private static let contractScript = """
    if (location.origin !== 'https://www.zara.com' || !location.pathname.endsWith('/order/summary')) return false;
    const b = document.querySelector('[data-qa-id="TurkeyLegalAdvice-Checkout-Button"], [data-qa-action="TurkeyLegalAdvice-Checkout-Button"]');
    if (!b || b.disabled || !/^onayla$/i.test(b.textContent.trim())) return false;
    // Pressed after this script has answered, as the page is replaced.
    setTimeout(() => b.click(), 50);
    return true;
    """

    /// One checkout step. Presses only "Devam et"; never the contract's or the payment's button.
    private static let checkoutScript = """
    const wait = ms => new Promise(r => setTimeout(r, ms));
    const until = async (fn, ms) => {
      for (const end = Date.now() + ms; Date.now() < end; await wait(200)) { const v = fn(); if (v) return v; }
      return null;
    };
    const next = () => {
      const b = document.querySelector('button[data-qa-id="shop-continue"]:not([disabled])');
      return b && /^devam et/i.test(b.textContent.trim()) ? b : null;
    };
    // Pressed after this script has answered, as the page may be replaced.
    const go = () => { const b = next(); if (!b) return 'no-continue'; setTimeout(() => b.click(), 50); return 'next'; };

    if (stage === 'cart') {
      const norm = s => s.toLocaleLowerCase('tr').replace(/\\s+/g, ' ').trim();
      const short = s => norm(s).replace(/\\s*\\(.*\\)$/, '');
      // On phones the checkbox sits next to the details, not inside them.
      const rows = () => [...document.querySelectorAll('input[type="checkbox"][name^="shop-cart-item-checkbox"]')]
        .map(box => ({ box, e: box.closest('.shop-cart-item') })).filter(r => r.e).map(({ box, e }) => ({
        box,
        color: new URL(e.querySelector('a[href*="v1="]')?.href ?? location.href).searchParams.get('v1'),
        size: e.querySelector('.shop-cart-item-details-base__size')?.textContent ?? '',
        quantity: Number(e.querySelector('input[role="spinbutton"]')?.value),
      }));
      if (!await until(() => rows().length && next(), 12000)) return 'cart-not-ready';
      await wait(800);
      const mine = () => {
        const same = rows().filter(r => r.color === color);
        const exact = same.filter(r => norm(r.size) === norm(size));
        return exact.length ? exact : same.filter(r => short(r.size) === short(size));
      };
      if (mine().length !== 1) return 'item-not-found';
      // One was there already and this order added another: takes its own one back out.
      if (mine()[0].quantity === 2 && undoExtra) {
        const less = mine()[0].box.closest('.shop-cart-item').querySelector('.zds-quantity-selector [aria-label^="Bir birim çıkart"]');
        less?.click();
        if (less) await until(() => mine()[0]?.quantity === 1 && next(), 6000);
      }
      if (mine()[0]?.quantity !== 1) return 'more-than-one';
      // Everything else stays in the cart, only not in this order.
      for (let i = 0; i < 40; i++) {
        const name = mine()[0]?.box.name;
        const wrong = rows().find(r => r.box.checked !== (r.box.name === name));
        if (!wrong) break;
        wrong.box.click();
        await wait(700);
      }
      await wait(800);
      const chosen = rows().filter(r => r.box.checked);
      if (chosen.length !== 1 || chosen[0].box.name !== mine()[0]?.box.name) return 'not-only-item';
      return go();
    }

    if (stage === 'delivery') {
      // Home delivery, to the address chosen in the app or else the one Zara preselects.
      if (addressId) {
        const plain = s => (s ?? '').toLocaleLowerCase('tr').replace(/[^\\p{L}\\p{N}]/gu, '');
        const store = location.pathname.split('/').slice(1, 3).join('/');
        const list = (await fetch(`/${store}/user/address?ajax=true`).then(r => r.json()).catch(() => null))?.addresses ?? [];
        const wanted = list.find(a => String(a.id) === addressId);
        const key = plain((wanted?.addressLines ?? []).join(''));
        if (!key) return 'address-not-found';
        const open = () => document.querySelector('[data-qa-action="delivery-cell-open-address-drawer"]');
        if (!await until(() => open()?.innerText.trim().length > 25, 12000)) return 'no-saved-address';
        const shown = () => plain(open()?.innerText).includes(key);
        if (!shown()) {
          open().click();
          const cells = await until(() => {
            const all = [...document.querySelectorAll('[role="dialog"] button[data-qa-id="address-list-secondary-action"]')];
            return all.length ? all : null;
          }, 6000) ?? [];
          const mine = cells.filter(c => plain(c.querySelector('[data-qa-qualifier="address-addresslines"]')?.textContent) === key);
          if (mine.length !== 1) return 'address-not-found';
          mine[0].click();
          if (!await until(shown, 10000)) return 'address-not-changed';
          // The delivery options are asked again for the new address.
          await wait(1500);
        }
      }
      const ready = await until(() => {
        const methods = [...document.querySelectorAll('input[name="shipping-method"]')];
        return document.querySelector('input[name="delivery-group-selection"][value="home"]:checked')
          && (!methods.length || methods.some(e => e.checked))
          && document.querySelector('[data-qa-action="delivery-cell-open-address-drawer"]')?.innerText.trim().length > 25
          && next();
      }, 10000);
      return ready ? go() : 'no-saved-address';
    }

    if (!await until(() => document.querySelector('.order-summary-shipping') && next(), 10000)) return 'summary-not-ready';
    await wait(600);
    // With a payment method already chosen, "Devam et" could be the order itself.
    if (document.querySelector('[class*="order-summary-payment-method"]')) return 'payment-already-chosen';
    if (document.querySelectorAll('.delivery-carousel__items img').length !== 1) return 'not-only-item';
    next().click();
    return await until(() => document.querySelector('[data-qa-id="TurkeyLegalAdvice-Checkout-Button"], [data-qa-action="TurkeyLegalAdvice-Checkout-Button"]')
      ?.getClientRects().length, 10000) ? 'contract' : 'no-contract';
    """

    /// Presses the page's own "Ekle" and the size, then waits for the cart count to go up.
    private static let addScript = """
    const wait = ms => new Promise(r => setTimeout(r, ms));
    const until = async (fn, ms) => {
      for (const end = Date.now() + ms; Date.now() < end; await wait(200)) { const v = fn(); if (v) return v; }
      return null;
    };
    // The header offers "GİRİŞ YAP" only while signed out.
    const done = ok => ok === null ? 'unknown' : !ok ? 'not-added' : document.querySelector('a[href$="/logon"]') ? 'added-guest' : 'added';
    // Asks the shop itself: the number in the header can lag behind.
    const count = async () => {
      try {
        const store = location.pathname.split('/').slice(1, 3).join('/');
        return (await (await fetch(`/${store}/cart/count?ajax=true`)).json()).totalCount ?? -1;
      } catch { return -1; }
    };
    const more = async before => {
      let last = -1;
      for (let i = 0; i < 8; i++) { await wait(1000); last = await count(); if (before >= 0 && last > before) return true; }
      return before >= 0 && last === before ? false : null;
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
    @AppStorage(CardVault.savedKey) private var hasCard = false
    @State private var addsCard = false
    @Environment(\.scenePhase) private var scenePhase

    init(request: CartRequest) { _model = State(initialValue: CartModel(request)) }

    var body: some View {
        NavigationStack {
            StoreWebView(model: model)
                .ignoresSafeArea(edges: .bottom)
                .safeAreaInset(edge: .top, spacing: 0) { banner }
                .overlay { if model.isLoading, !model.isCovered { ProgressView().controlSize(.large) } }
                .overlay { if model.isCovered { cover } }
                .animation(.default, value: model.isCovered)
                // The filled card is not in the app switcher's picture of the screen.
                .overlay { if model.isPaymentPage, scenePhase != .active { Color(.systemBackground).ignoresSafeArea() } }
                .overlay { if model.status == .signedIn { signedIn } }
                .sensoryFeedback(.success, trigger: model.status) { _, new in new == .signedIn }
                // Saved from here: written into the waiting payment page straight away.
                .sheet(isPresented: $addsCard, onDismiss: { if hasCard { Task { await model.fillCard() } } }) { CardForm(isChange: false) }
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

    private var cover: some View {
        VStack(spacing: 18) {
            if case .added(let size) = model.status {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 64)).foregroundStyle(Palette.inStock)
                Text("\(size) beden sepete eklendi").font(.title3.bold())
                Text("Zara uygulaması açılıyor…").font(.subheadline).foregroundStyle(.secondary)
            } else if model.status != .signedIn {
                ProgressView().controlSize(.large)
                Text(coverTitle).font(.title3.bold()).multilineTextAlignment(.center)
                Button("Zara sayfasını göster") { model.showPage() }
                    .font(.footnote).padding(.top, 12)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .task {
            // Never leave the user behind a spinner.
            try? await Task.sleep(for: .seconds(100))
            if !Task.isCancelled { model.showPage() }
        }
    }

    private var coverTitle: String {
        switch model.status {
        case .signingIn: "Zara hesabına giriş yapılıyor…"
        case .adding(let size): "\(size) beden sepete ekleniyor…"
        case .checkingOut: "Sepete eklendi, ödemeye ilerleniyor…"
        default: "Zara açılıyor…"
        }
    }

    /// Signing in from Settings is done: say so, then close.
    private var signedIn: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 64)).foregroundStyle(Palette.inStock)
            Text("Giriş yapıldı").font(.title2.bold())
            Text("Zara hesabın bağlı. Seçtiğin beden gelince doğrudan sepetine eklenecek.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(maxWidth: 300)
        .background(.regularMaterial, in: .rect(cornerRadius: 24))
        .task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { dismiss() }
        }
    }

    @ViewBuilder private var banner: some View {
        switch model.status {
        case .signInNeeded: note("Otomatik giriş tamamlanamadı. Buradan giriş yap; gerisi kendiliğinden devam eder.", "person.crop.circle.badge.exclamationmark", Palette.warning)
        case .guest(let size):
            VStack(spacing: 0) {
                note("\(size) beden eklendi. Zara uygulamasındaki sepetine geçmesi için aynı hesapla burada bir kez giriş yap.", "person.crop.circle.badge.exclamationmark", Palette.warning)
                HStack {
                    Button("Giriş yap") { model.signIn() }.mainButton()
                    Button("Zara'da sepeti aç") { Task { await model.openCartInZaraApp() } }.buttonStyle(.bordered)
                }
                .controlSize(.small)
                .frame(maxWidth: .infinity).padding(.bottom, 10).background(.bar)
            }
        case .paying:
            VStack(spacing: 0) {
                note(model.isPaymentPage
                     ? model.cardNote ?? (hasCard ? "" : "Kayıtlı kartın yok. Kart ekle'ye bas, bir kez kaydet; bundan sonra kendiliğinden yazılır. ") + "Tutarı kontrol et, kartını gir. Siparişi sen \"Ödemeyi onayla\"ya basınca verirsin."
                     : "Ürünü, adresi ve tutarı kontrol et. Kabul ediyorsan sözleşmeyi onayla.", "creditcard", .primary)
                if model.isPaymentPage {
                    HStack {
                        if hasCard {
                            Button(model.cardNote == nil ? "Kartımı doldur" : "Tekrar doldur", systemImage: "creditcard") { Task { await model.fillCard() } }
                                .mainButton()
                        } else {
                            Button("Kart ekle", systemImage: "creditcard") { addsCard = true }.mainButton()
                        }
                        Button("Safari'de aç", systemImage: "safari") {
                            if let url = model.webView?.url { openURL(url) }
                        }
                        .buttonStyle(.bordered)
                    }
                    .controlSize(.small)
                    .frame(maxWidth: .infinity).padding(.bottom, 10).background(.bar)
                }
            }
        case .stopped(let reason):
            VStack(spacing: 0) {
                note(reason, "exclamationmark.triangle", Palette.warning)
                HStack {
                    if model.canContinue {
                        Button("Devam et") { Task { await model.continueCheckOut() } }.mainButton()
                    }
                    Button("Zara uygulamasında aç") { openURL(model.canContinue ? model.cartURL ?? model.request.url : model.request.url) }
                        .buttonStyle(.bordered)
                }
                .controlSize(.small)
                .frame(maxWidth: .infinity).padding(.bottom, 10).background(.bar)
            }
        default: EmptyView()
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

struct StoreWebView: UIViewRepresentable {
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
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            failed(error)
        }

        private func failed(_ error: Error) {
            // One page giving way to the next is not a failure.
            guard (error as NSError).code != NSURLErrorCancelled, (error as NSError).code != 102 else { return }
            model.isLoading = false
            model.showPage()
        }

        /// Links meant for a new tab open in the same page.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.targetFrame == nil { webView.load(action.request) }
            return nil
        }
    }
}
