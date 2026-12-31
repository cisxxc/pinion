import Foundation
import PinionSources

/// How a source has been doing, for telling apart a bad day from one that's gone.
struct SourceHealth: Codable, Sendable, Equatable {
    var failingSince: Date?
    /// Where the server says it is from now on.
    var movedTo: String?
    /// Apps whose file is gone, as of the last time someone asked.
    var missing: [String]?
    /// Someone knows that nothing new comes from it.
    var ignoresAge: Bool?

    var isEmpty: Bool { self == SourceHealth() }
}

/// What's wrong with a source, if anything. Only the worst of it.
enum SourceIssue: Equatable {
    case moved(SourceAddress)
    case failing(since: Date)
    case missing([String])
    /// Nothing new for a long time.
    case quiet(since: Date)
}

/// The server is there, but has been asked too often.
struct SourceBusy: LocalizedError {
    let errorDescription: String?
}

/// Notices when a server says that something has moved for good.
final class RedirectWatcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var isPermanent = true
    private var last: URL?

    /// Where it has gone, if every step on the way there was meant to last.
    var destination: URL? { lock.withLock { isPermanent ? last : nil } }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? {
        note(response.statusCode, request.url)
        return request
    }

    private func note(_ status: Int, _ url: URL?) {
        lock.withLock {
            if status != 301, status != 308 { isPermanent = false }
            last = url
        }
    }
}

extension SourceStore {
    /// How long a source may fail before it's worth mentioning, and how long it may be silent.
    private static let patience = 2 * 86400.0
    private static let silence = 180 * 86400.0

    func issue(with source: SavedSource) -> SourceIssue? {
        let health = health[source.url.absoluteString] ?? SourceHealth()
        if let address = health.movedTo.flatMap(SourceAddress.init), self[address.url] == nil { return .moved(address) }
        if let since = health.failingSince, since.timeIntervalSinceNow < -Self.patience { return .failing(since: since) }
        if let missing = health.missing, !missing.isEmpty { return .missing(missing) }
        if health.ignoresAge != true, let newest = source.feed?.apps.compactMap({ $0.versions.compactMap(\.date).max() }).max(), newest.timeIntervalSinceNow < -Self.silence { return .quiet(since: newest) }
        return nil
    }

    struct Trouble: Identifiable {
        let source: SavedSource
        let issue: SourceIssue
        var id: URL { source.url }
    }

    var issues: [Trouble] { all.compactMap { source in issue(with: source).map { Trouble(source: source, issue: $0) } } }

    /// Refreshes every source, and sees whether the newest files that they list are there.
    func examine() async {
        await refresh()
        let feeds = all.compactMap { source -> (URL, [SourceApp])? in
            // GitHub only lists files that it has.
            guard let feed = source.feed, source.problem == nil, case .feed? = SourceAddress(source.url.absoluteString) else { return nil }
            return (source.url, Array(feed.apps.prefix(8)))
        }
        await withTaskGroup(of: (URL, [String]).self) { group in
            for (url, apps) in feeds {
                group.addTask {
                    var missing: [String] = []
                    for app in apps {
                        if await Self.isGone(app.versions[0].downloadURL) { missing.append(app.name) }
                    }
                    return (url, missing)
                }
            }
            for await (url, missing) in group { note(url) { $0.missing = missing.isEmpty ? nil : missing } }
        }
    }

    private nonisolated static func isGone(_ url: URL) async -> Bool {
        var request = URLRequest(url: await GitHubAccess.direct(url), timeoutInterval: 15)
        request.httpMethod = "HEAD"
        let status = (try? await URLSession.shared.data(for: request).1 as? HTTPURLResponse)?.statusCode
        return status == 404 || status == 410
    }

    /// Looks for where a source that stopped working may have gone.
    func findNewAddress(of source: SavedSource) async -> SourceAddress? {
        var candidates: [SourceAddress] = []
        if let old = SourceAddress(source.url.absoluteString), let project = old.project {
            var (owner, repository) = project
            let request = GitHub.about(owner: owner, repository: repository, token: GitHubAccess.token)
            if let (data, _) = try? await URLSession.shared.data(for: request), let name = GitHub.name(in: data)?.split(separator: "/").map(String.init), name.count == 2 {
                if name[0].lowercased() != owner.lowercased() || name[1].lowercased() != repository.lowercased() {
                    let parts = source.url.path().split(separator: "/").map(String.init)
                    if case .feed = old, source.url.host()?.lowercased() == "raw.githubusercontent.com", parts.count > 3 {
                        candidates += [SourceAddress("https://raw.githubusercontent.com/\(name[0])/\(name[1])/\(parts[2...].joined(separator: "/"))")].compactMap(\.self)
                    }
                    (owner, repository) = (name[0], name[1])
                }
                candidates += GitHub.usualFeeds(owner: owner, repository: repository)
                candidates.append(.gitHub(owner: owner, repository: repository))
            }
        }
        candidates += SuggestedSource.groups.flatMap(\.sources).filter { $0.name.localizedCaseInsensitiveCompare(source.name) == .orderedSame }.compactMap { SourceAddress($0.address) }

        let known = Set((source.feed?.apps ?? []).flatMap { [$0.bundleID.lowercased(), $0.name.lowercased()] })
        for address in candidates where self[address.url] == nil {
            guard let feed = try? await Self.fetch(address) else { continue }
            // Something else can have the same address by now.
            if known.isEmpty || feed.apps.contains(where: { known.contains($0.bundleID.lowercased()) || known.contains($0.name.lowercased()) }) { return address }
        }
        return nil
    }
}
