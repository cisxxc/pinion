import Foundation

public struct SourceError: LocalizedError, Sendable {
    let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// What a source lists.
public struct SourceFeed: Codable, Sendable, Equatable {
    public var name: String
    public var subtitle: String?
    public var iconURL: URL?
    public var apps: [SourceApp]
}

public struct SourceApp: Codable, Sendable, Hashable, Identifiable {
    /// Made up from the repository's name for GitHub releases, which don't say.
    public var bundleID: String
    public var name: String
    public var developer: String?
    public var subtitle: String?
    public var about: String?
    public var iconURL: URL?
    public var screenshots: [URL]
    /// The newest first, and never empty.
    public var versions: [SourceVersion]

    /// Sources often list several variants of one app under the same bundle ID, so that isn't enough.
    public var id: String { "\(bundleID)|\(name)" }

    /// The newest version that runs on this device.
    public func latest(for osVersion: String) -> SourceVersion? { versions.first { $0.runs(on: osVersion) } }
}

public struct SourceVersion: Codable, Sendable, Hashable, Identifiable {
    public var version: String
    public var build: String?
    public var date: Date?
    public var notes: String?
    public var downloadURL: URL
    public var size: Int64?
    public var minimumOS: String?
    public var maximumOS: String?
    /// How the developer writes it, if that isn't the same, such as `1.0 beta 2`.
    public var marketing: String?

    public var shown: String { marketing ?? version }

    /// Several builds can have the same version, as betas do.
    private func order(_ version: String, _ build: String) -> ComparisonResult {
        let order = VersionOrder.compare(self.version, version)
        return order == .orderedSame ? self.build.map { VersionOrder.compare($0, build) } ?? .orderedSame : order
    }
    public func isNewer(than version: String, build: String) -> Bool { order(version, build) == .orderedDescending }
    public func isOlder(than version: String, build: String) -> Bool { order(version, build) == .orderedAscending }

    public var id: String { Self.id(version, build, date) }

    static func id(_ version: String, _ build: String?, _ date: Date?) -> String {
        [version, build ?? "", date.map { "\(Int($0.timeIntervalSince1970))" } ?? ""].joined(separator: "|")
    }

    public func runs(on osVersion: String) -> Bool {
        if let minimumOS, VersionOrder.isNewer(minimumOS, than: osVersion) { return false }
        if let maximumOS, VersionOrder.isNewer(osVersion, than: maximumOS) { return false }
        return true
    }
}

// MARK: - Reading

extension SourceFeed {
    /// Reads the format that AltStore came up with. Most sources stray from it somewhere, so anything that
    /// can't be understood is left out, instead of turning down the whole source.
    public init(altStore data: Data, from url: URL) throws {
        guard let source = Json(data) else { throw SourceError("There's no source at this address.") }
        let listed = source["apps"].list
        guard !listed.isEmpty else { throw SourceError("This source doesn't list any apps.") }

        var apps: [SourceApp] = []
        var places: [String: Int] = [:]
        for app in listed.compactMap(SourceApp.init) {
            // Some list each version of an app separately.
            if let place = places[app.id] {
                let known = Set(apps[place].versions.map(\.downloadURL))
                apps[place].versions += app.versions.filter { !known.contains($0.downloadURL) }
                if apps[place].versions.allSatisfy({ $0.date != nil }) {
                    apps[place].versions.sort { $0.date! > $1.date! }
                }
            } else {
                places[app.id] = apps.count
                apps.append(app)
            }
        }
        guard !apps.isEmpty else {
            let isMarketplace = listed.contains { $0["marketplaceID"].text != nil }
            throw SourceError(isMarketplace ? "This source is for AltStore PAL, whose apps can't be signed." : "None of the apps in this source can be downloaded.")
        }
        self.init(
            name: source["name"].text ?? url.host() ?? "Source", subtitle: source["subtitle"].text ?? source["description"].text,
            iconURL: source["iconURL"].url ?? apps[0].iconURL, apps: apps
        )
    }
}

extension SourceApp {
    fileprivate init?(_ app: Json) {
        guard let bundleID = app["bundleIdentifier"].text ?? app["bundleID"].text, app["marketplaceID"].text == nil else { return nil }
        var versions = app["versions"].list.compactMap(SourceVersion.init)
        // The older format has a single version, written into the app itself.
        if versions.isEmpty, let version = SourceVersion(app) { versions = [version] }
        guard !versions.isEmpty else { return nil }
        // `screenshots` can be a list, or a list for each kind of device, of addresses or objects.
        let shown = app["screenshots"]
        let screenshots = [shown.list, shown["iphone"].list, app["screenshotURLs"].list].first { !$0.isEmpty } ?? []
        self.init(
            bundleID: bundleID, name: app["name"].text ?? bundleID, developer: app["developerName"].text,
            subtitle: app["subtitle"].text, about: app["localizedDescription"].text ?? app["description"].text,
            iconURL: app["iconURL"].url, screenshots: screenshots.compactMap { $0.url ?? $0["imageURL"].url }, versions: versions
        )
    }
}

extension SourceVersion {
    fileprivate init?(_ version: Json) {
        guard let number = version["version"].text, let url = version["downloadURL"].url else { return nil }
        self.init(
            version: number, build: version["buildVersion"].text, date: version["date"].date ?? version["versionDate"].date,
            notes: (version["versionDescription"].text ?? (version["developerName"].text == nil ? version["localizedDescription"].text : nil)).flatMap(ReleaseNotes.plain),
            downloadURL: url, size: version["size"].number.map { Int64($0) }.flatMap { $0 > 0 ? $0 : nil },
            minimumOS: version["minOSVersion"].text, maximumOS: version["maxOSVersion"].text, marketing: version["marketingVersion"].text
        )
    }
}

/// JSON that gives nothing for whatever is missing or of the wrong kind.
struct Json {
    private let value: Any?

    init?(_ data: Data) {
        #if canImport(Darwin)
        let options: JSONSerialization.ReadingOptions = [.fragmentsAllowed, .json5Allowed]
        #else
        let options: JSONSerialization.ReadingOptions = [.fragmentsAllowed]
        #endif
        let data = data.starts(with: [0xef, 0xbb, 0xbf]) ? data.dropFirst(3) : data
        guard let value = try? JSONSerialization.jsonObject(with: Data(data), options: options) else { return nil }
        self.value = value
    }

    private init(_ value: Any?) { self.value = value }

    subscript(key: String) -> Json { Json((value as? [String: Any])?[key]) }
    var list: [Json] { (value as? [Any] ?? []).map { Json($0) } }
    var isTrue: Bool { value as? Bool ?? false }

    /// Never empty. Numbers count, as versions are sometimes written as one.
    var text: String? {
        let text = (value as? String) ?? (value as? NSNumber)?.stringValue
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    var number: Double? {
        let number = (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init)
        return number.flatMap { $0.isFinite && abs($0) < 1e15 ? $0 : nil }
    }

    var url: URL? {
        guard let text = value as? String, let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return ["http", "https"].contains(url.scheme?.lowercased()) && url.host() != nil ? url : nil
    }

    var date: Date? {
        guard let text = value as? String else { return number.map { Date(timeIntervalSince1970: $0) } }
        return Self.date(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func date(_ text: String) -> Date? {
        for fraction in [false, true] {
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: fraction).parse(text) { return date }
        }
        for format in ["yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd", "EEE, dd MMM yyyy HH:mm:ss zzz"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}
