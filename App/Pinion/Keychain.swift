import Foundation
import PinionSigner
import Security

/// Secrets stay on this device and can only be read while it's unlocked.
enum Keychain {
    enum Item: String { case certificate, password, profile, authority }

    static func read(_ item: Item) -> Data? {
        var result: CFTypeRef?
        var query = query(item)
        query[kSecReturnData] = true
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func write(_ data: Data, _ item: Item) throws {
        let values = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as [CFString: Any]
        var status = SecItemUpdate(query(item) as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(item).merging(values) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw SigningError("Couldn't save the \(item.rawValue): \(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)")")
        }
    }

    private static func query(_ item: Item) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "Pinion", kSecAttrAccount: item.rawValue]
    }
}
