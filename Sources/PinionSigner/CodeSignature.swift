import Foundation
import PinionArchive
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Signs one binary: hashes every page of it, then signs the list of hashes.
struct CodeSignature {
    var identifier: String
    var teamID: String
    var infoPlist: Data?
    var resources: Data?
    /// Only for apps and extensions. Libraries don't have any.
    var entitlements: [String: Any]?
    let identity: any SigningIdentity
    let date: Date

    static let pageSize = 4096

    func sign(_ url: URL) throws {
        var binary = try MachO(url: url)
        guard !binary.isEncrypted else {
            throw SigningError("\(url.lastPathComponent) is still encrypted by the App Store, so it can't be signed.")
        }

        let requirements = requirementsBlob()
        var blobs: [(slot: UInt32, bytes: [UInt8])] = [(2, requirements)]
        var special: [UInt32: [UInt8]] = [2: Self.hash(requirements)]
        if let infoPlist {
            special[1] = Self.hash(infoPlist)
        } else if let range = binary.embeddedInfo {
            special[1] = Self.hash(try Data(contentsOf: url, options: .alwaysMapped)[range])
        }
        if let resources { special[3] = Self.hash(resources) }
        var executableFlags: UInt64 = binary.isMainExecutable ? 1 : 0
        if let entitlements, binary.isMainExecutable {
            let xml = Self.blob(0xFADE_7171, try Entitlements.xml(entitlements))
            let der = Self.blob(0xFADE_7172, try Entitlements.der(entitlements))
            special[5] = Self.hash(xml)
            special[7] = Self.hash(der)
            blobs += [(5, xml), (7, der)]
            // Lets a debugger add code, which goes with permission to be debugged.
            if entitlements["get-task-allow"] as? Bool == true { executableFlags |= 0x10 }
        }

        // The header says how long the signature is, and the header is itself signed. So its
        // length has to be settled first, with room to spare for the part that isn't known yet.
        let pages = binary.codeLimit.rounded(upTo: Self.pageSize) / Self.pageSize
        let slots = Int(special.keys.max() ?? 0)
        let directorySize = 88 + identifier.utf8.count + 1 + teamID.utf8.count + 1 + (slots + pages) * 32
        let messageRoom = 4096 + ([identity.certificate] + identity.chain).reduce(0) { $0 + $1.der.count }
        let fixed = 12 + (blobs.count + 2) * 8 + directorySize + blobs.reduce(0) { $0 + $1.bytes.count }
        let total = (fixed + 8 + messageRoom).rounded(upTo: 16)
        binary.reserveSignature(total)

        let descriptor = try FileIO.open(url, O_RDWR)
        defer { close(descriptor) }
        try FileIO.write(binary.header, to: descriptor, at: 0, url)
        guard ftruncate(descriptor, off_t(binary.codeLimit)) == 0 else { throw FileIO.failure("resize", url) }

        var directory: [UInt8] = []
        directory.reserveCapacity(directorySize)
        let identifierOffset = 88
        let teamOffset = identifierOffset + identifier.utf8.count + 1
        let hashOffset = teamOffset + teamID.utf8.count + 1 + slots * 32
        directory.appendBE(UInt32(0xFADE_0C02))
        directory.appendBE(UInt32(directorySize))
        directory.appendBE(UInt32(0x20400))
        directory.appendBE(UInt32(0)) // flags
        directory.appendBE(UInt32(hashOffset))
        directory.appendBE(UInt32(identifierOffset))
        directory.appendBE(UInt32(slots))
        directory.appendBE(UInt32(pages))
        directory.appendBE(UInt32(binary.codeLimit))
        directory += [32, 2, 0, 12] // SHA-256, any platform, pages of 2^12
        directory.appendBE(UInt32(0))
        directory.appendBE(UInt32(0)) // no scatter
        directory.appendBE(UInt32(teamOffset))
        directory.appendBE(UInt32(0))
        directory.appendBE(UInt64(0)) // the limit fits in 32 bits
        directory.appendBE(binary.textOffset)
        directory.appendBE(binary.textSize)
        directory.appendBE(executableFlags)
        directory += Array(identifier.utf8) + [0]
        directory += Array(teamID.utf8) + [0]
        for slot in stride(from: slots, to: 0, by: -1) {
            directory += special[UInt32(slot)] ?? [UInt8](repeating: 0, count: 32)
        }
        directory += try Self.pageHashes(url, count: pages)
        precondition(directory.count == directorySize)

        let message = Self.blob(0xFADE_0B01, try SignedMessage.make(for: directory, identity: identity, date: date))
        blobs.insert((0, directory), at: 0)
        blobs.append((0x10000, message))
        blobs.sort { $0.slot < $1.slot }

        var signature: [UInt8] = []
        signature.reserveCapacity(total)
        signature.appendBE(UInt32(0xFADE_0CC0))
        signature.appendBE(UInt32(fixed + message.count))
        signature.appendBE(UInt32(blobs.count))
        var offset = 12 + blobs.count * 8
        for blob in blobs {
            signature.appendBE(blob.slot)
            signature.appendBE(UInt32(offset))
            offset += blob.bytes.count
        }
        for blob in blobs { signature += blob.bytes }
        guard signature.count <= total else { throw SigningError("The signature came out longer than expected.") }
        signature += [UInt8](repeating: 0, count: total - signature.count)
        try FileIO.write(signature, to: descriptor, at: binary.codeLimit, url)
    }

    // MARK: Hashing

    static func pageHashes(_ url: URL, count: Int) throws -> [UInt8] {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        var result = [UInt8](repeating: 0, count: count * 32)
        // Big enough that handing out the work costs nothing next to doing it.
        let batch = 256
        data.withUnsafeBytes { source in
            result.withUnsafeMutableBytes { output in
                nonisolated(unsafe) let source = source
                nonisolated(unsafe) let output = output
                DispatchQueue.concurrentPerform(iterations: count.rounded(upTo: batch) / batch) { index in
                    for page in (index * batch)..<min((index + 1) * batch, count) {
                        let start = page * pageSize
                        let bytes = source[start..<min(start + pageSize, source.count)]
                        let digest = SHA256.hash(data: UnsafeRawBufferPointer(rebasing: bytes))
                        digest.withUnsafeBytes { (output.baseAddress! + page * 32).copyMemory(from: $0.baseAddress!, byteCount: 32) }
                    }
                }
            }
        }
        return result
    }

    static func hash(_ bytes: some DataProtocol) -> [UInt8] { Array(SHA256.hash(data: bytes)) }

    // MARK: Blobs

    static func blob(_ magic: UInt32, _ content: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.appendBE(magic)
        bytes.appendBE(UInt32(content.count + 8))
        return bytes + content
    }

    /// The rule for recognising this app later, the same one Apple's codesign writes:
    /// this identifier, a certificate from Apple, with this name, issued for developers.
    private func requirementsBlob() -> [UInt8] {
        func text(_ bytes: [UInt8]) -> [UInt8] {
            var result: [UInt8] = []
            result.appendBE(UInt32(bytes.count))
            result += bytes
            return result + [UInt8](repeating: 0, count: bytes.count.rounded(upTo: 4) - bytes.count)
        }
        func codes(_ values: UInt32...) -> [UInt8] {
            var result: [UInt8] = []
            for value in values { result.appendBE(value) }
            return result
        }
        let developer: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x63, 0x64, 0x06, 0x02, 0x01]
        var rule = codes(1, 6, 2) + text(Array(identifier.utf8))
        rule += codes(6, 15, 6, 11, 0) + text(Array("subject.CN".utf8))
        rule += codes(1) + text(Array(identity.certificate.commonName.utf8))
        rule += codes(14, 1) + text(developer) + codes(0)
        return Self.blob(0xFADE_0C01, codes(1, 3, 20) + Self.blob(0xFADE_0C00, rule))
    }
}
