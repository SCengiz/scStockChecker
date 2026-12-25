import Foundation
import Security
import WebKit

/// The user's own Zara sign-in, typed by them in Settings. It lives only in this iPhone's
/// Keychain (never synced, never sent to our server, never logged) and is only ever
/// typed into Zara's sign-in page.
enum ZaraAccount {
    struct Credentials { let email: String; let password: String }

    private static let service = "zara-account"
    private static let blockedKey = "zaraPasswordRefused"
    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service]
    }

    static func load() -> Credentials? {
        var q = query
        q[kSecReturnAttributes] = true
        q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let item = out as? [CFString: Any],
              let email = item[kSecAttrAccount] as? String,
              let data = item[kSecValueData] as? Data,
              let password = String(data: data, encoding: .utf8) else { return nil }
        return Credentials(email: email, password: password)
    }

    /// The saved address only; the password is never shown again.
    static var email: String? {
        var q = query
        q[kSecReturnAttributes] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return (out as? [CFString: Any])?[kSecAttrAccount] as? String
    }

    static func save(email: String, password: String) -> Bool {
        delete()
        var q = query
        q[kSecAttrAccount] = email
        q[kSecValueData] = Data(password.utf8)
        q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
        isBlocked = false
        // The address belongs to that account.
        UserDefaults.standard.removeObject(forKey: addressIdKey)
        UserDefaults.standard.removeObject(forKey: addressLabelKey)
    }

    /// Set when a password is submitted and cleared once signed in: a wrong password is
    /// tried once, not on every notification, so Zara does not lock the account.
    static var isBlocked: Bool {
        get { UserDefaults.standard.bool(forKey: blockedKey) }
        set { UserDefaults.standard.set(newValue, forKey: blockedKey) }
    }

    /// What Zara's page last showed: signed in or not, and when.
    static let signedInKey = "zaraSignedIn"
    static let checkedAtKey = "zaraCheckedAt"
    /// "Ödemeye kadar ilerle": off until the user turns it on, as it accepts Zara's purchase terms.
    static let checkoutKey = "zaraGoesToCheckout"
    /// Also presses "Onayla" on Zara's sales contract: off until the user turns it on.
    static let contractKey = "zaraAcceptsContract"
    static var acceptsContract: Bool { UserDefaults.standard.bool(forKey: contractKey) }
    /// The Zara address the checkout uses; empty leaves Zara's own choice.
    static let addressIdKey = "zaraAddressId"
    static let addressLabelKey = "zaraAddressLabel"
    static var addressId: String { UserDefaults.standard.string(forKey: addressIdKey) ?? "" }
    static let logon = URL(string: "https://www.zara.com/tr/tr/logon")!
    /// Shows whether the session is still open; /logon would ask to sign in all over again.
    static let sessionPage = URL(string: "https://www.zara.com/tr/tr/shop/cart")!
    static var goesToCheckout: Bool { UserDefaults.standard.bool(forKey: checkoutKey) }
    static func note(signedIn: Bool) {
        UserDefaults.standard.set(signedIn, forKey: signedInKey)
        UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: checkedAtKey)
        if signedIn { isBlocked = false }
    }

    /// Signs out by clearing Zara's data from the app's web view; the saved account stays.
    @MainActor static func signOut() async {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let zara = await store.dataRecords(ofTypes: types).filter { $0.displayName.hasSuffix("zara.com") }
        await store.removeData(ofTypes: types, for: zara)
        note(signedIn: false)
    }

    static var canSignIn: Bool { email != nil && !isBlocked }
}
