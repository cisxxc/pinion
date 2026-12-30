import Foundation
import PinionArchive
import PinionSigner

/// What the server is asked for.
struct HTTPRequest: Equatable {
    let method: String
    let path: String
    let range: String?

    /// - Parameter head: Everything up to the blank line.
    init?(head: Data) {
        let lines = String(decoding: head, as: UTF8.self).components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        guard parts.count == 3, parts[2].hasPrefix("HTTP/1.") else { return nil }
        method = String(parts[0])
        path = String(parts[1].prefix { $0 != "?" })
        range = lines.dropFirst().first { $0.lowercased().hasPrefix("range:") }?
            .dropFirst(6).trimmingCharacters(in: .whitespaces)
    }

    /// The part of something `size` long to send. Nil if there's no such part.
    func bytes(of size: Int) -> Range<Int>? {
        guard let range, range.hasPrefix("bytes="), !range.contains(",") else { return 0..<size }
        let ends = range.dropFirst(6).split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard ends.count == 2 else { return 0..<size }
        if ends[0].isEmpty {
            guard let length = Int(ends[1]), length > 0 else { return nil }
            return max(0, size - length)..<size
        }
        guard let start = Int(ends[0]), start < size, start >= 0 else { return nil }
        guard let last = Int(ends[1]) else { return start..<size }
        return last < start ? nil : start..<min(last + 1, size)
    }
}

/// A reply, whose body is either at hand or read from the app as it's sent.
struct HTTPResponse {
    enum Body {
        case data(Data)
        case package(StoredPackage, Range<Int>)
    }

    let head: Data
    let body: Body

    init(status: String = "200 OK", type: String, length: Int, body: Body, extra: [String] = []) {
        let lines = ["HTTP/1.1 \(status)", "Content-Type: \(type)", "Content-Length: \(length)", "Cache-Control: no-store", "Connection: close"]
        head = Data(((lines + extra).joined(separator: "\r\n") + "\r\n\r\n").utf8)
        self.body = body
    }

    static func data(_ data: Data, type: String, for request: HTTPRequest) -> Self {
        Self(type: type, length: data.count, body: .data(request.method == "HEAD" ? Data() : data))
    }

    static func package(_ package: StoredPackage, for request: HTTPRequest) -> Self {
        let type = "application/octet-stream"
        guard let range = request.bytes(of: package.size) else {
            return Self(
                status: "416 Range Not Satisfiable", type: type, length: 0, body: .data(Data()),
                extra: ["Content-Range: bytes */\(package.size)"]
            )
        }
        let isPart = range.count < package.size
        return Self(
            status: isPart ? "206 Partial Content" : "200 OK", type: type, length: range.count,
            body: request.method == "HEAD" ? .data(Data()) : .package(package, range),
            extra: ["Accept-Ranges: bytes"]
                + (isPart ? ["Content-Range: bytes \(range.lowerBound)-\(range.upperBound - 1)/\(package.size)"] : [])
        )
    }

    static let notFound = Self(status: "404 Not Found", type: "text/plain", length: 0, body: .data(Data()))
}

enum InstallManifest {
    /// Tells iOS what to install and where to get it.
    static func make(for app: SignedApp, package: URL) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: [
            "items": [[
                "assets": [["kind": "software-package", "url": package.absoluteString]],
                "metadata": [
                    "bundle-identifier": app.bundleID,
                    "bundle-version": app.version,
                    "kind": "software",
                    "title": app.name,
                ],
            ] as [String: Any]],
        ], format: .xml, options: 0)
    }

    static func link(to manifest: URL) -> URL {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let address = manifest.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed)!
        return URL(string: "itms-services://?action=download-manifest&url=\(address)")!
    }
}
