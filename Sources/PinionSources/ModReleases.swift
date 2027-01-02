import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A mod that a GitHub project has in its releases.
public struct ModFile: Sendable, Equatable, Identifiable {
    /// Its name without the version, so that it can be found again in later releases.
    public let name: String
    public let file: String
    public let version: String
    public let date: Date?
    public let notes: String?
    public let url: URL
    public let size: Int64?

    public var id: String { name }
    /// Tells one version from another, and from the same one with a changed file.
    public var key: String { "\(version)|\(date.map { "\(Int($0.timeIntervalSince1970))" } ?? "")" }

    /// The newest of each kind of file, from the first few releases.
    public static func read(_ data: Data) -> [ModFile] {
        let all = (Json(data)?.list ?? []).filter { !$0["draft"].isTrue }
        let finished = all.filter { !$0["prerelease"].isTrue }
        var found: [ModFile] = []
        for release in finished.isEmpty ? all : finished {
            guard let tag = release["tag_name"].text else { continue }
            for asset in release["assets"].list {
                guard let file = asset["name"].text, let url = asset["browser_download_url"].url,
                      ["dylib", "deb", "zip"].contains((file as NSString).pathExtension.lowercased()) else { continue }
                let name = plain(file, tag)
                guard !found.contains(where: { $0.name == name }) else { continue }
                found.append(ModFile(
                    name: name, file: file, version: tag.range(of: "^[vV](?=[0-9])", options: .regularExpression).map { String(tag[$0.upperBound...]) } ?? tag,
                    date: asset["updated_at"].date ?? release["published_at"].date, notes: release["body"].text.flatMap(ReleaseNotes.plain), url: url, size: asset["size"].number.map { Int64($0) }
                ))
            }
        }
        return found
    }

    /// Keeps what tells variants apart, such as `iphoneos-arm64`, which comes after the version.
    static func plain(_ file: String, _ tag: String) -> String {
        let kind = (file as NSString).pathExtension.lowercased()
        var name = (file as NSString).deletingPathExtension
        name = name.replacingOccurrences(of: "[-_. ]*v?[0-9]+(\\.[0-9]+)+(-[0-9]+)?([+~][0-9A-Za-z.]+)*(?=[-_. ]|$)", with: "", options: .regularExpression)
        if let range = name.range(of: tag, options: .caseInsensitive) { name.removeSubrange(range) }
        return name.trimmingCharacters(in: CharacterSet(charactersIn: "-_. ")).lowercased() + "." + kind
    }
}

/// Where a mod came from, and which version that was.
public struct ModOrigin: Codable, Sendable, Equatable {
    public var owner: String
    public var repository: String
    public var name: String
    public var version: String
    public var date: Date?

    public init(owner: String, repository: String, _ file: ModFile) {
        self.owner = owner
        self.repository = repository
        (name, version, date) = (file.name, file.version, file.date)
    }

    /// The `key` of the file it is.
    public var key: String { "\(version)|\(date.map { "\(Int($0.timeIntervalSince1970))" } ?? "")" }

    /// Whether the project changed the file of the version that's here already. Nothing says what's different then, so someone has to look.
    public func isChanged(by file: ModFile) -> Bool { file.version == version }

    /// The newer file, if there is one.
    /// - Parameter skipped: The `key` of a version that's not wanted.
    public func update(in files: [ModFile], skipping skipped: String? = nil) -> ModFile? {
        guard let file = files.first(where: { $0.name == name }), file.key != skipped else { return nil }
        if VersionOrder.isNewer(file.version, than: version) { return file }
        // Some are changed without a new version.
        if file.version == version, let date, let theirs = file.date, theirs > date { return file }
        return nil
    }
}

extension GitHub {
    public static func releases(owner: String, repository: String, token: String?) -> URLRequest {
        request("repos/\(owner)/\(repository)/releases?per_page=15", token: token)
    }
}
