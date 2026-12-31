import CryptoKit
import Foundation
import Observation
import PinionSources

struct SavedSource: Identifiable, Sendable {
    let url: URL
    var feed: SourceFeed?
    var problem: String?

    var id: URL { url }
    var name: String { feed?.name ?? url.host() ?? url.absoluteString }
}

@MainActor @Observable
final class SourceStore {
    private(set) var all: [SavedSource] = []
    private(set) var isRefreshing = false
    private var lastRefresh = Date.distantPast
    private var loading: Task<Void, Never>?

    private static let key = "sources"
    private static let healthKey = "sourceHealth"
    /// By address, and only for sources with something to say about them.
    private(set) var health: [String: SourceHealth] = UserDefaults.standard.data(forKey: SourceStore.healthKey).flatMap { try? JSONDecoder().decode([String: SourceHealth].self, from: $0) } ?? [:]

    init() {
        all = (UserDefaults.standard.stringArray(forKey: Self.key) ?? []).compactMap(URL.init).map { SavedSource(url: $0) }
        // What each one said last time, so there's something to show straight away and without a connection.
        loading = Task {
            await withTaskGroup { group in
                for url in all.map(\.url) {
                    group.addTask {
                        let feed = try? SourceAddress(url.absoluteString)?.read(Data(contentsOf: Self.file(for: url)))
                        return (url, feed.map { ProjectDetails.known($0, at: Self.base(for: url)) })
                    }
                }
                for await (url, feed) in group where feed != nil { change(url) { $0.feed = $0.feed ?? feed } }
            }
        }
    }

    subscript(url: URL) -> SavedSource? { all.first { $0.url == url } }

    /// Adds every address in the text, which can hold several.
    /// - Returns: What went wrong with the ones that couldn't be added.
    func add(_ text: String) async -> [String] {
        var problems: [String] = []
        for word in text.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init) {
            guard let address = SourceAddress(word) else {
                problems.append(String(localized: "\(word) isn’t an address Pinion can use."))
                continue
            }
            guard self[address.url] == nil else { continue }
            do {
                let feed = try await Self.fetch(address)
                guard self[address.url] == nil else { continue }
                all.append(SavedSource(url: address.url, feed: feed))
                save()
            } catch {
                problems.append("\(address.url.host() ?? word): \(error.said)")
            }
        }
        return problems
    }

    /// Adds a project from GitHub: its releases, or a source it keeps among its files if it has no apps in those.
    func addProject(_ id: String, early: Bool) async throws {
        guard case .gitHub(let owner, let repository, _)? = SourceAddress(id) else { throw SourceError(String(localized: "Type it as owner/project.")) }
        let releases = SourceAddress.gitHub(owner: owner, repository: repository, early: early)
        do {
            try keep(await Self.fetch(releases), from: releases.url)
        } catch {
            for address in GitHub.usualFeeds(owner: owner, repository: repository) {
                if let feed = try? await Self.fetch(address) { return keep(feed, from: address.url) }
            }
            throw error
        }
    }

    private func keep(_ feed: SourceFeed, from url: URL) {
        guard self[url] == nil else { return }
        // Only the choice about pre-releases can be different.
        let project = url.absoluteString.split(separator: "?")[0]
        all.removeAll { $0.url.host() == "github.com" && $0.url.absoluteString.split(separator: "?")[0] == project }
        all.append(SavedSource(url: url, feed: feed))
        save()
    }

    /// Without checking them first, as with a backup.
    func restore(_ addresses: [String]) {
        for address in addresses.compactMap(SourceAddress.init) where self[address.url] == nil { all.append(SavedSource(url: address.url)) }
        save()
    }

    func remove(_ url: URL) {
        all.removeAll { $0.url == url }
        save()
        try? FileManager.default.removeItem(at: Self.file(for: url))
        ProjectDetails.forget(at: Self.base(for: url))
        setHealth(nil, of: url)
    }

    func note(_ url: URL, _ change: (inout SourceHealth) -> Void) {
        guard self[url] != nil else { return }
        var one = health[url.absoluteString] ?? SourceHealth()
        change(&one)
        setHealth(one.isEmpty ? nil : one, of: url)
    }

    private func setHealth(_ one: SourceHealth?, of url: URL) {
        guard health[url.absoluteString] != one else { return }
        health[url.absoluteString] = one
        UserDefaults.standard.set(try? JSONEncoder().encode(health), forKey: Self.healthKey)
    }

    /// Puts a source's new address where the old one was.
    func replace(_ old: URL, with new: URL, _ feed: SourceFeed) {
        guard let index = all.firstIndex(where: { $0.url == old }) else { return }
        if self[new] == nil { all.insert(SavedSource(url: new, feed: feed), at: index) }
        remove(old)
    }

    func move(from: IndexSet, to: Int) {
        all.move(fromOffsets: from, toOffset: to)
        save()
    }

    func refreshIfOld() async {
        if lastRefresh.timeIntervalSinceNow < -15 * 60 { await refresh() }
    }

    func refresh() async {
        await loading?.value
        guard !isRefreshing, !all.isEmpty else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        lastRefresh = .now
        var worked: [(URL, SourceAddress?)] = [], failed: [(URL, any Error)] = []
        await withTaskGroup { group in
            for url in all.map(\.url) {
                group.addTask { () -> (URL, Result<(SourceFeed, SourceAddress?), any Error>) in
                    do {
                        guard let address = SourceAddress(url.absoluteString) else { throw SourceError(String(localized: "This address can’t be used.")) }
                        return (url, .success(try await Self.load(address)))
                    } catch {
                        return (url, .failure(error))
                    }
                }
            }
            for await (url, result) in group {
                switch result {
                case .success((_, let moved)): worked.append((url, moved))
                case .failure(let error): failed.append((url, error))
                }
                change(url) {
                    switch result {
                    case .success((let feed, _)): ($0.feed, $0.problem) = (feed, nil)
                    // What it said last time is still worth having.
                    case .failure(let error): $0.problem = error.said
                    }
                }
            }
        }
        for (url, moved) in worked { note(url) { ($0.failingSince, $0.movedTo) = (nil, moved?.url.absoluteString) } }
        for (url, error) in failed {
            // Without a connection nothing works, and that says nothing about a source.
            let offline: [URLError.Code] = [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff, .timedOut]
            let isOffline = worked.isEmpty && (error as? URLError).map { offline.contains($0.code) } ?? false
            guard !isOffline, !(error is SourceBusy), !(error is CancellationError), (error as? URLError)?.code != .cancelled else { continue }
            note(url) { $0.failingSince = $0.failingSince ?? .now }
        }
    }

    private func change(_ url: URL, _ change: (inout SavedSource) -> Void) {
        if let index = all.firstIndex(where: { $0.url == url }) { change(&all[index]) }
    }

    private func save() { UserDefaults.standard.set(all.map(\.url.absoluteString), forKey: Self.key) }

    nonisolated static func fetch(_ address: SourceAddress) async throws -> SourceFeed { try await load(address).0 }

    /// - Returns: Also where the source has moved to, if the server says that it has.
    @concurrent
    private nonisolated static func load(_ address: SourceAddress) async throws -> (SourceFeed, SourceAddress?) {
        let token = GitHubAccess.token
        var request = address.request(token: token)
        request.cachePolicy = .reloadRevalidatingCacheData
        let watcher = RedirectWatcher()
        let (data, response) = try await URLSession.shared.data(for: request, delegate: watcher)
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            if case .gitHub = address, status == 403 || status == 429 {
                throw SourceBusy(errorDescription: token == nil ? String(localized: "GitHub only allows 60 checks an hour. Try again later, or add a token in Settings.") : String(localized: "GitHub doesn’t allow this right now. Check your token in Settings."))
            }
            if status == 404, request.url?.host()?.hasSuffix("github.com") == true || request.url?.host() == "raw.githubusercontent.com" {
                throw SourceError(String(localized: "There’s nothing at this address, or it’s private."))
            }
            throw SourceError(status == 404 ? String(localized: "There’s nothing at this address.") : String(localized: "The server answered with error \(status)."))
        }
        let feed = try address.read(data)
        let file = file(for: address.url)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        let moved = await newAddress(of: address, watcher.destination)
        return (await ProjectDetails.complete(feed, from: address, at: base(for: address.url)), moved)
    }

    private nonisolated static func newAddress(of old: SourceAddress, _ destination: URL?) async -> SourceAddress? {
        guard let destination else { return nil }
        if case .gitHub(let owner, let repository, let early) = old {
            // The API only gives a number for it.
            guard
                let (data, _) = try? await URLSession.shared.data(for: GitHub.about(owner: owner, repository: repository, token: GitHubAccess.token)),
                let name = GitHub.name(in: data)?.split(separator: "/").map(String.init), name.count == 2,
                name[0].lowercased() != owner.lowercased() || name[1].lowercased() != repository.lowercased()
            else { return nil }
            return .gitHub(owner: name[0], repository: name[1], early: early)
        }
        func plain(_ url: URL) -> String { url.absoluteString.hasSuffix("/") ? String(url.absoluteString.dropLast()) : url.absoluteString }
        // Private files come through the API, and leaving encryption behind isn't a move worth making.
        guard case .feed(let url) = old, destination.scheme == "https", destination.host() != "api.github.com", plain(destination) != plain(url) else { return nil }
        return SourceAddress(destination.absoluteString)
    }

    private nonisolated static func file(for url: URL) -> URL { base(for: url).appendingPathExtension("json") }

    private nonisolated static func base(for url: URL) -> URL {
        let name = SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return URL.cachesDirectory.appendingPathComponent("Sources/\(name)")
    }
}
