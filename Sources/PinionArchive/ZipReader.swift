import CZlib
import Foundation

/// Reads the zip files that IPAs are. Handles stored and deflated entries, zip64 and links.
public struct ZipReader: Sendable {
    public struct Entry: Sendable {
        public let path: String
        public let isDirectory: Bool
        public let isLink: Bool
        public let permissions: UInt16
        public let compressedSize: Int
        public let size: Int
        let method: UInt16
        let isEncrypted: Bool
        let crc32: UInt32
        package let headerOffset: Int
    }

    public let entries: [Entry]
    /// What all of it takes up once it's unpacked, going by what the archive says. No file gets to be bigger than it says,
    /// and an empty one takes up space as well, so it can't be more than this.
    public let unpackedSize: Int
    public var fileSize: Int { data.count }
    private let data: Data

    public init(url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .alwaysMapped))
    }

    init(data: Data) throws {
        self.data = data
        entries = try Self.readDirectory(data)
        unpackedSize = entries.reduce(0) { total, entry in
            let size = entry.method == 0 ? max(entry.size, entry.compressedSize) : entry.size
            return min(total + (size / 4096 + 1) * 4096, 1 << 60)
        }
    }

    /// Unpacks everything into `folder`, which should be empty.
    /// - Parameter limit: Nothing is unpacked if it would be more than this.
    /// - Returns: The digest of each file, by its path in the archive.
    @discardableResult
    public func extract(to folder: URL, limit: Int = UnpackSize.mod) throws -> [String: FileDigest] {
        guard unpackedSize <= limit else { throw UnpackSize.tooBig }
        try UnpackSize.checkSpace(for: unpackedSize, in: folder)
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)

        // Folders first, so files can be written in any order.
        var folders = Set<String>()
        for entry in entries {
            if entry.isDirectory { folders.insert(entry.path) }
            let parent = (entry.path as NSString).deletingLastPathComponent
            if !parent.isEmpty { folders.insert(parent) }
        }
        for path in folders {
            try files.createDirectory(at: folder.appendingPathComponent(path), withIntermediateDirectories: true)
        }

        // The largest go first, so that one doesn't end up running alone at the end.
        let contents = entries.filter { !$0.isDirectory && !$0.isLink }.sorted { $0.size > $1.size }
        let digests = Locked<[String: FileDigest]>([:])
        try concurrently(contents.count) { index in
            let entry = contents[index]
            let digest = try extract(entry, to: folder.appendingPathComponent(entry.path))
            digests.withLock { $0[entry.path] = digest }
        }

        // Links go last, so that nothing can be written through one.
        var links: [String: String] = [:]
        for entry in entries where entry.isLink { links[entry.path] = String(decoding: try contentsOfSmall(entry), as: UTF8.self) }
        for entry in entries where entry.isLink {
            guard let target = links[entry.path], !target.isEmpty, !target.contains("\0"), Self.staysInside(entry.path, links: links) else {
                throw ArchiveError("\(entry.path) links to somewhere outside the archive.")
            }
            try files.createSymbolicLink(
                atPath: folder.appendingPathComponent(entry.path).path,
                withDestinationPath: target
            )
        }
        return digests.withLock { $0 }
    }

    // MARK: One file at a time

    /// What a file holds, without unpacking the rest. Nil if there's no such file.
    public func contents(of path: String, limit: Int = 16 << 20) throws -> Data? {
        guard let entry = entries.first(where: { $0.path == path && !$0.isDirectory && !$0.isLink }) else { return nil }
        guard entry.size <= limit else { throw ArchiveError("\(path) is bigger than expected.") }
        var result = Data(capacity: entry.size)
        try read(entry) { result.append(contentsOf: $0) }
        guard result.count == entry.size else { throw ArchiveError("\(path) is damaged in the archive.") }
        return result
    }

    /// Unpacks a single file. Returns whether there was one.
    public func extract(_ path: String, to url: URL) throws -> Bool {
        guard let entry = entries.first(where: { $0.path == path && !$0.isDirectory && !$0.isLink }) else { return false }
        guard max(entry.size, entry.compressedSize) <= UnpackSize.mod else { throw UnpackSize.tooBig }
        try UnpackSize.checkSpace(for: max(entry.size, entry.compressedSize), in: url)
        _ = try extract(entry, to: url)
        return true
    }

    // MARK: Contents

    private func extract(_ entry: Entry, to url: URL) throws -> FileDigest {
        let mode = mode_t(entry.permissions & 0o777) | 0o600
        let descriptor = try FileIO.open(url, O_WRONLY | O_CREAT | O_EXCL, mode: mode)
        defer { close(descriptor) }
        var hasher = DigestHasher()
        try read(entry) { bytes in
            hasher.update(bytes)
            try FileIO.write(bytes, to: descriptor, url)
        }
        let digest = hasher.finish()
        guard digest.crc32 == entry.crc32, digest.size == entry.size else {
            throw ArchiveError("\(entry.path) is damaged in the archive.")
        }
        return digest
    }

    private func contentsOfSmall(_ entry: Entry) throws -> [UInt8] {
        guard entry.size <= 4096 else { throw ArchiveError("\(entry.path) isn't a valid link.") }
        var result: [UInt8] = []
        try read(entry) { result.append(contentsOf: $0) }
        return result
    }

    private func read(_ entry: Entry, _ body: (UnsafeRawBufferPointer) throws -> Void) throws {
        guard !entry.isEncrypted else { throw ArchiveError("The archive needs a password.") }
        try data.withUnsafeBytes { all in
            let header = entry.headerOffset
            guard header + 30 <= all.count, all.u32(header) == 0x0403_4B50 else {
                throw ArchiveError("\(entry.path) is damaged in the archive.")
            }
            let start = header + 30 + Int(all.u16(header + 26)) + Int(all.u16(header + 28))
            guard start + entry.compressedSize <= all.count else {
                throw ArchiveError("The archive is cut short.")
            }
            let input = UnsafeRawBufferPointer(rebasing: all[start..<(start + entry.compressedSize)])
            switch entry.method {
            case 0: if !input.isEmpty { try body(input) }
            case 8: try inflate(input, limit: entry.size, path: entry.path, body)
            default: throw ArchiveError("\(entry.path) uses a kind of compression that isn't supported.")
            }
        }
    }

    private func inflate(
        _ input: UnsafeRawBufferPointer,
        limit: Int,
        path: String,
        _ body: (UnsafeRawBufferPointer) throws -> Void
    ) throws {
        var stream = z_stream()
        // Negative: no zlib header, which zip files don't have.
        guard inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw ArchiveError("Couldn't start decompressing.")
        }
        defer { inflateEnd(&stream) }
        let output = UnsafeMutableRawBufferPointer.allocate(byteCount: FileIO.chunk, alignment: 16)
        defer { output.deallocate() }

        var consumed = 0
        var produced = 0
        var status = Z_OK
        while status != Z_STREAM_END {
            if stream.avail_in == 0, consumed < input.count {
                let count = min(input.count - consumed, 1 << 30)
                stream.next_in = UnsafeMutablePointer(
                    mutating: (input.baseAddress! + consumed).assumingMemoryBound(to: UInt8.self)
                )
                stream.avail_in = uInt(count)
                consumed += count
            }
            stream.next_out = output.baseAddress!.assumingMemoryBound(to: UInt8.self)
            stream.avail_out = uInt(output.count)
            status = CZlib.inflate(&stream, Z_NO_FLUSH)
            let count = output.count - Int(stream.avail_out)
            produced += count
            guard status == Z_OK || status == Z_STREAM_END, produced <= limit, count > 0 || status == Z_STREAM_END else {
                throw ArchiveError("\(path) is damaged in the archive.")
            }
            if count > 0 { try body(UnsafeRawBufferPointer(rebasing: output[0..<count])) }
        }
    }

    // MARK: Directory

    /// Where the list of files starts, going by the last part of an archive. Nil for archives over 4 GB, which are written differently.
    package static func directoryOffset(in tail: Data) -> Int? {
        tail.withUnsafeBytes { all in
            guard all.count >= 22 else { return nil }
            var end = all.count - 22
            while end >= 0, all.u32(end) != 0x0605_4B50 { end -= 1 }
            guard end >= 0, all.u32(end + 16) != 0xFFFF_FFFF else { return nil }
            return Int(all.u32(end + 16))
        }
    }

    private static func readDirectory(_ data: Data) throws -> [Entry] {
        try data.withUnsafeBytes { all in
            guard all.count >= 22 else { throw ArchiveError("This isn't a zip or IPA file.") }
            var end = all.count - 22
            let lowest = max(0, end - 0xFFFF)
            while end >= lowest, all.u32(end) != 0x0605_4B50 { end -= 1 }
            guard end >= lowest else { throw ArchiveError("This isn't a zip or IPA file.") }

            var count = Int(all.u16(end + 10))
            var offset = Int(all.u32(end + 16))
            if end >= 20, all.u32(end - 20) == 0x0706_4B50 {
                let record = try checked(all.u64(end - 12))
                guard record + 56 <= all.count, all.u32(record) == 0x0606_4B50 else {
                    throw ArchiveError("The archive is damaged.")
                }
                count = try checked(all.u64(record + 32))
                offset = try checked(all.u64(record + 48))
            }

            var entries: [Entry] = []
            var seen = Set<String>()
            for _ in 0..<count {
                guard offset >= 0, offset + 46 <= all.count, all.u32(offset) == 0x0201_4B50 else {
                    throw ArchiveError("The archive is damaged.")
                }
                let nameLength = Int(all.u16(offset + 28))
                let extraLength = Int(all.u16(offset + 30))
                let next = offset + 46 + nameLength + extraLength + Int(all.u16(offset + 32))
                guard next <= all.count else { throw ArchiveError("The archive is damaged.") }

                var compressed = Int(all.u32(offset + 20))
                var size = Int(all.u32(offset + 24))
                var header = Int(all.u32(offset + 42))
                var extra = offset + 46 + nameLength
                let extraEnd = extra + extraLength
                while extra + 4 <= extraEnd {
                    let fieldEnd = extra + 4 + Int(all.u16(extra + 2))
                    if all.u16(extra) == 1, fieldEnd <= extraEnd {
                        var field = extra + 4
                        func next64() throws -> Int {
                            guard field + 8 <= fieldEnd else { throw ArchiveError("The archive is damaged.") }
                            defer { field += 8 }
                            return try checked(all.u64(field))
                        }
                        if size == 0xFFFF_FFFF { size = try next64() }
                        if compressed == 0xFFFF_FFFF { compressed = try next64() }
                        if header == 0xFFFF_FFFF { header = try next64() }
                    }
                    extra = fieldEnd
                }

                let raw = String(decoding: all[(offset + 46)..<(offset + 46 + nameLength)], as: UTF8.self)
                let isUnix = all[offset + 5] == 3 || all[offset + 5] == 19
                let mode = isUnix ? UInt16(truncatingIfNeeded: all.u32(offset + 38) >> 16) : 0
                let isDirectory = raw.hasSuffix("/") || mode & 0o170000 == 0o040000
                let path = raw.split(separator: "/", omittingEmptySubsequences: true).filter { $0 != "." }.joined(separator: "/")

                guard !raw.hasPrefix("/"), !raw.contains("\0"), isInside(path) else {
                    throw ArchiveError("The archive tries to write outside its folder.")
                }
                if !path.isEmpty, isDirectory || seen.insert(path).inserted {
                    entries.append(Entry(
                        path: path,
                        isDirectory: isDirectory,
                        isLink: mode & 0o170000 == 0o120000,
                        permissions: mode & 0o777 == 0 ? 0o644 : mode & 0o777,
                        compressedSize: compressed,
                        size: size,
                        method: all.u16(offset + 10),
                        isEncrypted: all.u16(offset + 8) & 1 != 0,
                        crc32: all.u32(offset + 16),
                        headerOffset: header
                    ))
                } else if !path.isEmpty {
                    throw ArchiveError("The archive has two files called \(path).")
                }
                offset = next
            }
            return entries
        }
    }

    private static func checked(_ value: UInt64) throws -> Int {
        guard value < 1 << 48 else { throw ArchiveError("The archive is damaged.") }
        return Int(value)
    }

    /// Whether a path stays inside the folder it starts from, going through any links on the way like the system does.
    /// Each of two links can look fine and still lead out together.
    /// - Parameter links: Where each link leads, by its path in the folder.
    package static func staysInside(_ path: String, links: [String: String]) -> Bool {
        var waiting = Array(path.split(separator: "/").reversed())
        var place: [Substring] = []
        var followed = 0
        while let part = waiting.popLast() {
            if part == "." { continue }
            if part == ".." {
                guard place.popLast() != nil else { return false }
                continue
            }
            place.append(part)
            guard let target = links[place.joined(separator: "/")] else { continue }
            followed += 1
            // The system gives up on ones that go around in circles as well.
            guard followed <= 32, !target.hasPrefix("/") else { return false }
            place.removeLast()
            waiting += target.split(separator: "/").reversed()
        }
        return true
    }

    /// Whether a path stays inside the folder it starts from.
    private static func isInside(_ path: String) -> Bool {
        var depth = 0
        for part in path.split(separator: "/") {
            if part == ".." { depth -= 1 } else if part != "." { depth += 1 }
            if depth < 0 { return false }
        }
        return true
    }
}

extension UnsafeRawBufferPointer {
    func u16(_ offset: Int) -> UInt16 { UInt16(littleEndian: loadUnaligned(fromByteOffset: offset, as: UInt16.self)) }
    func u32(_ offset: Int) -> UInt32 { UInt32(littleEndian: loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
    func u64(_ offset: Int) -> UInt64 { UInt64(littleEndian: loadUnaligned(fromByteOffset: offset, as: UInt64.self)) }
}
