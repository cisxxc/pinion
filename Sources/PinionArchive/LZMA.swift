import Foundation

/// Unpacks LZMA, in both of the wrappers it comes in: `.xz`, and the older `.lzma`.
///
/// Apple's Compression framework only reads the first, and older mods use the second.
enum LZMA {
    static func xz(_ data: Data) throws -> Data { try unpack(data) { try $0.xz() } }
    static func lzma(_ data: Data) throws -> Data { try unpack(data) { try $0.lzma() } }

    private static func unpack(_ data: Data, _ run: (Decoder) throws -> Void) throws -> Data {
        try data.withUnsafeBytes { bytes in
            let decoder = Decoder(bytes.bindMemory(to: UInt8.self))
            try run(decoder)
            return decoder.takeOutput()
        }
    }
}

private final class Decoder {
    // Where each kind of probability starts in the one table that holds them all.
    private enum At {
        static let isMatch = 0
        static let isRep = isMatch + 12 << 4
        static let isRepG0 = isRep + 12
        static let isRepG1 = isRepG0 + 12
        static let isRepG2 = isRepG1 + 12
        static let isRep0Long = isRepG2 + 12
        static let slot = isRep0Long + 12 << 4
        static let special = slot + 4 << 6
        static let align = special + 128
        static let length = align + 16
        static let repLength = length + lengthSize
        static let literal = repLength + lengthSize
        static let lengthSize = 2 + 16 << 3 + 16 << 3 + 256
    }

    private let input: UnsafeBufferPointer<UInt8>
    private var place = 0
    private var inputEnd = 0

    private var output: UnsafeMutablePointer<UInt8>
    private var capacity: Int
    private var count = 0
    private var dictionaryStart = 0

    private var probabilities: UnsafeMutablePointer<UInt16>
    private let tableSize = At.literal + 0x300 << 4
    private var range: UInt32 = 0
    private var code: UInt32 = 0

    private var state = 0
    private var rep0 = 0, rep1 = 0, rep2 = 0, rep3 = 0
    private var lc = 0, literalMask = 0, positionMask = 0

    /// More than any mod needs, so a damaged file can't use up all the memory.
    private static let limit = DebReader.limit

    init(_ input: UnsafeBufferPointer<UInt8>) {
        self.input = input
        capacity = min(max(1 << 16, input.count * 4), Self.limit)
        output = malloc(capacity)!.assumingMemoryBound(to: UInt8.self)
        probabilities = .allocate(capacity: tableSize)
        probabilities.initialize(repeating: 1024, count: tableSize)
    }

    deinit {
        free(output)
        probabilities.deallocate()
    }

    /// Hands over what there is, as a copy would take twice the memory.
    func takeOutput() -> Data {
        defer { (output, capacity, count) = (malloc(1)!.assumingMemoryBound(to: UInt8.self), 1, 0) }
        return Data(bytesNoCopy: output, count: count, deallocator: .free)
    }

    private var damaged: ArchiveError { ArchiveError("The compressed data is damaged.") }

    private func room(for more: Int) throws {
        guard count + more > capacity else { return }
        guard count + more <= Self.limit else { throw UnpackSize.tooBig }
        capacity = min(max(capacity * 2, count + more), Self.limit)
        guard let larger = realloc(output, capacity) else { throw ArchiveError("There isn't enough memory to unpack this file.") }
        output = larger.assumingMemoryBound(to: UInt8.self)
    }

    // MARK: Wrappers

    private func byte() throws -> UInt8 {
        guard place < input.count else { throw damaged }
        defer { place += 1 }
        return input[place]
    }

    private func bigEndian16() throws -> Int { try Int(byte()) << 8 | Int(byte()) }

    private func variable() throws -> Int {
        var value = 0
        for shift in stride(from: 0, to: 56, by: 7) {
            let next = try byte()
            value |= Int(next & 0x7F) << shift
            if next & 0x80 == 0 { return value }
        }
        throw damaged
    }

    func lzma() throws {
        try setProperties(byte())
        for _ in 0..<4 { _ = try byte() }
        var size: UInt64 = 0
        for shift in stride(from: 0, to: 64, by: 8) { size |= try UInt64(byte()) << UInt64(shift) }
        inputEnd = input.count
        try startRange()
        if size == .max {
            try decode(until: nil)
        } else {
            guard size <= UInt64(Self.limit) else { throw damaged }
            try decode(until: Int(size))
        }
    }

    func xz() throws {
        guard input.count > 32, input.starts(with: [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]) else { throw damaged }
        let checkSize: Int
        switch input[7] & 0x0F {
        case 0: checkSize = 0
        case 1: checkSize = 4
        case 4: checkSize = 8
        case 10: checkSize = 32
        default: throw damaged
        }
        place = 12
        while true {
            let start = place
            let headerSize = try Int(byte()) * 4
            // The index comes after the last block, and starts with a zero.
            if headerSize == 0 { return }
            let flags = try byte()
            if flags & 0x40 != 0 { _ = try variable() }
            if flags & 0x80 != 0 { _ = try variable() }
            guard flags & 3 == 0, try variable() == 0x21 else { throw ArchiveError("This file is compressed in a way that Pinion can't read.") }
            place = start + headerSize + 4
            try lzma2()
            place = (place + 3) & ~3
            place += checkSize
        }
    }

    private func lzma2() throws {
        while true {
            let control = try byte()
            switch control {
            case 0: return
            case 1, 2:
                if control == 1 { dictionaryStart = count }
                let size = try bigEndian16() + 1
                guard place + size <= input.count else { throw damaged }
                try room(for: size)
                memcpy(output + count, input.baseAddress! + place, size)
                count += size
                place += size
            case 0x80...:
                let size = try Int(control & 0x1F) << 16 + bigEndian16() + 1
                let packed = try bigEndian16() + 1
                let reset = control >> 5 & 3
                if reset == 3 { dictionaryStart = count }
                if reset >= 2 { try setProperties(byte()) }
                if reset >= 1 { resetState() }
                inputEnd = place + packed
                guard inputEnd <= input.count else { throw damaged }
                try startRange()
                try decode(until: count + size)
                place = inputEnd
            default: throw damaged
            }
        }
    }

    // MARK: Decoding

    private func setProperties(_ value: UInt8) throws {
        guard value < 225 else { throw damaged }
        lc = Int(value) % 9
        let rest = Int(value) / 9
        literalMask = 1 << (rest % 5) - 1
        positionMask = 1 << (rest / 5) - 1
        guard lc + rest % 5 <= 4 else { throw ArchiveError("This file is compressed in a way that Pinion can't read.") }
        resetState()
    }

    private func resetState() {
        state = 0
        (rep0, rep1, rep2, rep3) = (0, 0, 0, 0)
        probabilities.update(repeating: 1024, count: tableSize)
    }

    private func startRange() throws {
        guard place + 5 <= inputEnd, input[place] == 0 else { throw damaged }
        range = .max
        code = 0
        for index in 1...4 { code = code << 8 | UInt32(input[place + index]) }
        place += 5
    }

    @inline(__always) private func normalize() {
        if range < 1 << 24 {
            range <<= 8
            // Running past the end gives zeros, and is noticed once the symbol is done.
            code = code << 8 | (place < inputEnd ? UInt32(input[place]) : 0)
            place += 1
        }
    }

    @inline(__always) private func bit(_ index: Int) -> Int {
        normalize()
        let probability = UInt32(probabilities[index])
        let bound = (range >> 11) &* probability
        if code < bound {
            range = bound
            probabilities[index] = UInt16(probability + (2048 - probability) >> 5)
            return 0
        }
        range -= bound
        code -= bound
        probabilities[index] = UInt16(probability - probability >> 5)
        return 1
    }

    @inline(__always) private func tree(_ start: Int, bits: Int) -> Int {
        var symbol = 1
        for _ in 0..<bits { symbol = symbol << 1 | bit(start + symbol) }
        return symbol - 1 << bits
    }

    private func reverseTree(_ start: Int, bits: Int) -> Int {
        var symbol = 1, value = 0
        for index in 0..<bits {
            let next = bit(start + symbol)
            symbol = symbol << 1 | next
            value |= next << index
        }
        return value
    }

    private func direct(_ bits: Int) -> Int {
        var value = 0
        for _ in 0..<bits {
            normalize()
            range >>= 1
            let next = code >= range
            if next { code -= range }
            value = value << 1 | (next ? 1 : 0)
        }
        return value
    }

    private func length(_ start: Int, _ position: Int) -> Int {
        if bit(start) == 0 { return 2 + tree(start + 2 + position << 3, bits: 3) }
        if bit(start + 1) == 0 { return 10 + tree(start + 130 + position << 3, bits: 3) }
        return 18 + tree(start + 258, bits: 8)
    }

    /// - Parameter end: How much output to stop at, or nothing if the data marks its own end.
    private func decode(until end: Int?) throws {
        while count != end {
            guard place <= inputEnd + 4 else { throw damaged }
            let position = (count - dictionaryStart) & positionMask
            if bit(At.isMatch + state << 4 + position) == 0 {
                try room(for: 1)
                literal()
                continue
            }
            var size: Int
            if bit(At.isRep + state) == 0 {
                (rep3, rep2, rep1) = (rep2, rep1, rep0)
                size = length(At.length, position)
                state = state < 7 ? 7 : 10
                let slot = tree(At.slot + min(size - 2, 3) << 6, bits: 6)
                if slot < 4 {
                    rep0 = slot
                } else {
                    let bits = slot >> 1 - 1
                    rep0 = (2 | slot & 1) << bits
                    if slot < 14 {
                        rep0 += reverseTree(At.special + rep0 - slot, bits: bits)
                    } else {
                        rep0 += direct(bits - 4) << 4 + reverseTree(At.align, bits: 4)
                        if rep0 == 0xFFFF_FFFF {
                            guard end == nil else { throw damaged }
                            return
                        }
                    }
                }
            } else {
                guard count > dictionaryStart else { throw damaged }
                if bit(At.isRepG0 + state) == 0 {
                    if bit(At.isRep0Long + state << 4 + position) == 0 {
                        guard rep0 < count - dictionaryStart else { throw damaged }
                        state = state < 7 ? 9 : 11
                        try room(for: 1)
                        output[count] = output[count - rep0 - 1]
                        count += 1
                        continue
                    }
                } else {
                    let distance: Int
                    if bit(At.isRepG1 + state) == 0 {
                        distance = rep1
                    } else {
                        if bit(At.isRepG2 + state) == 0 {
                            distance = rep2
                        } else {
                            distance = rep3
                            rep3 = rep2
                        }
                        rep2 = rep1
                    }
                    rep1 = rep0
                    rep0 = distance
                }
                size = length(At.repLength, position)
                state = state < 7 ? 8 : 11
            }
            guard rep0 < count - dictionaryStart else { throw damaged }
            if let end {
                guard size <= end - count else { throw damaged }
            }
            try room(for: size)
            // One at a time, as a match may run into what it's writing.
            let target = output + count, source = target - rep0 - 1
            for index in 0..<size { target[index] = source[index] }
            count += size
        }
    }

    @inline(__always) private func literal() {
        let previous = count > dictionaryStart ? Int(output[count - 1]) : 0
        let context = ((count - dictionaryStart) & literalMask) << lc + previous >> (8 - lc)
        let start = At.literal + 0x300 * context
        var symbol = 1
        if state >= 7, rep0 < count - dictionaryStart {
            var match = Int(output[count - rep0 - 1])
            repeat {
                let matchBit = match >> 7 & 1
                match <<= 1
                let next = bit(start + (1 + matchBit) << 8 + symbol)
                symbol = symbol << 1 | next
                if matchBit != next { break }
            } while symbol < 0x100
        }
        while symbol < 0x100 { symbol = symbol << 1 | bit(start + symbol) }
        output[count] = UInt8(truncatingIfNeeded: symbol)
        count += 1
        state = state < 4 ? 0 : state < 10 ? state - 3 : state - 6
    }
}
