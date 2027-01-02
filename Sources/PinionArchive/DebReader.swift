import CBzip2
import CZlib
import CZstd
import Foundation

/// A `.deb` package: some details about it, and the files it would put on a jailbroken phone.
public struct DebReader: Sendable {
    /// What it says about itself, such as `Package`, `Name` and `Version`.
    public let fields: [String: String]
    private let files: Data
    /// What its files take up once they're unpacked.
    public let unpackedSize: Int

    public init(url: URL) throws { try self.init(Data(contentsOf: url, options: .alwaysMapped)) }

    init(_ data: Data) throws {
        var parts: [String: Data] = [:]
        // An `ar` archive: a line of text for each file, and then the file.
        guard data.count > 8, data.prefix(8).elementsEqual("!<arch>\n".utf8) else { throw ArchiveError("This isn't a .deb file.") }
        var place = data.startIndex + 8
        while place + 60 <= data.endIndex {
            func field(_ range: Range<Int>) -> String {
                String(decoding: data[(place + range.lowerBound)..<(place + range.upperBound)], as: UTF8.self).trimmingCharacters(in: .whitespaces)
            }
            var name = field(0..<16)
            if name.hasSuffix("/") { name.removeLast() }
            guard let size = Int(field(48..<58)), size >= 0, size <= data.endIndex - place - 60 else { throw ArchiveError("This .deb file is damaged.") }
            var content = data[(place + 60)..<(place + 60 + size)]
            // The way BSD and Apple's tools write it, with the name at the start of the file itself.
            if name.hasPrefix("#1/"), let length = Int(name.dropFirst(3)), length >= 0, length <= size {
                name = String(decoding: content.prefix(length).prefix { $0 != 0 }, as: UTF8.self)
                content = content.dropFirst(length)
            }
            parts[name] = content
            place += 60 + size + size % 2
        }
        func part(_ name: String) throws -> Data {
            guard let (file, data) = parts.first(where: { $0.key == name || $0.key.hasPrefix(name + ".") }) else {
                throw ArchiveError("This .deb file is incomplete.")
            }
            return try Self.unpack(data, kind: (file as NSString).pathExtension)
        }
        files = try part("data.tar")
        var total = 0
        try TarReader.read(files) { entry, content in if entry.kind == .file { total += (content.count / 4096 + 1) * 4096 } }
        unpackedSize = total

        var fields: [String: String] = [:]
        try TarReader.read(part("control.tar")) { entry, content in
            guard (entry.path as NSString).lastPathComponent == "control" else { return }
            var last = ""
            for line in String(decoding: content, as: UTF8.self).split(whereSeparator: \.isNewline) {
                if line.first?.isWhitespace == true {
                    fields[last]? += "\n" + line.trimmingCharacters(in: .whitespaces)
                } else if let colon = line.firstIndex(of: ":") {
                    last = String(line[..<colon])
                    fields[last] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
            }
        }
        self.fields = fields
    }

    /// Unpacks its files into `folder`. Newer packages keep everything under `/var/jb`, which is left out.
    public func extract(to folder: URL, limit: Int = UnpackSize.mod) throws {
        guard unpackedSize <= limit else { throw UnpackSize.tooBig }
        try UnpackSize.checkSpace(for: unpackedSize, in: folder)
        try TarReader.read(files) { entry, content in
            var path = entry.path
            if path.hasPrefix("var/jb/") { path.removeFirst(7) }
            // Links on a jailbroken phone point at places that an app doesn't have.
            guard entry.kind == .file, !path.isEmpty else { return }
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: url)
        }
    }

    // MARK: Compression

    private static func unpack(_ data: Data, kind: String) throws -> Data {
        switch kind {
        case "tar": data
        case "xz": try LZMA.xz(data)
        case "lzma": try LZMA.lzma(data)
        case "gz": try gzip(data)
        case "bz2": try bzip2(data)
        case "zst": try zstd(data)
        default: throw ArchiveError("This .deb file is compressed with .\(kind), which Pinion can't read.")
        }
    }

    private static let damaged = ArchiveError("This .deb file is damaged.")
    /// It's all in memory, and iOS closes an app that takes too much of that.
    static let limit = 1 << 29

    private static func gzip(_ data: Data) throws -> Data {
        var stream = z_stream()
        guard inflateInit2_(&stream, 31, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw damaged }
        defer { inflateEnd(&stream) }
        return try collect(data) { input, output, given, taken in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
            stream.avail_in = uInt(input.count)
            stream.next_out = output.bindMemory(to: UInt8.self).baseAddress
            stream.avail_out = uInt(output.count)
            let status = inflate(&stream, Z_NO_FLUSH)
            guard status == Z_OK || status == Z_STREAM_END || status == Z_BUF_ERROR else { throw damaged }
            given = input.count - Int(stream.avail_in)
            taken = output.count - Int(stream.avail_out)
            return status == Z_STREAM_END
        }
    }

    private static func bzip2(_ data: Data) throws -> Data {
        var stream = bz_stream()
        guard BZ2_bzDecompressInit(&stream, 0, 0) == BZ_OK else { throw damaged }
        defer { BZ2_bzDecompressEnd(&stream) }
        return try collect(data) { input, output, given, taken in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: CChar.self).baseAddress)
            stream.avail_in = UInt32(input.count)
            stream.next_out = output.bindMemory(to: CChar.self).baseAddress
            stream.avail_out = UInt32(output.count)
            let status = BZ2_bzDecompress(&stream)
            guard status == BZ_OK || status == BZ_STREAM_END else { throw damaged }
            given = input.count - Int(stream.avail_in)
            taken = output.count - Int(stream.avail_out)
            return status == BZ_STREAM_END
        }
    }

    private static func zstd(_ data: Data) throws -> Data {
        guard let stream = ZSTD_createDStream() else { throw damaged }
        defer { ZSTD_freeDStream(stream) }
        return try collect(data) { input, output, given, taken in
            var from = ZSTD_inBuffer(src: input.baseAddress, size: input.count, pos: 0)
            var to = ZSTD_outBuffer(dst: output.baseAddress, size: output.count, pos: 0)
            let status = ZSTD_decompressStream(stream, &to, &from)
            guard ZSTD_isError(status) == 0 else { throw damaged }
            (given, taken) = (from.pos, to.pos)
            return status == 0
        }
    }

    /// Feeds all of `data` to `step`, which says how much it used and made, and returns whether that was the end.
    private static func collect(
        _ data: Data,
        _ step: (UnsafeRawBufferPointer, UnsafeMutableRawBufferPointer, inout Int, inout Int) throws -> Bool
    ) throws -> Data {
        var result = Data()
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 1 << 20, alignment: 16)
        defer { buffer.deallocate() }
        try data.withUnsafeBytes { all in
            var place = 0
            while true {
                var given = 0, taken = 0
                let isDone = try step(UnsafeRawBufferPointer(rebasing: all[place..<min(all.count, place + 1 << 30)]), buffer, &given, &taken)
                place += given
                result.append(contentsOf: buffer[..<taken])
                if isDone { return }
                guard result.count <= limit else { throw UnpackSize.tooBig }
                guard given > 0 || taken > 0 else { throw damaged }
            }
        }
        return result
    }
}

enum TarReader {
    enum Kind { case file, folder, other }
    struct Entry {
        var path: String
        var kind: Kind
    }

    static func read(_ data: Data, _ body: (Entry, Data) throws -> Void) throws {
        let damaged = ArchiveError("The archive is damaged.")
        var place = data.startIndex
        var longName: String?
        while place + 512 <= data.endIndex {
            let header = Array(data[place..<(place + 512)])
            if header.allSatisfy({ $0 == 0 }) { return }
            func text(_ range: Range<Int>) -> String { String(decoding: header[range].prefix { $0 != 0 }, as: UTF8.self) }
            func number(_ range: Range<Int>) -> Int? {
                // Big sizes are written as binary, marked by the first bit.
                if header[range.lowerBound] & 0x80 != 0 { return header[range].dropFirst(4).reduce(0) { $0 << 8 | Int($1) } }
                return Int(text(range).trimmingCharacters(in: .whitespaces), radix: 8)
            }
            guard let size = number(124..<136), size >= 0, size <= data.endIndex - place - 512 else { throw damaged }
            let content = data[(place + 512)..<(place + 512 + size)]
            place += 512 + (size + 511) / 512 * 512

            switch header[156] {
            case UInt8(ascii: "L"): // A name too long for the header, for the entry after this one
                longName = String(decoding: content.prefix { $0 != 0 }, as: UTF8.self)
            case UInt8(ascii: "x"):
                longName = path(in: content) ?? longName
            case UInt8(ascii: "K"), UInt8(ascii: "g"):
                break
            case let kind:
                var path = longName ?? text(0..<100)
                let isPOSIX = header[257..<263].elementsEqual("ustar\0".utf8)
                if longName == nil, isPOSIX, case let prefix = text(345..<500), !prefix.isEmpty { path = prefix + "/" + path }
                longName = nil
                let parts = path.split(separator: "/").filter { $0 != "." }
                guard !parts.contains("..") else { throw ArchiveError("\(path) is outside the archive.") }
                let isFile = kind == 0 || kind == UInt8(ascii: "0")
                try body(Entry(path: parts.joined(separator: "/"), kind: isFile ? .file : kind == UInt8(ascii: "5") ? .folder : .other), content)
            }
        }
    }

    /// The path in a list of `length key=value` lines.
    private static func path(in content: Data) -> String? {
        var place = content.startIndex
        while place < content.endIndex, let space = content[place...].firstIndex(of: 0x20) {
            guard let length = Int(String(decoding: content[place..<space], as: UTF8.self)), length > space - place + 1, length <= content.endIndex - place else { return nil }
            let line = String(decoding: content[(space + 1)..<(place + length - 1)], as: UTF8.self)
            if line.hasPrefix("path=") { return String(line.dropFirst(5)) }
            place += length
        }
        return nil
    }
}
