import Foundation
import Security

/// Klucz opaski w pęku kluczy iPhone'a. Nie trafia do raportu ani do kopii w innych urządzeniach.
enum BandKey {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "opaska",
        kSecAttrAccount as String: "klucz"
    ]

    static func load() -> [UInt8]? {
        var result: CFTypeRef?
        let search = query.merging([kSecReturnData as String: true]) { $1 }
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return data.count == 16 ? Array(data) : nil
    }

    static func save(_ key: [UInt8]) -> Bool {
        delete()
        let item = query.merging([
            kSecValueData as String: Data(key),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}
