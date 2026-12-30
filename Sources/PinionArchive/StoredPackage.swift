import Foundation

/// An IPA that only exists as a layout: its contents are read from the app's own files as they're
/// asked for. Nothing in it is compressed, so any part can be read without reading what's before it.
public final class StoredPackage: Sendable {
    private enum Content: Sendable {
        case bytes([UInt8])
        case file(URL)
    }

    private struct Part: Sendable {
        let start: Int
        let size: Int
        let content: Content
    }

    public let size: Int
    private let parts: [Part]

    /// - Parameters:
    ///   - folder: The folder that holds `Payload`. Its files must not change while this is in use.
    ///   - digests: What's already known about the files, by their path in `folder`.
    public init(folder: URL, digests: [String: FileDigest] = [:]) throws {
        let items = try Self.list(folder)
        let checksums = Locked<[Int: UInt32]>([:])
        try concurrently(items.count) { index in
            guard case .file(let url) = items[index].content else { return }
            let known = digests[items[index].name]
            let digest = try known?.size == items[index].size ? known! : FileDigest(contentsOf: url)
            checksums.withLock { $0[index] = digest.crc32 }
        }

        var parts: [Part] = []
        var offset = 0
        func add(_ size: Int, _ content: Content) {
            if size > 0 { parts.append(Part(start: offset, size: size, content: content)) }
            offset += size
        }

        var directory: [UInt8] = []
        for (index, item) in items.enumerated() {
            guard item.size < 0xFFFF_FFFF, offset < 0xFFFF_FFFF else {
                throw ArchiveError("Apps over 4 GB aren't supported yet.")
            }
            let crc: UInt32
            switch item.content {
            case .bytes(let bytes): crc = Self.checksum(bytes)
            case .file: crc = checksums.withLock { $0[index]! }
            }
            let name = Array(item.name.utf8)

            // Shared by both headers: version, flags (names are UTF-8), stored, date, checksum, sizes, lengths.
            var common: [UInt8] = []
            common.append16(20)
            common.append16(0x0800)
            common.append16(0)
            common.append32(0x5C21_0000)
            common.append32(crc)
            common.append32(UInt32(item.size))
            common.append32(UInt32(item.size))
            common.append16(UInt16(name.count))
            common.append16(0)

            directory.append32(0x0201_4B50)
            directory.append16(3 << 8 | 20)
            directory += common
            directory.append16(0)
            directory.append16(0)
            directory.append16(0)
            directory.append32(UInt32(item.mode) << 16 | (item.name.hasSuffix("/") ? 0x10 : 0))
            directory.append32(UInt32(offset))
            directory += name

            var header: [UInt8] = []
            header.append32(0x0403_4B50)
            header += common
            header += name
            add(header.count, .bytes(header))
            add(item.size, item.content)
        }

        guard offset < 0xFFFF_FFFF, items.count < 0xFFFF else {
            throw ArchiveError("Apps over 4 GB aren't supported yet.")
        }
        let start = offset
        let length = directory.count
        directory.append32(0x0605_4B50)
        directory.append32(0)
        directory.append16(UInt16(items.count))
        directory.append16(UInt16(items.count))
        directory.append32(UInt32(length))
        directory.append32(UInt32(start))
        directory.append16(0)
        add(directory.count, .bytes(directory))
        self.parts = parts
        size = offset
    }

    /// Reads up to `count` bytes from `offset`.
    public func read(at offset: Int, count: Int) throws -> Data {
        let count = min(count, size - offset)
        guard offset >= 0, count > 0 else { return Data() }
        var low = 0
        var high = parts.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if parts[middle].start <= offset { low = middle } else { high = middle }
        }

        var result = Data(count: count)
        try result.withUnsafeMutableBytes { buffer in
            var done = 0
            var index = low
            while done < count {
                let part = parts[index]
                let skip = offset + done - part.start
                let length = min(part.size - skip, count - done)
                switch part.content {
                case .bytes(let bytes):
                    bytes.withUnsafeBytes { source in
                        (buffer.baseAddress! + done).copyMemory(from: source.baseAddress! + skip, byteCount: length)
                    }
                case .file(let url):
                    let descriptor = try FileIO.open(url, O_RDONLY)
                    defer { close(descriptor) }
                    var read = 0
                    while read < length {
                        let result = pread(descriptor, buffer.baseAddress! + done + read, length - read, off_t(skip + read))
                        if result < 0, errno == EINTR { continue }
                        guard result > 0 else { throw FileIO.failure("read", url) }
                        read += result
                    }
                }
                done += length
                index += 1
            }
        }
        return result
    }

    /// Writes it out as an ordinary IPA.
    public func write(to url: URL) throws {
        let descriptor = try FileIO.open(url, O_WRONLY | O_CREAT | O_TRUNC)
        defer { close(descriptor) }
        var offset = 0
        while offset < size {
            let data = try read(at: offset, count: 1 << 22)
            try data.withUnsafeBytes { try FileIO.write($0, to: descriptor, url) }
            offset += data.count
        }
    }

    // MARK: Listing

    private struct Item: Sendable {
        let name: String
        let mode: UInt16
        let size: Int
        let content: Content
    }

    private static func list(_ folder: URL) throws -> [Item] {
        let files = FileManager.default
        var items: [Item] = []
        for name in try files.subpathsOfDirectory(atPath: folder.path).sorted() {
            let url = folder.appendingPathComponent(name)
            let attributes = try files.attributesOfItem(atPath: url.path)
            let permissions = UInt16(truncatingIfNeeded: (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0o644)
            switch attributes[.type] as? FileAttributeType {
            case .typeDirectory?:
                items.append(Item(name: name + "/", mode: 0o040755, size: 0, content: .bytes([])))
            case .typeSymbolicLink?:
                let target = Array(try files.destinationOfSymbolicLink(atPath: url.path).utf8)
                items.append(Item(name: name, mode: 0o120755, size: target.count, content: .bytes(target)))
            default:
                let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
                items.append(Item(name: name, mode: 0o100000 | permissions, size: size, content: .file(url)))
            }
        }
        return items
    }

    private static func checksum(_ bytes: [UInt8]) -> UInt32 {
        var hasher = DigestHasher()
        bytes.withUnsafeBytes { hasher.update($0) }
        return hasher.finish().crc32
    }
}

extension [UInt8] {
    mutating func append16(_ value: UInt16) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
    mutating func append32(_ value: UInt32) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
}
