import Foundation
import Security

/// Klucze opasek w pęku kluczy iPhone'a. Nie trafiają do raportu ani do kopii w innych urządzeniach.
enum BandKey {
    /// Do wersji 5.6 aplikacja znała jedną opaskę i jeden klucz.
    private static let first = "klucz"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "opaska", kSecAttrAccount as String: account]
    }

    static func load(_ band: String) -> [UInt8]? { read("\(first)-\(band)") }

    /// Klucz z poprzednich wersji przechodzi do pierwszej opaski, która go potrzebuje.
    static func adoptFirst(for band: String) {
        guard load(band) == nil, let old = read(first), save(old, for: band) else { return }
        SecItemDelete(query(first) as CFDictionary)
    }

    private static func read(_ account: String) -> [UInt8]? {
        var result: CFTypeRef?
        let search = query(account).merging([kSecReturnData as String: true]) { $1 }
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return data.count == 16 ? Array(data) : nil
    }

    static func save(_ key: [UInt8], for band: String) -> Bool {
        delete(band)
        let item = query("\(first)-\(band)").merging([
            kSecValueData as String: Data(key),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ band: String) { SecItemDelete(query("\(first)-\(band)") as CFDictionary) }
}
