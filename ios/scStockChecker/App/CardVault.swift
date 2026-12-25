import Foundation
import LocalAuthentication
import Security

/// The user's card for Zara's payment page. It lives only in this iPhone's Keychain:
/// readable only while the phone is unlocked, never synced, backed up, logged or sent to
/// our server. The user chose to have no Face ID question before it is used.
/// The security code (CVV) is optional: only there when the user chose to save it too.
enum CardVault {
    struct Card: Codable { let number: String; let expiry: String; let holder: String; var cvv: String? }

    enum Failure: LocalizedError {
        case notSaved, unreadable
        var errorDescription: String? {
            switch self {
            case .notSaved: "Kart kaydedilemedi. iPhone'unda ekran kilidi şifresi olmalı."
            case .unreadable: "Kart açılamadı. Ayarlar › Kartım'dan yeniden kaydet."
            }
        }
    }

    /// Only whether a card is saved; nothing about the card itself is kept outside the Keychain.
    static let savedKey = "zaraCardSaved"
    /// Unset for a card saved while Face ID was still asked: opened with it once, then saved anew.
    private static let withoutFaceIDKey = "zaraCardWithoutFaceID"
    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "zara-card", kSecAttrAccount: "card"]
    }

    static func save(_ card: Card) throws {
        let data = try JSONEncoder().encode(card)
        delete()
        var q = query
        q[kSecAttrAccessible] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        q[kSecValueData] = data
        guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw Failure.notSaved }
        UserDefaults.standard.set(true, forKey: savedKey)
        UserDefaults.standard.set(true, forKey: withoutFaceIDKey)
    }

    /// Nil when the user cancels the one Face ID question an older card still asks.
    static func open() async throws -> Card? {
        let context = LAContext()
        context.localizedReason = "Kartını Zara'nın ödeme sayfasına yazmak için"
        context.localizedFallbackTitle = ""
        var q = query
        q[kSecReturnData] = true
        q[kSecUseAuthenticationContext] = context
        let request = q as CFDictionary
        // The Keychain waits for the face, so not on the main thread.
        let card: Card? = try await Task.detached {
            var out: CFTypeRef?
            switch SecItemCopyMatching(request, &out) {
            case errSecSuccess:
                guard let data = out as? Data, let card = try? JSONDecoder().decode(Card.self, from: data) else { throw Failure.unreadable }
                return card
            case errSecUserCanceled: return nil
            default: throw Failure.unreadable
            }
        }.value
        if let card, !UserDefaults.standard.bool(forKey: withoutFaceIDKey) { try? save(card) }
        return card
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
        UserDefaults.standard.set(false, forKey: savedKey)
    }

    /// The check digit every card number ends with; catches typing mistakes.
    static func isValid(number: String) -> Bool {
        let digits = number.compactMap(\.wholeNumberValue)
        guard digits.count == number.count, (13...19).contains(digits.count) else { return false }
        let sum = digits.reversed().enumerated().reduce(0) { total, d in
            let v = d.offset % 2 == 1 ? d.element * 2 : d.element
            return total + (v > 9 ? v - 9 : v)
        }
        return sum % 10 == 0
    }

    static func isValid(cvv: String) -> Bool {
        (3...4).contains(cvv.count) && cvv.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// "MM/YY", this month or later.
    static func isValid(expiry: String, now: Date = .now) -> Bool {
        let parts = expiry.split(separator: "/")
        guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
              let month = Int(parts[0]), let year = Int(parts[1]), (1...12).contains(month) else { return false }
        let today = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: now)
        return (2000 + year, month) >= (today.year ?? 0, today.month ?? 0)
    }
}
