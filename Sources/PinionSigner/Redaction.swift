import Foundation

/// Takes out of a text what's nobody else's business, so that it can be posted where everyone can read it.
public struct Redaction: Sendable {
    /// Things that are known to be private, and what to write instead.
    private let known: [(text: String, instead: String)]

    public init(_ known: [String: String] = [:]) {
        // The longest first, as they can be in each other.
        self.known = known.filter { $0.key.count > 2 }.map { ($0.key, $0.value) }.sorted { $0.text.count > $1.text.count }
    }

    private static let patterns = [
        ("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}", "<email>"),
        // How Apple tells devices apart, both the new way and the old.
        ("\\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}\\b", "<device>"), ("\\b[0-9A-Fa-f]{40}\\b", "<device>"),
        ("(?i)\\b(gh[opsu]_|github_pat_)[A-Za-z0-9_]{16,}", "<token>"),
        ("[A-Za-z0-9+/]{80,}={0,2}", "<data>"),
    ]

    public func callAsFunction(_ text: String) -> String {
        var text = text
        for (word, instead) in known { text = text.replacingOccurrences(of: word, with: instead, options: .caseInsensitive) }
        for (pattern, instead) in Self.patterns { text = text.replacingOccurrences(of: pattern, with: instead, options: .regularExpression) }
        return text
    }
}
