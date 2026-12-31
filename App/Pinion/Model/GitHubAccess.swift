import Foundation
import PinionSources

/// A token from GitHub, for people with private projects. Without one, Pinion only sees public ones.
enum GitHubAccess {
    private static let account = "github"

    static var token: String? {
        Keychain.general.read(account).map { String(decoding: $0, as: UTF8.self) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    static func save(_ token: String?) throws {
        if let token, !token.isEmpty { try Keychain.general.write(Data(token.utf8), account) } else { Keychain.general.delete(account) }
    }

    /// Where to really download a release from. The answer works without the token, but only for a few minutes.
    static func direct(_ url: URL) async -> URL {
        guard
            let token, let request = GitHub.release(for: url, token: token),
            let (release, _) = try? await URLSession.shared.data(for: request),
            let asset = GitHub.asset(for: url, in: release, token: token),
            let (_, response) = try? await URLSession.shared.data(for: asset, delegate: StopsAtRedirects()),
            let place = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Location"), let direct = URL(string: place)
        else { return url }
        return direct
    }

    static func search(_ text: String) async throws -> [GitHub.Project] {
        let (data, response) = try await URLSession.shared.data(for: GitHub.search(text, token: token))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw SourceError(String(localized: "GitHub only allows a few searches a minute. Try again in a moment, or type owner/project.")) }
        return GitHub.projects(in: data)
    }
}

/// Keeps the token from being sent on to wherever GitHub stores its files.
private final class StopsAtRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}
