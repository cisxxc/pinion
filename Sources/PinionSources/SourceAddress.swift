import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where a source is: either a list of apps, or the releases of a GitHub repository.
public enum SourceAddress: Sendable, Equatable {
    case feed(URL)
    case gitHub(owner: String, repository: String)

    /// Understands what people have to hand: a plain address, a GitHub page, or a link that adds the
    /// source to another app, such as `altstore://source?url=…`.
    public init?(_ text: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.lowercased().hasPrefix("http") {
            if let scheme = text.range(of: "://") {
                let inner = text[scheme.upperBound...].removingPercentEncoding ?? String(text[scheme.upperBound...])
                guard let start = inner.range(of: "http") else { return nil }
                text = String(inner[start.lowerBound...])
            } else {
                text = "https://" + text
            }
        }
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()), let host = url.host()?.lowercased(), host.contains(".") || host == "localhost" else { return nil }

        guard ["github.com", "www.github.com"].contains(host) else { self = .feed(url); return }
        let path = url.path().split(separator: "/").map(String.init)
        guard path.count >= 2 else { return nil }
        let repository = path[1].hasSuffix(".git") ? String(path[1].dropLast(4)) : path[1]
        if path.count > 4, path[2] == "blob" {
            // The page around a file, instead of the file.
            guard let raw = URL(string: "https://raw.githubusercontent.com/\(path[0])/\(repository)/\(path[3...].joined(separator: "/"))") else { return nil }
            self = .feed(raw)
        } else if path.count > 3, path[2] == "raw" || path.contains("download") {
            self = .feed(url)
        } else {
            self = .gitHub(owner: path[0], repository: repository)
        }
    }

    /// The same for every way of writing it.
    public var url: URL {
        switch self {
        case .feed(let url): url
        case .gitHub(let owner, let repository): URL(string: "https://github.com/\(owner)/\(repository)")!
        }
    }

    /// What to fetch.
    public var request: URLRequest {
        switch self {
        case .feed(let url):
            return URLRequest(url: url, timeoutInterval: 20)
        case .gitHub(let owner, let repository):
            var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(owner)/\(repository)/releases?per_page=20")!, timeoutInterval: 20)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            return request
        }
    }

    public func read(_ data: Data) throws -> SourceFeed {
        switch self {
        case .feed(let url): try SourceFeed(altStore: data, from: url)
        case .gitHub(let owner, let repository): try SourceFeed(gitHubReleases: data, owner: owner, repository: repository)
        }
    }
}

extension SourceFeed {
    /// Each IPA attached to a release is an app, matched from one release to the next by its name.
    init(gitHubReleases data: Data, owner: String, repository: String) throws {
        let all = (Json(data)?.list ?? []).filter { !$0["draft"].isTrue }
        let finished = all.filter { !$0["prerelease"].isTrue }
        var names: [String] = []
        var versions: [String: [SourceVersion]] = [:]
        for release in finished.isEmpty ? all : finished {
            guard let tag = release["tag_name"].text else { continue }
            var seen: Set<String> = []
            for asset in release["assets"].list {
                guard let file = asset["name"].text, file.lowercased().hasSuffix(".ipa"), let url = asset["browser_download_url"].url else { continue }
                let name = Self.name(of: file, tag: tag, repository: repository)
                guard seen.insert(name.lowercased()).inserted else { continue }
                if versions[name.lowercased()] == nil { names.append(name) }
                versions[name.lowercased(), default: []].append(SourceVersion(
                    version: tag.range(of: "^[vV](?=[0-9])", options: .regularExpression).map { String(tag[$0.upperBound...]) } ?? tag,
                    build: nil, date: asset["updated_at"].date ?? release["published_at"].date, notes: release["body"].text,
                    downloadURL: url, size: asset["size"].number.map { Int64($0) }, minimumOS: nil, maximumOS: nil
                ))
            }
        }
        guard !names.isEmpty else { throw SourceError("None of this repository's releases have an IPA.") }
        let icon = URL(string: "https://github.com/\(owner).png?size=256")
        self.init(name: repository, subtitle: "Releases by \(owner) on GitHub", iconURL: icon, apps: names.map {
            SourceApp(
                bundleID: "github.com/\(owner)/\(repository)/\($0)".lowercased(), name: names.count == 1 ? repository : $0, developer: owner,
                subtitle: nil, about: nil, iconURL: icon, screenshots: [], versions: versions[$0.lowercased()]!
            )
        })
    }

    /// A file's name without its version, which would make every release look like a different app.
    private static func name(of file: String, tag: String, repository: String) -> String {
        var name = String(file.dropLast(4))
        if let range = name.range(of: tag, options: .caseInsensitive) { name.removeSubrange(range) }
        name = name.replacingOccurrences(of: "([-_. ]+|^)v?[0-9]+(\\.[0-9]+)+.*$", with: "", options: .regularExpression)
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: "-_. "))
        return name.isEmpty ? repository : name
    }
}
