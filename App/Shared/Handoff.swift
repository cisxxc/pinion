import Foundation
import Security

/// What was shared to Pinion from another app, on its way there. It waits in the keychain for the same reason as the widget's facts,
/// in case iOS doesn't let the share sheet open Pinion.
struct Handoff: Codable {
    let text: String
    var date = Date.now

    /// The link that opens Pinion with it.
    var link: URL? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return text.addingPercentEncoding(withAllowedCharacters: allowed).flatMap { URL(string: "pinion://share?text=\($0)") }
    }

    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "Pinion.shared", kSecAttrAccount: "handoff"]
    }

    /// - Returns: Whether Pinion will find it there.
    @discardableResult
    func save() -> Bool {
        guard let data = try? JSONEncoder().encode(self) else { return false }
        Self.clear()
        let values = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as [CFString: Any]
        return SecItemAdd(Self.query.merging(values) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    /// Only once, and not if it's from so long ago that nobody expects it.
    static func take() -> Handoff? {
        var result: CFTypeRef?
        guard SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        clear()
        return (try? JSONDecoder().decode(Self.self, from: data)).flatMap { $0.date.timeIntervalSinceNow > -86400 ? $0 : nil }
    }

    static func clear() { SecItemDelete(query as CFDictionary) }
}
