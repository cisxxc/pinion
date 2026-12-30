#if canImport(CryptoKit)
import CommonCrypto
import CryptoKit
#else
import _CryptoExtras
import Crypto
#endif
import Foundation

/// A file that can only be opened with its password.
///
/// It starts with a few bytes that say what it is, a random salt and how much work turning the password into a
/// key takes. After that come pieces of a megabyte, each sealed with AES-GCM. A piece's number and whether it's
/// the last are part of its seal, so none can be changed, moved or left out without it being noticed.
public enum SealedFile {
    public struct WrongPassword: LocalizedError {
        public init() {}
        public var errorDescription: String? { "That isn't the right password, or the file is damaged." }
    }

    private static let mark = Data("PINION\u{1}\n".utf8)
    private static let piece = 1 << 20
    private static let headerSize = 28
    /// What OWASP recommends for PBKDF2 with SHA-256.
    private static let rounds: UInt32 = 600_000

    public static func isSealed(_ url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        return (try? file.read(upToCount: mark.count)) == mark
    }

    public static func seal(_ source: URL, to destination: URL, password: String) throws {
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        let header = mark + salt + bytes(rounds)
        let key = try key(password, salt: salt, rounds: rounds)

        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        FileManager.default.createFile(atPath: destination.path, contents: header)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        try output.seekToEnd()

        var number: UInt32 = 0
        var next = try input.read(upToCount: piece) ?? Data()
        while true {
            let current = next
            next = try input.read(upToCount: piece) ?? Data()
            let isLast = next.isEmpty
            let box = try AES.GCM.seal(current, using: key, nonce: nonce(number), authenticating: header + [isLast ? 1 : 0])
            try output.write(contentsOf: box.ciphertext + box.tag)
            if isLast { return }
            number += 1
        }
    }

    public static func open(_ source: URL, to destination: URL, password: String) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        guard let header = try input.read(upToCount: headerSize), header.count == headerSize, header.starts(with: mark) else { throw WrongPassword() }
        let rounds = header.suffix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        // A made-up file could otherwise keep the phone busy for hours.
        guard (100_000...10_000_000).contains(rounds) else { throw WrongPassword() }
        let key = try key(password, salt: header[8..<24], rounds: rounds)

        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        do {
            var number: UInt32 = 0
            var next = try input.read(upToCount: piece + 16) ?? Data()
            while true {
                let current = next
                next = try input.read(upToCount: piece + 16) ?? Data()
                let isLast = next.isEmpty
                guard current.count >= 16 else { throw WrongPassword() }
                let box = try AES.GCM.SealedBox(nonce: nonce(number), ciphertext: current.dropLast(16), tag: current.suffix(16))
                try output.write(contentsOf: AES.GCM.open(box, using: key, authenticating: header + [isLast ? 1 : 0]))
                if isLast { return }
                number += 1
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error is CocoaError ? error : WrongPassword()
        }
    }

    /// Every file has a key of its own, thanks to the salt, so counting is enough to never use one twice.
    private static func nonce(_ number: UInt32) throws -> AES.GCM.Nonce { try AES.GCM.Nonce(data: Data(count: 8) + bytes(number)) }

    private static func bytes(_ number: UInt32) -> Data { Data((0..<4).map { UInt8(truncatingIfNeeded: number >> (24 - 8 * $0)) }) }

    private static func key(_ password: String, salt: Data, rounds: UInt32) throws -> SymmetricKey {
        // The same letters can be stored in more than one way, depending on the keyboard.
        let password = Data(password.precomposedStringWithCanonicalMapping.utf8)
        #if canImport(CryptoKit)
        var key = [UInt8](repeating: 0, count: 32)
        let status = password.withUnsafeBytes { password in
            [UInt8](salt).withUnsafeBufferPointer { salt in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2), password.bindMemory(to: CChar.self).baseAddress, password.count,
                    salt.baseAddress, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &key, key.count
                )
            }
        }
        guard status == kCCSuccess else { throw WrongPassword() }
        return SymmetricKey(data: key)
        #else
        return try KDF.Insecure.PBKDF2.deriveKey(from: password, salt: [UInt8](salt), using: .sha256, outputByteCount: 32, rounds: Int(rounds))
        #endif
    }
}
