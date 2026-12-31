import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where a source is: either a list of apps, or the releases of a GitHub repository.
public enum SourceAddress: Sendable, Equatable {
    case feed(URL)
    /// - Parameter early: Whether to offer versions that are marked as pre-releases.
    case gitHub(owner: String, repository: String, early: Bool = false)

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
                // `owner/project`, the way GitHub writes it. Owners can't have dots in their names, unlike websites.
                let isProject = text.range(of: "^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$", options: .regularExpression) != nil
                text = (isProject ? "https://github.com/" : "https://") + text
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
            let options = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            self = .gitHub(owner: path[0], repository: repository, early: options.contains { $0.name == "prereleases" })
        }
    }

    /// The same for every way of writing it.
    public var url: URL {
        switch self {
        case .feed(let url): url
        case .gitHub(let owner, let repository, let early): URL(string: "https://github.com/\(owner)/\(repository)\(early ? "?prereleases=1" : "")")!
        }
    }

    /// The project on GitHub that this belongs to, if it can be told from the address.
    public var project: (owner: String, repository: String)? {
        switch self {
        case .gitHub(let owner, let repository, _): return (owner, repository)
        case .feed(let url):
            let host = url.host()?.lowercased() ?? "", path = url.path().split(separator: "/").map(String.init)
            if host == "raw.githubusercontent.com" || host == "github.com", path.count >= 2 { return (path[0], path[1]) }
            guard host.hasSuffix(".github.io"), path.count >= 2 else { return nil }
            return (String(host.dropLast(".github.io".count)), path[0])
        }
    }

    /// What to fetch.
    /// - Parameter token: Lets GitHub know who's asking, for private projects and a higher limit.
    public func request(token: String? = nil) -> URLRequest {
        switch self {
        case .feed(let url):
            // Files in a private project can only be had through the API.
            if let token, let file = GitHub.contents(of: url) { return GitHub.request(file, token: token, accept: "application/vnd.github.raw+json") }
            return URLRequest(url: url, timeoutInterval: 20)
        case .gitHub(let owner, let repository, _):
            return GitHub.request("repos/\(owner)/\(repository)/releases?per_page=30", token: token)
        }
    }

    public func read(_ data: Data) throws -> SourceFeed {
        switch self {
        case .feed(let url): try SourceFeed(altStore: data, from: url)
        case .gitHub(let owner, let repository, let early): try SourceFeed(gitHubReleases: data, owner: owner, repository: repository, early: early)
        }
    }
}

extension SourceFeed {
    /// Each IPA attached to a release is an app, matched from one release to the next by its name.
    init(gitHubReleases data: Data, owner: String, repository: String, early: Bool) throws {
        let all = (Json(data)?.list ?? []).filter { !$0["draft"].isTrue }
        let finished = all.filter { !$0["prerelease"].isTrue }
        var names: [String] = []
        var versions: [String: [SourceVersion]] = [:]
        for release in early || finished.isEmpty ? all : finished {
            guard let tag = release["tag_name"].text else { continue }
            var seen: Set<String> = []
            // The same app is sometimes there as both, and then the usual one comes first.
            let assets = release["assets"].list, plain = assets.filter { $0["name"].text?.lowercased().hasSuffix(".ipa") == true }
            for asset in plain + assets.filter({ $0["name"].text?.lowercased().hasSuffix(".tipa") == true }) {
                guard let file = asset["name"].text, let url = asset["browser_download_url"].url else { continue }
                let name = Self.name(of: file, tag: tag, repository: repository)
                guard seen.insert(name.lowercased()).inserted else { continue }
                if versions[name.lowercased()] == nil { names.append(name) }
                versions[name.lowercased(), default: []].append(SourceVersion(
                    version: tag.range(of: "^[vV](?=[0-9])", options: .regularExpression).map { String(tag[$0.upperBound...]) } ?? tag,
                    build: nil, date: asset["updated_at"].date ?? release["published_at"].date, notes: release["body"].text.flatMap(ReleaseNotes.plain),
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
        var name = (file as NSString).deletingPathExtension
        if let range = name.range(of: tag, options: .caseInsensitive) { name.removeSubrange(range) }
        name = name.replacingOccurrences(of: "([-_. ]+|^)v?[0-9]+(\\.[0-9]+)+.*$", with: "", options: .regularExpression)
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: "-_. "))
        return name.isEmpty ? repository : name
    }
}

/// The parts of GitHub's API that Pinion uses.
public enum GitHub {
    static func request(_ path: String, token: String?, accept: String = "application/vnd.github+json") -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.github.com/\(path)")!, timeoutInterval: 20)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    /// Asks for what a project says about itself.
    public static func about(owner: String, repository: String, token: String?) -> URLRequest { request("repos/\(owner)/\(repository)", token: token) }

    /// The project's description, without `:emoji:` codes.
    public static func about(in data: Data) -> String? {
        let text = Json(data)?["description"].text?.replacingOccurrences(of: ":[a-z0-9_+-]+: ?", with: "", options: .regularExpression)
        return text.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// What a project is called now, such as `owner/project`. GitHub answers for its old name too.
    public static func name(in data: Data) -> String? { Json(data)?["full_name"].text }

    /// Where the API has a file from `raw.githubusercontent.com`.
    static func contents(of url: URL) -> String? {
        guard url.host()?.lowercased() == "raw.githubusercontent.com" else { return nil }
        var path = url.path().split(separator: "/").map(String.init)
        guard path.count >= 4 else { return nil }
        if path.count >= 6, path[2] == "refs", path[3] == "heads" { path.removeSubrange(2...3) }
        return "repos/\(path[0])/\(path[1])/contents/\(path[3...].joined(separator: "/"))?ref=\(path[2])"
    }

    /// Places where projects without releases tend to keep a source.
    public static func usualFeeds(owner: String, repository: String) -> [SourceAddress] {
        ["source.json", "apps.json", "app-repo.json", "repo.json", "altstore.json"].compactMap {
            URL(string: "https://raw.githubusercontent.com/\(owner)/\(repository)/HEAD/\($0)").map(SourceAddress.feed)
        }
    }

    // MARK: Private downloads

    /// The release that a download from `github.com` belongs to. Private ones can't be downloaded from
    /// that address, only from one that the API gives.
    public static func release(for download: URL, token: String) -> URLRequest? {
        let path = download.path().split(separator: "/").map(String.init)
        guard download.host()?.lowercased() == "github.com", path.count == 6, path[2] == "releases", path[3] == "download" else { return nil }
        return request("repos/\(path[0])/\(path[1])/releases/tags/\(path[4])", token: token)
    }

    /// Asks for the download itself, given what the release says. The answer is a redirect.
    public static func asset(for download: URL, in release: Data, token: String) -> URLRequest? {
        guard
            let asset = Json(release)?["assets"].list.first(where: { $0["browser_download_url"].url == download || $0["name"].text == download.lastPathComponent }),
            let url = asset["url"].url, url.scheme == "https", url.host() == "api.github.com"
        else { return nil }
        return request(String(url.path().dropFirst()), token: token, accept: "application/octet-stream")
    }

    // MARK: Search

    public struct Project: Sendable, Identifiable, Hashable {
        /// Such as `owner/project`.
        public var id: String
        public var about: String?
        public var stars: Int
        public var iconURL: URL?
    }

    public static func search(_ text: String, token: String?) -> URLRequest {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._"))
        return request("search/repositories?per_page=20&q=\(text.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")", token: token)
    }

    public static func projects(in data: Data) -> [Project] {
        (Json(data)?["items"].list ?? []).compactMap { item in
            item["full_name"].text.map {
                Project(id: $0, about: item["description"].text, stars: Int(item["stargazers_count"].number ?? 0), iconURL: item["owner"]["avatar_url"].url)
            }
        }
    }
}
