import Foundation
import PinionArchive

extension AppDetails {
    /// The icon of an IPA that's still on a server, from the few parts of the file that are needed for it.
    /// - Parameters:
    ///   - size: How big the whole file is.
    ///   - fetch: Gets a part of the file.
    public static func icon(ofFileWithSize size: Int, fetch: @Sendable (Range<Int>) async throws -> Data) async throws -> Data? {
        // A copy with gaps, which take up no space, so that it reads like any other file.
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("icon-\(UUID().uuidString)")
        guard size >= 22, FileManager.default.createFile(atPath: copy.path, contents: nil) else { return nil }
        defer { try? FileManager.default.removeItem(at: copy) }
        let file = try FileHandle(forWritingTo: copy)
        defer { try? file.close() }
        try file.truncate(atOffset: UInt64(size))

        func get(_ range: Range<Int>) async throws -> Data {
            guard range.lowerBound >= 0, range.upperBound <= size, range.count <= 12 << 20 else { throw ArchiveError("The archive is damaged.") }
            let data = try await fetch(range)
            guard data.count == range.count else { throw ArchiveError("The archive is cut short.") }
            try file.seek(toOffset: UInt64(range.lowerBound))
            try file.write(contentsOf: data)
            return data
        }
        func get(_ entry: ZipReader.Entry) async throws {
            // The path is there a second time before the contents, with a little more that has no fixed length.
            let end = entry.headerOffset + 30 + entry.path.utf8.count + entry.compressedSize + 1024
            _ = try await get(entry.headerOffset..<min(end, size))
        }

        // The list of files is at the end.
        let tail = max(0, size - 66_000)
        guard let list = ZipReader.directoryOffset(in: try await get(tail..<size)) else { return nil }
        if list < tail { _ = try await get(list..<tail) }

        let archive = try ZipReader(url: copy)
        guard
            let plist = archive.entries.first(where: { $0.path.hasPrefix("Payload/") && $0.path.hasSuffix(".app/Info.plist") && $0.path.split(separator: "/").count == 3 })
        else { return nil }
        try await get(plist)
        let app = String(plist.path.dropLast("/Info.plist".count))
        guard
            let data = try ZipReader(url: copy).contents(of: plist.path),
            let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let icon = iconEntry(info, in: archive, app)
        else { return nil }
        try await get(icon)
        return try ZipReader(url: copy).contents(of: icon.path)
    }
}
