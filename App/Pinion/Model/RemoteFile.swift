import Foundation
import PinionSigner
import PinionSources

/// Looks inside an IPA on a server, without downloading all of it.
enum RemoteFile {
    @concurrent
    static func icon(of version: SourceVersion) async throws -> Data? { try await open(version).app.icon() }

    /// - Returns: What can be told without the executable, and how big the file is.
    @concurrent
    static func details(of version: SourceVersion) async throws -> (details: AppDetails, size: Int) {
        let (app, size) = try await open(version)
        return (try await app.details(), size)
    }

    private static func open(_ version: SourceVersion) async throws -> (app: RemoteApp, size: Int) {
        let url = await GitHubAccess.direct(version.downloadURL)
        var size = version.size.map(Int.init) ?? 0
        // Sources get this wrong now and then, and then nothing is where it should be.
        if url.host()?.lowercased() != "github.com" || size <= 0 {
            // Its first byte comes with the size of the whole. Some servers that send parts don't answer when only asked for the size.
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            bytes.task.cancel()
            guard let answer = response as? HTTPURLResponse, answer.statusCode == 206, let total = answer.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap({ Int($0) }) else { throw refusal }
            size = total
        }
        guard size > 0 else { throw refusal }
        let app = try await RemoteApp(size: size) { range in
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 206 else {
                // It would be sending the whole file.
                bytes.task.cancel()
                throw refusal
            }
            var data = Data(capacity: range.count)
            for try await byte in bytes { data.append(byte) }
            return data
        }
        return (app, size)
    }

    private static var refusal: SourceError {
        SourceError(String(localized: "This server doesn’t let Pinion look inside an app without downloading it. You’ll still see what’s changed once it’s downloaded, before it’s installed."))
    }
}
