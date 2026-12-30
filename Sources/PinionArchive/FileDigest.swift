import CZlib
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Everything the signer and the installer need to know about a file's contents.
/// Worked out once, while the file is unpacked, and reused after that.
public struct FileDigest: Sendable, Equatable {
    public var sha1: Data
    public var sha256: Data
    public var crc32: UInt32
    public var size: Int

    public init(contentsOf url: URL) throws {
        var hasher = DigestHasher()
        try FileIO.read(url) { hasher.update($0) }
        self = hasher.finish()
    }

    init(sha1: Data, sha256: Data, crc32: UInt32, size: Int) {
        self.sha1 = sha1
        self.sha256 = sha256
        self.crc32 = crc32
        self.size = size
    }
}

struct DigestHasher {
    private var sha1 = Insecure.SHA1()
    private var sha256 = SHA256()
    private var crc: UInt = 0
    private var size = 0

    mutating func update(_ bytes: UnsafeRawBufferPointer) {
        guard let base = bytes.baseAddress, !bytes.isEmpty else { return }
        sha1.update(bufferPointer: bytes)
        sha256.update(bufferPointer: bytes)
        crc = UInt(CZlib.crc32(uLong(crc), base.assumingMemoryBound(to: UInt8.self), uInt(bytes.count)))
        size += bytes.count
    }

    func finish() -> FileDigest {
        FileDigest(
            sha1: Data(sha1.finalize()),
            sha256: Data(sha256.finalize()),
            crc32: UInt32(truncatingIfNeeded: crc),
            size: size
        )
    }
}

public struct ArchiveError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
