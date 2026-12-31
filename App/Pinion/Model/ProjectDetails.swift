import Foundation
import PinionSigner
import PinionSources

/// What a GitHub project's releases don't say: what it's for, and what its apps look like.
struct ProjectDetails: Codable, Sendable {
    private var about: String?
    /// The files with the icons, by the apps they're of.
    private var icons: [String: String] = [:]
    private var apps: Set<String> = []
    private var expires = Date.distantPast

    /// The feed with what's known about the project, asking for it if that's needed.
    /// - Parameter base: Where to keep it, without an extension.
    @concurrent
    static func complete(_ feed: SourceFeed, from address: SourceAddress, at base: URL) async -> SourceFeed {
        guard case .gitHub(let owner, let repository, _) = address else { return feed }
        var details = saved(at: base)
        let apps = Set(feed.apps.map(\.id))
        guard details.expires < .now || details.apps != apps else { return details.applied(to: feed, at: base) }

        let request = GitHub.about(owner: owner, repository: repository, token: GitHubAccess.token)
        var isComplete = true
        if let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 {
            details.about = GitHub.about(in: data)
        } else {
            isComplete = false
        }
        // Some projects have a dozen variants of the same app. The rest get the first one's icon.
        for (index, app) in feed.apps.prefix(6).enumerated() {
            guard let icon = try? await icon(of: app.versions[0]) else {
                isComplete = false
                continue
            }
            let file = "\(base.lastPathComponent)-\(index).png"
            if (try? icon.write(to: base.deletingLastPathComponent().appendingPathComponent(file), options: .atomic)) != nil { details.icons[app.id] = file }
        }
        // Closing the screen isn't an answer.
        guard !Task.isCancelled else { return details.applied(to: feed, at: base) }
        details.apps = apps
        details.expires = .now.addingTimeInterval(isComplete ? 14 * 86400 : 86400)
        try? JSONEncoder().encode(details).write(to: base.appendingPathExtension("about"), options: .atomic)
        return details.applied(to: feed, at: base)
    }

    /// The feed with what was known the last time.
    static func known(_ feed: SourceFeed, at base: URL) -> SourceFeed { saved(at: base).applied(to: feed, at: base) }

    static func forget(at base: URL) {
        for file in saved(at: base).icons.values { try? FileManager.default.removeItem(at: base.deletingLastPathComponent().appendingPathComponent(file)) }
        try? FileManager.default.removeItem(at: base.appendingPathExtension("about"))
    }

    private static func saved(at base: URL) -> ProjectDetails {
        (try? JSONDecoder().decode(ProjectDetails.self, from: Data(contentsOf: base.appendingPathExtension("about")))) ?? ProjectDetails()
    }

    private func applied(to feed: SourceFeed, at base: URL) -> SourceFeed {
        var feed = feed
        func url(_ file: String?) -> URL? { file.map { base.deletingLastPathComponent().appendingPathComponent($0) } }
        let first = feed.apps.lazy.compactMap { icons[$0.id] }.first
        for index in feed.apps.indices {
            feed.apps[index].subtitle = about ?? feed.apps[index].subtitle
            feed.apps[index].iconURL = url(icons[feed.apps[index].id] ?? first) ?? feed.apps[index].iconURL
        }
        feed.iconURL = url(first) ?? feed.iconURL
        return feed
    }

    /// From inside the IPA, without downloading all of it. It's the one that will be on the Home Screen.
    private static func icon(of version: SourceVersion) async throws -> Data? {
        guard let size = version.size.map(Int.init), size > 0 else { return nil }
        let url = await GitHubAccess.direct(version.downloadURL)
        return try await AppDetails.icon(ofFileWithSize: size) { range in
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 206 else { throw URLError(.badServerResponse) }
            return data
        }
    }
}
