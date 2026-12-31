import Foundation

/// A link that opens Pinion, such as `pinion://install?url=https://example.com/App.ipa`.
public enum PinionLink: Sendable, Equatable {
    /// `pinion://source?url=…`
    case source(SourceAddress)
    /// `pinion://install?url=…`, for an IPA.
    case file(URL)
    /// `pinion://install?source=…&app=…`, for an app that a source lists, by its bundle ID or name.
    case app(SourceAddress, String)

    public static let scheme = "pinion"

    public init?(_ url: URL) {
        let text = url.absoluteString
        guard url.scheme?.lowercased() == Self.scheme, let start = text.range(of: "://") else { return nil }
        let rest = String(text[start.upperBound...])
        let action = String(rest.prefix { $0 != "?" && $0 != "/" }).lowercased()
        let items = URLComponents(string: text)?.queryItems ?? []
        func item(_ name: String) -> String? { items.first { $0.name == name }?.value }

        // People write addresses without encoding them, and then everything up to the end belongs to it.
        var address = item("url")
        if let place = rest.range(of: "url="), case let raw = String(rest[place.upperBound...]), raw.lowercased().hasPrefix("http"), raw.contains("://") {
            address = raw
        } else if address == nil, case let raw = rest.dropFirst(action.count + 1), raw.lowercased().hasPrefix("http") {
            address = raw.contains("://") ? String(raw) : raw.removingPercentEncoding
        }

        switch action {
        case "source":
            guard let source = address.flatMap(SourceAddress.init) else { return nil }
            self = .source(source)
        case "install":
            if let source = item("source").flatMap(SourceAddress.init), let app = item("app"), !app.isEmpty {
                self = .app(source, app)
            } else if let address, let source = SourceAddress(address) {
                // A project's page has its releases, and isn't an app itself.
                if case .feed = source, let file = URL(string: address) { self = .file(file) } else { self = .source(source) }
            } else {
                return nil
            }
        default:
            return nil
        }
    }

    /// The website it all comes from.
    public var host: String {
        switch self {
        case .source(let source), .app(let source, _): source.url.host() ?? ""
        case .file(let url): url.host() ?? ""
        }
    }
}
