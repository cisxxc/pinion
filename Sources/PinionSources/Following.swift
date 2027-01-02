import Foundation

/// Which app of which source something in the library came from, and which version that was.
public struct Following: Codable, Sendable, Equatable {
    public var source: URL
    public var bundleID: String
    public var name: String
    /// As the source wrote it. For modified apps that's often not the version in the app itself.
    public var version: String
    public var build: String?
    public var date: Date?

    public init(_ app: SourceApp, _ version: SourceVersion, from source: URL) {
        self.init(app, version: version.version, build: version.build, date: version.date, from: source)
    }

    /// For an app that was imported from a file, where the source's own version isn't known.
    public init(_ app: SourceApp, version: String, build: String? = nil, date: Date? = nil, from source: URL) {
        self.source = source
        bundleID = app.bundleID
        name = app.name
        self.version = version
        self.build = build
        self.date = date
    }

    /// For a file that came from a link, which no source lists.
    public init(file: URL, name: String) {
        source = file
        bundleID = ""
        self.name = name
        version = ""
    }

    /// The same app, after its source has moved to another address.
    public func moved(to address: SourceAddress) -> Following {
        var result = self
        // Projects on GitHub don't give their apps identifiers, so those are made from the address.
        if case .gitHub(let owner, let repository, _) = address, bundleID.hasPrefix("github.com/"), case let parts = bundleID.split(separator: "/"), parts.count == 4 {
            result.bundleID = "github.com/\(owner)/\(repository)/\(parts[3])".lowercased()
            if name.lowercased() == parts[2] { result.name = repository }
        }
        result.source = address.url
        return result
    }

    /// Whether both get their updates from the same place, whichever version they're at.
    public func isSameListing(as other: Following) -> Bool { source == other.source && bundleID == other.bundleID && name == other.name }

    /// The same as the version's own `id`.
    public var versionID: String { SourceVersion.id(version, build, date) }

    public func find(in feed: SourceFeed) -> SourceApp? {
        let candidates = feed.apps.filter { $0.bundleID == bundleID }
        // Still the same app if it's been renamed, unless there are variants to mix it up with.
        return candidates.first { $0.name == name } ?? (candidates.count == 1 ? candidates[0] : nil)
    }

    /// The newer version, if there is one that runs on this device.
    public func update(in feed: SourceFeed, osVersion: String) -> SourceVersion? {
        guard let latest = find(in: feed)?.latest(for: osVersion) else { return nil }
        return isOlder(than: latest) ? latest : nil
    }

    func isOlder(than other: SourceVersion) -> Bool {
        switch VersionOrder.compare(version, other.version) {
        case .orderedAscending: return true
        case .orderedDescending: return false
        case .orderedSame: break
        }
        if let build, let theirs = other.build {
            let order = VersionOrder.compare(build, theirs)
            if order != .orderedSame { return order == .orderedAscending }
        }
        // Modified apps are often changed without a new version.
        if let date, let theirs = other.date { return theirs > date }
        return false
    }
}
