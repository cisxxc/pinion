import Foundation

/// A link that opens Pinion, such as `pinion://install?url=https://example.com/App.ipa`. Links made for Feather work too.
public enum PinionLink: Sendable, Equatable {
    /// `pinion://source?url=…`
    case source(SourceAddress)
    /// `pinion://install?url=…`, for an IPA.
    case file(URL)
    /// `pinion://install?source=…&app=…`, for an app that a source lists, by its bundle ID or name.
    case app(SourceAddress, String)
    /// `feather://import-certificate?p12=…&mobileprovision=…&password=…`, each in Base64.
    case certificate(p12: Data, profile: Data, password: String)
    /// `feather://export-certificate`, from an app that wants to be sent the certificate and its password.
    case wantsCertificate

    public static let schemes = ["pinion", "feather"]

    public init?(_ url: URL) {
        let text = url.absoluteString
        guard let scheme = url.scheme?.lowercased(), Self.schemes.contains(scheme), let start = text.range(of: "://") else { return nil }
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
        case "share":
            guard let link = item("text").flatMap(PinionLink.init(shared:)) else { return nil }
            self = link
        case "import-certificate":
            func data(_ name: String) -> Data? {
                // Some websites encode it twice, and a plus can arrive as a space.
                guard let text = item(name) else { return nil }
                return Data(base64Encoded: (text.removingPercentEncoding ?? text).replacingOccurrences(of: " ", with: "+"), options: .ignoreUnknownCharacters)
            }
            guard let p12 = data("p12"), !p12.isEmpty, let profile = data("mobileprovision"), !profile.isEmpty else { return nil }
            self = .certificate(p12: p12, profile: profile, password: data("password").map { String(decoding: $0, as: UTF8.self) } ?? "")
        case "export-certificate":
            self = .wantsCertificate
        default:
            return nil
        }
    }

    /// What someone shared from another app: an address, or text with one in it.
    public init?(shared text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = "(?i)(https?|altstore|sidestore|pinion|feather)://[^\\s<>\"“”]+"
        guard let place = text.range(of: pattern, options: .regularExpression) else { return nil }
        var address = String(text[place])
        // The end of a sentence isn't part of it.
        while let last = address.last, ".,;:!?)]'".contains(last) { address.removeLast() }
        guard let url = URL(string: address) else { return nil }
        if let scheme = url.scheme?.lowercased(), Self.schemes.contains(scheme) {
            // Certificates only come from a link that was tapped.
            switch PinionLink(url) {
            case .certificate, .wantsCertificate, nil: return nil
            case let link?: self = link
            }
            return
        }
        guard let source = SourceAddress(address) else { return nil }
        let isApp = ["ipa", "tipa"].contains(url.pathExtension.lowercased())
        if case .feed = source, isApp { self = .file(url) } else { self = .source(source) }
    }

    /// The website it all comes from.
    public var host: String {
        switch self {
        case .source(let source), .app(let source, _): source.url.host() ?? ""
        case .file(let url): url.host() ?? ""
        case .certificate, .wantsCertificate: ""
        }
    }
}
