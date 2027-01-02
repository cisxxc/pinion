import Foundation
import PinionArchive

/// An executable, library or extension for one kind of processor.
struct MachO {
    static let arm64: UInt32 = 0x0100_000C
    static let arm64_32: UInt32 = 0x0200_000C

    private(set) var header: [UInt8]
    let fileSize: Int
    let fileType: UInt32
    let isEncrypted: Bool
    /// Where the part that's signed ends, and the signature starts.
    let codeLimit: Int
    let textOffset: UInt64
    let textSize: UInt64
    /// An Info.plist kept inside the binary, as command line tools and some libraries have.
    let embeddedInfo: Range<Int>?
    let signature: Range<Int>?

    private let signatureCommand: Int?
    private let linkedit: Int
    private let commandsEnd: Int
    private let firstSection: Int

    var isMainExecutable: Bool { fileType == 2 }

    /// Whether a file starts the way a Mach-O does, without reading all of it.
    static func isMachO(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let start = try? handle.read(upToCount: 8), start.count == 8 else { return false }
        let bytes = Array(start)
        switch bytes.u32(0) {
        case 0xFEED_FACF, 0xFEED_FACE: return true
        // Java classes start the same way as universal binaries, but have a version where the count is.
        case 0xBEBA_FECA, 0xBFBA_FECA: return bytes.u32(4).byteSwapped < 20
        default: return false
        }
    }

    init(url: URL) throws {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        let name = url.lastPathComponent
        func broken() -> SigningError { SigningError("\(name) isn't an app binary that can be signed.") }

        guard data.count >= 32 else { throw broken() }
        let start = Array(data.prefix(32))
        // 32-bit watch apps have a smaller header but the same commands.
        let is64 = start.u32(0) == 0xFEED_FACF
        guard is64 || start.u32(0) == 0xFEED_FACE else { throw broken() }
        let headerSize = is64 ? 32 : 28
        let commandCount = Int(start.u32(16))
        commandsEnd = headerSize + Int(start.u32(20))
        // Room for one more command, in case there's no signature yet.
        guard commandsEnd + 16 <= data.count else { throw broken() }
        header = Array(data.prefix(commandsEnd + 16))
        fileSize = data.count
        fileType = start.u32(12)

        var signatureCommand: Int?
        var signature: Range<Int>?
        var linkedit: Int?
        var linkeditStart = 0
        var linkeditEnd = 0
        var firstSection = Int.max
        var encrypted = false
        var info: Range<Int>?
        var textOffset: UInt64 = 0
        var textSize: UInt64 = 0

        var offset = headerSize
        for _ in 0..<commandCount {
            guard offset + 8 <= commandsEnd else { throw broken() }
            let command = header.u32(offset)
            let size = Int(header.u32(offset + 4))
            guard size >= 8, offset + size <= commandsEnd else { throw broken() }
            switch command {
            case 0x19, 0x01: // LC_SEGMENT_64, LC_SEGMENT
                let wide = command == 0x19
                guard size >= (wide ? 72 : 56) else { throw broken() }
                let segment = Self.name(header, offset + 8)
                let fileOffset = wide ? header.u64(offset + 40) : UInt64(header.u32(offset + 32))
                let segmentSize = wide ? header.u64(offset + 48) : UInt64(header.u32(offset + 36))
                guard fileOffset <= UInt64(data.count), segmentSize <= UInt64(data.count) - fileOffset else { throw broken() }
                if segment == "__LINKEDIT" {
                    linkedit = offset
                    linkeditStart = Int(fileOffset)
                    linkeditEnd = Int(fileOffset + segmentSize)
                }
                if segment == "__TEXT" {
                    textOffset = fileOffset
                    textSize = segmentSize
                }
                let sections = Int(header.u32(offset + (wide ? 64 : 48)))
                let sectionSize = wide ? 80 : 68
                guard size >= (wide ? 72 : 56) + sections * sectionSize else { throw broken() }
                for index in 0..<sections {
                    let section = offset + (wide ? 72 : 56) + index * sectionSize
                    let position = Int(header.u32(section + (wide ? 48 : 40)))
                    let length = wide ? Int(clamping: header.u64(section + 40)) : Int(header.u32(section + 36))
                    if position > 0 { firstSection = min(firstSection, position) }
                    if Self.name(header, section) == "__info_plist", position <= data.count, length <= data.count - position {
                        info = position..<(position + length)
                    }
                }
            case 0x1D: // LC_CODE_SIGNATURE
                guard size >= 16 else { throw broken() }
                signatureCommand = offset
                let position = Int(header.u32(offset + 8))
                let end = position + Int(header.u32(offset + 12))
                guard position <= data.count, end <= data.count else { throw broken() }
                signature = position..<end
            case 0x21, 0x2C: // LC_ENCRYPTION_INFO, LC_ENCRYPTION_INFO_64
                guard size >= 20 else { throw broken() }
                if header.u32(offset + 16) != 0 { encrypted = true }
            default:
                break
            }
            offset += size
        }

        guard let linkedit else { throw broken() }
        self.linkedit = linkedit
        self.signatureCommand = signatureCommand
        self.signature = signature
        self.firstSection = firstSection
        self.textOffset = textOffset
        self.textSize = textSize
        isEncrypted = encrypted
        embeddedInfo = info
        codeLimit = signature?.lowerBound ?? linkeditEnd.rounded(upTo: 16)

        // The signature goes at the end of that segment, whose size would be less than nothing otherwise.
        guard codeLimit >= linkeditStart else { throw broken() }
        guard codeLimit < 0xF000_0000 else { throw SigningError("\(name) is too big to sign.") }
        if signatureCommand == nil, firstSection < commandsEnd + 16 {
            throw SigningError("\(name) has no room for a signature.")
        }
    }

    /// Points the header at a signature of `size` bytes that starts at `codeLimit`.
    mutating func reserveSignature(_ size: Int) {
        let is64 = header.u32(0) == 0xFEED_FACF
        var command = commandsEnd
        if let signatureCommand {
            command = signatureCommand
        } else {
            header.set(header.u32(16) + 1, at: 16)
            header.set(header.u32(20) + 16, at: 20)
            header.set(UInt32(0x1D), at: command)
            header.set(UInt32(16), at: command + 4)
        }
        header.set(UInt32(codeLimit), at: command + 8)
        header.set(UInt32(size), at: command + 12)

        // The last segment holds the signature, so it has to end where the signature does.
        if is64 {
            let length = codeLimit + size - Int(header.u64(linkedit + 40))
            header.set(UInt64(length), at: linkedit + 48)
            header.set(UInt64(length.rounded(upTo: 0x4000)), at: linkedit + 32)
        } else {
            let length = codeLimit + size - Int(header.u32(linkedit + 32))
            header.set(UInt32(length), at: linkedit + 36)
            header.set(UInt32(length.rounded(upTo: 0x4000)), at: linkedit + 28)
        }
    }

    // MARK: Libraries

    struct Library: Equatable {
        var path: String
        /// The app opens without it.
        var isOptional: Bool
    }

    /// The commands that load a library: plain, weak, re-exported, lazy and upward.
    private static let loads: Set<UInt32> = [0x0C, 0x8000_0018, 0x8000_001F, 0x20, 0x8000_0023]

    /// What the binary loads when it starts.
    static func libraries(of url: URL) throws -> [Library] {
        try MachO(url: url).commands.compactMap { command in
            guard loads.contains(command.u32(0)), let path = libraryPath(command) else { return nil }
            return Library(path: path, isOptional: command.u32(0) == 0x8000_0018)
        }
    }

    /// Has the binary load more libraries, or the same ones from somewhere else.
    /// - Parameter rename: Gives the new path of a library, or nothing to leave it alone.
    static func changeLibraries(of url: URL, adding: [String] = [], rename: (String) -> String? = { _ in nil }) throws {
        let binary = try MachO(url: url)
        let original = binary.commands
        var commands = original
        for index in commands.indices where loads.contains(commands[index].u32(0)) {
            guard let path = libraryPath(commands[index]), let new = rename(path), new != path else { continue }
            commands[index] = library(new, like: commands[index])
        }
        var present = Set(commands.filter { loads.contains($0.u32(0)) }.compactMap(libraryPath))
        // At the end, as the app refers to the ones it has by their place in the list. They're optional, so
        // that one that's missing can't stop the app from opening.
        for path in adding where present.insert(path).inserted {
            var command = [UInt8](repeating: 0, count: 24)
            command.set(UInt32(0x8000_0018), at: 0)
            command.set(UInt32(2), at: 12)
            commands.append(library(path, like: command))
        }
        guard commands != original else { return }

        let headerSize = binary.header.u32(0) == 0xFEED_FACF ? 32 : 28
        let size = commands.reduce(0) { $0 + $1.count }
        // Leaves space for the signature's own command too, if there isn't one yet.
        guard headerSize + size + (binary.signatureCommand == nil ? 16 : 0) <= binary.firstSection else {
            throw SigningError("\(url.lastPathComponent) has no room to load a mod.")
        }
        var header = Array(binary.header.prefix(headerSize))
        header.set(UInt32(commands.count), at: 16)
        header.set(UInt32(size), at: 20)
        header += commands.joined()
        // Whatever is left of a longer list has to go.
        header += [UInt8](repeating: 0, count: max(0, binary.commandsEnd - header.count))
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        try file.write(contentsOf: Data(header))
    }

    /// Where a binary says which SDK it was built with: LC_BUILD_VERSION, or LC_VERSION_MIN_IPHONEOS in older ones.
    private var sdkOffset: Int? {
        var offset = header.u32(0) == 0xFEED_FACF ? 32 : 28
        for command in commands {
            if command.u32(0) == 0x32, command.count >= 20 { return offset + 16 }
            if command.u32(0) == 0x25, command.count >= 16 { return offset + 12 }
            offset += command.count
        }
        return nil
    }

    /// Such as "26.2".
    var sdk: String? {
        guard let sdkOffset, case let value = header.u32(sdkOffset), value != 0 else { return nil }
        return "\(value >> 16).\((value >> 8) & 0xFF)"
    }

    /// Says that the binary was built for another iOS than it was, if the one it was built for calls for it.
    static func changeSDK(of url: URL, to version: UInt32, if isWanted: (UInt32) -> Bool) throws {
        let binary = try MachO(url: url)
        guard let offset = binary.sdkOffset, isWanted(binary.header.u32(offset)) else { return }
        var value = [UInt8](repeating: 0, count: 4)
        value.set(version, at: 0)
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        try file.seek(toOffset: UInt64(offset))
        try file.write(contentsOf: Data(value))
    }

    private var commands: [[UInt8]] {
        var offset = header.u32(0) == 0xFEED_FACF ? 32 : 28
        return (0..<header.u32(16)).map { _ in
            let size = Int(header.u32(offset + 4))
            defer { offset += size }
            return Array(header[offset..<(offset + size)])
        }
    }

    /// Lets a binary open without some of the libraries it loads. They stay in its list, as it refers to the others by their place in that.
    /// - Returns: Whether anything changed.
    @discardableResult
    static func makeOptional(in url: URL, _ matches: (String) -> Bool) throws -> Bool {
        let binary = try MachO(url: url)
        var offset = binary.header.u32(0) == 0xFEED_FACF ? 32 : 28
        var places: [Int] = []
        for command in binary.commands {
            if command.u32(0) == 0x0C, let path = libraryPath(command), matches(path) { places.append(offset) }
            offset += command.count
        }
        guard !places.isEmpty else { return false }
        var value = [UInt8](repeating: 0, count: 4)
        value.set(UInt32(0x8000_0018), at: 0)
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        for place in places {
            try file.seek(toOffset: UInt64(place))
            try file.write(contentsOf: Data(value))
        }
        return true
    }

    private static func libraryPath(_ command: [UInt8]) -> String? {
        guard command.count >= 24, case let start = Int(command.u32(8)), start >= 24, start < command.count else { return nil }
        return String(decoding: command[start...].prefix { $0 != 0 }, as: UTF8.self)
    }

    private static func library(_ path: String, like command: [UInt8]) -> [UInt8] {
        var result = Array(command.prefix(24)) + Array(path.utf8) + [0]
        result += [UInt8](repeating: 0, count: result.count.rounded(upTo: 8) - result.count)
        result.set(UInt32(24), at: 8)
        result.set(UInt32(result.count), at: 4)
        return result
    }

    /// Whether it only runs in Apple's own apps.
    static func isARM64e(_ url: URL) throws -> Bool {
        let header = try MachO(url: url).header
        return header.u32(4) == arm64 && header.u32(8) & 0xFF == 2
    }

    /// What the binary was allowed to do when it was last signed.
    static func entitlements(of url: URL) -> [String: Any] {
        guard
            let binary = try? MachO(url: url), let range = binary.signature,
            let data = try? Data(contentsOf: url, options: .alwaysMapped)
        else { return [:] }
        let bytes = Array(data[range])
        guard bytes.count >= 12, bytes.u32(0).byteSwapped == 0xFADE_0CC0 else { return [:] }
        for index in 0..<min(Int(bytes.u32(8).byteSwapped), (bytes.count - 12) / 8) {
            guard bytes.u32(12 + index * 8).byteSwapped == 5 else { continue }
            let start = Int(bytes.u32(16 + index * 8).byteSwapped)
            guard start + 8 <= bytes.count else { return [:] }
            let end = start + Int(bytes.u32(start + 4).byteSwapped)
            guard end <= bytes.count, end >= start + 8 else { return [:] }
            let plist = Data(bytes[(start + 8)..<end])
            return (try? PropertyListSerialization.propertyList(from: plist, format: nil)) as? [String: Any] ?? [:]
        }
        return [:]
    }

    /// Reduces a universal binary to the one part an iPhone runs.
    /// - Returns: Whether the file was changed.
    @discardableResult
    static func thin(_ url: URL) throws -> Bool {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        guard data.count >= 8 else { return false }
        let start = Array(data.prefix(min(data.count, 8 + 20 * 32)))
        let magic = start.u32(0).byteSwapped
        guard magic == 0xCAFE_BABE || magic == 0xCAFE_BABF else { return false }
        let wide = magic == 0xCAFE_BABF
        let entrySize = wide ? 32 : 20
        var slices: [(rank: Int, range: Range<Int>)] = []
        for index in 0..<min(Int(start.u32(4).byteSwapped), 20) {
            let entry = 8 + index * entrySize
            guard entry + entrySize <= start.count else { break }
            let offset = wide ? Int(clamping: start.u64(entry + 8).byteSwapped) : Int(start.u32(entry + 8).byteSwapped)
            let size = wide ? Int(clamping: start.u64(entry + 16).byteSwapped) : Int(start.u32(entry + 12).byteSwapped)
            let (end, overflow) = offset.addingReportingOverflow(size)
            guard !overflow, end <= data.count else { continue }
            let subtype = start.u32(entry + 4).byteSwapped & 0xFF
            switch (start.u32(entry).byteSwapped, subtype) {
            // arm64e comes second: iOS only runs it in Apple's own apps.
            case (arm64, 2): slices.append((1, offset..<end))
            case (arm64, _): slices.append((0, offset..<end))
            case (arm64_32, _): slices.append((2, offset..<end))
            default: break
            }
        }
        guard let best = slices.min(by: { $0.rank < $1.rank }) else {
            throw SigningError("\(url.lastPathComponent) isn't made for iPhone or iPad.")
        }
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions]
        // Written beside it and swapped in, as the original is still being read from.
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)")
        try data[best.range].write(to: temporary)
        if let mode { try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: temporary.path) }
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: temporary, to: url)
        return true
    }

    private static func name(_ bytes: [UInt8], _ offset: Int) -> String {
        String(decoding: bytes[offset..<(offset + 16)].prefix { $0 != 0 }, as: UTF8.self)
    }
}
