import Foundation
import PinionArchive

/// An IPA that's still on a server, read from the few parts of the file that are needed.
public final class RemoteApp {
    private let copy: URL
    private let file: FileHandle
    private let size: Int
    private let fetch: @Sendable (Range<Int>) async throws -> Data
    private var archive: ZipReader
    private let app: String
    private let info: [String: Any]

    /// - Parameters:
    ///   - size: How big the whole file is.
    ///   - fetch: Gets a part of the file.
    public init(size: Int, fetch: @escaping @Sendable (Range<Int>) async throws -> Data) async throws {
        // A copy with gaps, which take up no space, so that it reads like any other file.
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("details-\(UUID().uuidString)")
        guard size >= 22, FileManager.default.createFile(atPath: copy.path, contents: nil) else { throw SigningError("This IPA doesn't have an app in it.") }
        do {
            let file = try FileHandle(forWritingTo: copy)
            try file.truncate(atOffset: UInt64(size))
            // The list of files is at the end.
            let tail = max(0, size - 66_000)
            guard let list = ZipReader.directoryOffset(in: try await Self.get(tail..<size, of: size, into: file, fetch)) else { throw ArchiveError("The archive is damaged.") }
            if list < tail { _ = try await Self.get(list..<tail, of: size, into: file, fetch) }

            var archive = try ZipReader(url: copy)
            guard
                let plist = archive.entries.first(where: { $0.path.hasPrefix("Payload/") && $0.path.hasSuffix(".app/Info.plist") && $0.path.split(separator: "/").count == 3 })
            else { throw SigningError("This IPA doesn't have an app in it.") }
            _ = try await Self.get(Self.range(of: plist, in: size), of: size, into: file, fetch)
            archive = try ZipReader(url: copy)
            guard let data = try archive.contents(of: plist.path), let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                throw SigningError("This app doesn't have a readable Info.plist.")
            }
            (self.copy, self.file, self.size, self.fetch, self.archive, self.info) = (copy, file, size, fetch, archive, info)
            app = String(plist.path.dropLast("/Info.plist".count))
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
    }

    deinit {
        try? file.close()
        try? FileManager.default.removeItem(at: copy)
    }

    public func icon() async throws -> Data? {
        guard let icon = AppDetails.iconEntry(info, in: archive, app) else { return nil }
        try await get([icon])
        return try archive.contents(of: icon.path)
    }

    /// Everything but what's in the app's executable: its permissions, what it was built for, and which libraries it loads.
    public func details() async throws -> AppDetails {
        let extensions = archive.entries.filter { $0.path.hasPrefix(app + "/") && $0.path.hasSuffix(".appex/Info.plist") }
        try await get(Array(extensions.prefix(12)))
        guard let bundleID = info["CFBundleIdentifier"] as? String else { throw SigningError("This app doesn't have a readable Info.plist.") }
        return AppDetails(
            name: info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? bundleID, bundleID: bundleID,
            version: info["CFBundleShortVersionString"] as? String ?? info["CFBundleVersion"] as? String ?? "1.0",
            minimumOS: info["MinimumOSVersion"] as? String, families: [], platforms: [], isEncrypted: false,
            extensionCount: extensions.count, permissions: [], traits: nil, contents: AppContents(info, in: archive, at: app, loads: []),
            unpackedSize: archive.unpackedSize
        )
    }

    private func get(_ entries: [ZipReader.Entry]) async throws {
        for entry in entries { _ = try await Self.get(Self.range(of: entry, in: size), of: size, into: file, fetch) }
        archive = try ZipReader(url: copy)
    }

    private static func range(of entry: ZipReader.Entry, in size: Int) -> Range<Int> {
        // The path is there a second time before the contents, with a little more that has no fixed length.
        let start = min(entry.headerOffset, size)
        return start..<max(start, min(start + 30 + entry.path.utf8.count + entry.compressedSize + 1024, size))
    }

    private static func get(_ range: Range<Int>, of size: Int, into file: FileHandle, _ fetch: @Sendable (Range<Int>) async throws -> Data) async throws -> Data {
        guard range.lowerBound >= 0, range.upperBound <= size, range.count <= 12 << 20 else { throw ArchiveError("The archive is damaged.") }
        let data = try await fetch(range)
        guard data.count == range.count else { throw ArchiveError("The archive is cut short.") }
        try file.seek(toOffset: UInt64(range.lowerBound))
        try file.write(contentsOf: data)
        return data
    }
}
