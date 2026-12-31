import Foundation
import PinionSigner
import Security
import Synchronization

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
            var new = query(account).merging(values) { $1 }
            if let group = Self.group { new[kSecAttrAccessGroup] = group }
            status = SecItemAdd(new as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw SigningError(String(localized: "Couldn’t save to the keychain: \(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)")"))
        }
    }

    func delete(_ account: String) { SecItemDelete(query(account) as CFDictionary) }

    // MARK: The group

    /// Items are kept for a group, and an app only sees the ones that its signature names. If nobody says which, it's the first one in
    /// there, and that depends on the tool that signed the app: some put `TEAM.*` there, and Pinion its exact name. So after an update
    /// that was signed by another tool, everything would seem to be gone. The app's own identifier always counts as a group,
    /// whoever signed it, so that's where everything goes.
    private static var group: String? {
        if let known = found.withLock({ $0 }) { return known }
        guard let profile = OwnSignature.profile, let bundleID = Bundle.main.bundleIdentifier else { return nil }
        let prefix = (profile.entitlements["application-identifier"] as? String)?.split(separator: ".").first.map(String.init) ?? profile.teamID
        let group = "\(prefix).\(bundleID)"
        // Whether it really works is only clear once it's been tried.
        let probe = [kSecClass: kSecClassGenericPassword, kSecAttrService: "Pinion.probe", kSecAttrAccount: "probe", kSecAttrAccessGroup: group] as [CFString: Any]
        SecItemDelete(probe as CFDictionary)
        let status = SecItemAdd(probe.merging([kSecValueData: Data([1]), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 } as CFDictionary, nil)
        SecItemDelete(probe as CFDictionary)
        guard status == errSecSuccess else { return nil }
        found.withLock { $0 = group }
        return group
    }
    private static let found = Mutex<String?>(nil)

    /// Moves everything to where any later version finds it. The device has to be unlocked for this.
    /// - Returns: How many there were to move.
    @discardableResult
    static func gather() -> Int {
        guard let group else { return 0 }
        var count = 0
        for keychain in [general, certificates] {
            let all = [kSecClass: kSecClassGenericPassword, kSecAttrService: keychain.service, kSecMatchLimit: kSecMatchLimitAll, kSecReturnAttributes: true] as [CFString: Any]
            var result: CFTypeRef?
            guard SecItemCopyMatching(all as CFDictionary, &result) == errSecSuccess, let items = result as? [[CFString: Any]] else { continue }
            for item in items {
                guard let account = item[kSecAttrAccount] as? String, let old = item[kSecAttrAccessGroup] as? String, old != group else { continue }
                var from = keychain.query(account), to = keychain.query(account)
                (from[kSecAttrAccessGroup], to[kSecAttrAccessGroup]) = (old, group)
                var data: CFTypeRef?
                guard SecItemCopyMatching(from.merging([kSecReturnData: true]) { $1 } as CFDictionary, &data) == errSecSuccess, let data = data as? Data else { continue }
                let values = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as [CFString: Any]
                var status = SecItemAdd(to.merging(values) { $1 } as CFDictionary, nil)
                if status == errSecDuplicateItem {
                    // There's one from before as well. The newer of the two counts.
                    var other: CFTypeRef?
                    SecItemCopyMatching(to.merging([kSecReturnAttributes: true]) { $1 } as CFDictionary, &other)
                    let theirs = (other as? [CFString: Any])?[kSecAttrModificationDate] as? Date ?? .distantPast
                    status = theirs >= item[kSecAttrModificationDate] as? Date ?? .distantPast ? errSecSuccess : SecItemUpdate(to as CFDictionary, values as CFDictionary)
                }
                // Other apps that the same tool signed can see the old ones, so they shouldn't stay.
                if status == errSecSuccess {
                    SecItemDelete(from as CFDictionary)
                    count += 1
                }
            }
        }
        return count
    }

    private func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }
}
