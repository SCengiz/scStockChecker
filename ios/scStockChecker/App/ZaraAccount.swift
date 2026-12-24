import Foundation
import Security

/// The user's own Zara sign-in, typed by them in Settings. It lives only in this iPhone's
/// Keychain (never synced, never sent to our server, never logged) and is only ever
/// typed into Zara's sign-in page.
enum ZaraAccount {
    struct Credentials { let email: String; let password: String }

    private static let service = "zara-account"
    private static let blockedKey = "zaraAutoSignInBlocked"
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
    }

    /// Set when a password is submitted and cleared once signed in: a wrong password is
    /// tried once, not on every notification, so Zara does not lock the account.
    static var isBlocked: Bool {
        get { UserDefaults.standard.bool(forKey: blockedKey) }
        set { UserDefaults.standard.set(newValue, forKey: blockedKey) }
    }

    static var canSignIn: Bool { email != nil && !isBlocked }
}
