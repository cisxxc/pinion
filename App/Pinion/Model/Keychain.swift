import Foundation
import PinionSigner
import Security

/// Secrets stay on this device and can only be read while it's unlocked.
struct Keychain: Sendable {
    let service: String

    static let general = Keychain(service: "Pinion")
    static let certificates = Keychain(service: "Pinion.certificates")

    func read(_ account: String) -> Data? {
        if case .found(let data) = look(for: account) { data } else { nil }
    }

    enum Finding {
        case found(Data), missing
        /// It may well be there, but not while the device is locked.
        case unreadable
    }

    func look(for account: String) -> Finding {
        var result: CFTypeRef?
        var query = query(account)
        query[kSecReturnData] = true
        switch SecItemCopyMatching(query as CFDictionary, &result) {
        case errSecSuccess: return (result as? Data).map(Finding.found) ?? .unreadable
        case errSecItemNotFound: return .missing
        default: return .unreadable
        }
    }

    func accounts() -> [String] {
        var result: CFTypeRef?
        let query = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service,
            kSecMatchLimit: kSecMatchLimitAll, kSecReturnAttributes: true,
        ] as [CFString: Any]
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return [] }
        return (result as? [[CFString: Any]] ?? []).compactMap { $0[kSecAttrAccount] as? String }
    }

    func write(_ data: Data, _ account: String) throws {
        let values = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as [CFString: Any]
        var status = SecItemUpdate(query(account) as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(account).merging(values) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw SigningError(String(localized: "Couldn’t save to the keychain: \(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)")"))
        }
    }

    func delete(_ account: String) { SecItemDelete(query(account) as CFDictionary) }

    private func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }
}
