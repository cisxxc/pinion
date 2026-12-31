import Foundation
import Security

/// What the widget shows. Pinion leaves it in the keychain, as that's the one place its extension can always read too,
/// whatever profile they're signed with.
struct WidgetFacts: Codable, Equatable {
    /// Missing if there's no certificate yet.
    var certificate: String?
    var expires: Date?
    /// The names of apps with an update.
    var updates: [String]
    /// The names of apps that only have to be installed.
    var ready: [String]
    var red: Double
    var green: Double
    var blue: Double

    private static let query = [
        kSecClass: kSecClassGenericPassword, kSecAttrService: "Pinion.widget", kSecAttrAccount: "facts",
    ] as [CFString: Any]

    static func read() -> WidgetFacts? {
        var result: CFTypeRef?
        guard SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        // There's nothing secret in it, and the Lock Screen shows it.
        let values = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly] as [CFString: Any]
        if SecItemUpdate(Self.query as CFDictionary, values as CFDictionary) == errSecItemNotFound {
            SecItemAdd(Self.query.merging(values) { $1 } as CFDictionary, nil)
        }
    }
}
