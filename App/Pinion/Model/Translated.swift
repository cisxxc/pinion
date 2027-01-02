import Foundation

/// Finds a translation for text that the signing code made up, which only speaks English. Text it doesn't know stays as it is.
func translated(_ text: String) -> String {
    // The packages write plain apostrophes, and the app doesn't.
    lookUp(text).replacingOccurrences(of: "'", with: "’")
}

private func lookUp(_ text: String) -> String {
    let missing = "\u{0}"
    func find(_ key: String) -> String? {
        let found = Bundle.main.localizedString(forKey: key, value: missing, table: nil)
        return found == missing ? nil : found
    }
    if let found = find(text) { return found }
    for template in templates {
        // `%@` stands for a name or a number, which goes into the translation as it is.
        let pattern = "^" + NSRegularExpression.escapedPattern(for: template).replacingOccurrences(of: "%@", with: "(.+)") + "$"
        guard
            let match = try? NSRegularExpression(pattern: pattern).firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
            let format = find(template)
        else { continue }
        let parts = (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
        let known = parts.map { $0.components(separatedBy: ", ").map { find($0) ?? $0 }.joined(separator: ", ") }
        return String(format: format, arguments: known)
    }
    return text
}

private let templates = [
    "This unpacks to %@, which is a lot. Open it in the library to go on.",
    "Unpacking this takes %@, and only %@ is free. Free up some space first.",
    "%@ doesn't have a readable Info.plist.",
    "%@ is still encrypted by the App Store, so it can't be signed.",
    "%@ has a name in it that isn't safe to use.",
    "%@ has no room to load a mod.",
    "%@ isn't made for iPhone or iPad.",
    "%@ isn't a mod. Choose a .dylib, .deb or .zip file.",
    "%@ only works in Apple's own apps on a jailbroken phone. Look for a version made for arm64.",
    "This app was made for iOS %@ or later, so it may close when it needs something that’s missing.",
    "This app needs iOS %@ or later. This device has %@. You can try it anyway under More Options.",
    "The app will stop opening in %@ days, when the certificate expires.",
    "The profile is made for %@. The app should open, but choosing files in it may not work.",
    "The profile doesn't allow %@, so those won't work.",
]

extension Error {
    /// What went wrong, in the person's own language if there's a translation.
    var said: String { translated(localizedDescription) }
}
