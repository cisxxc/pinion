import Foundation
import PinionSigner
#if canImport(CryptoKit)
import CryptoKit
#else
@preconcurrency import Crypto
#endif

/// iOS only installs from servers it trusts. This makes a certificate authority on the device for the
/// app's own server. It's limited to `localhost`, so it can't stand in for a real website even if its key leaked.
public struct LocalAuthority: Sendable {
    public static let host = "pinion.localhost"

    public let certificate: Data
    private let key: P256.Signing.PrivateKey

    public init(now: Date = Date()) throws {
        key = P256.Signing.PrivateKey()
        let name = Self.name("Pinion Local Authority")
        certificate = try Self.issue(
            subject: name, issuer: name, publicKey: key.publicKey, signedBy: key,
            from: now.addingTimeInterval(-86400), until: now.addingTimeInterval(86400 * 3650),
            extensions: [
                Self.extension([2, 5, 29, 19], critical: true, Der.sequence(Der.bool(true), Der.integer(0))),
                // May only sign certificates.
                Self.extension([2, 5, 29, 15], critical: true, Der.bits([0x04], unused: 2)),
                Self.extension([2, 5, 29, 30], critical: true, Der.sequence(Der.context(0,
                    Der.sequence(Der.contextPrimitive(2, "localhost".utf8)),
                    Der.sequence(Der.contextPrimitive(7, [127, 0, 0, 1, 255, 255, 255, 255]))
                ))),
                Self.extension([2, 5, 29, 14], critical: false, Der.octets(Self.identifier(key.publicKey))),
            ]
        )
    }

    /// Brings back one that was saved with `saved`.
    public init(saved: Data) throws {
        let parts = try PropertyListDecoder().decode([Data].self, from: saved)
        guard parts.count == 2 else { throw SigningError("The local certificate is damaged.") }
        key = try P256.Signing.PrivateKey(rawRepresentation: parts[0])
        certificate = parts[1]
    }

    /// Includes the private key, so it belongs in the keychain.
    public func saved() throws -> Data { try PropertyListEncoder().encode([key.rawRepresentation, certificate]) }

    public struct ServerCertificate: Sendable {
        public let certificate: Data
        public let key: P256.Signing.PrivateKey
    }

    public func issueServerCertificate(now: Date = Date()) throws -> ServerCertificate {
        let serverKey = P256.Signing.PrivateKey()
        let issued = try Self.issue(
            subject: Self.name(Self.host), issuer: Self.name("Pinion Local Authority"),
            publicKey: serverKey.publicKey, signedBy: key,
            // Apple doesn't accept server certificates that last much longer than a year.
            from: now.addingTimeInterval(-86400), until: now.addingTimeInterval(86400 * 365),
            extensions: [
                Self.extension([2, 5, 29, 19], critical: true, Der.sequence()),
                Self.extension([2, 5, 29, 15], critical: true, Der.bits([0x80], unused: 7)),
                Self.extension([2, 5, 29, 37], critical: false, Der.sequence(Der.oid(1, 3, 6, 1, 5, 5, 7, 3, 1))),
                Self.extension([2, 5, 29, 17], critical: false, Der.sequence(
                    Der.contextPrimitive(2, Self.host.utf8), Der.contextPrimitive(2, "localhost".utf8)
                )),
                Self.extension([2, 5, 29, 14], critical: false, Der.octets(Self.identifier(serverKey.publicKey))),
                Self.extension([2, 5, 29, 35], critical: false, Der.sequence(
                    Der.contextPrimitive(0, Self.identifier(key.publicKey))
                )),
            ]
        )
        return ServerCertificate(certificate: issued, key: serverKey)
    }

    // MARK: X.509

    private static func issue(
        subject: [UInt8], issuer: [UInt8], publicKey: P256.Signing.PublicKey, signedBy key: P256.Signing.PrivateKey,
        from start: Date, until end: Date, extensions: [[UInt8]]
    ) throws -> Data {
        var serial = (0..<16).map { _ in UInt8.random(in: 0...255) }
        serial[0] = serial[0] & 0x7F | 0x40
        let algorithm = Der.sequence(Der.oid(1, 2, 840, 10045, 4, 3, 2))
        let body = Der.sequence(
            Der.context(0, Der.integer(2)),
            Der.primitive(.integer, serial),
            algorithm,
            issuer,
            Der.sequence(Der.utcTime(start), Der.utcTime(end)),
            subject,
            Array(publicKey.derRepresentation),
            Der.context(3, Der.sequence(extensions))
        )
        let signature = try key.signature(for: Data(body))
        return Data(Der.sequence(body, algorithm, Der.bits(signature.derRepresentation)))
    }

    private static func name(_ commonName: String) -> [UInt8] {
        Der.sequence(Der.set([Der.sequence(Der.oid(2, 5, 4, 3), Der.utf8(commonName))]))
    }

    private static func `extension`(_ identifier: [UInt], critical: Bool, _ value: [UInt8]) -> [UInt8] {
        var parts = [Der.oid(identifier[0], identifier[1], identifier[2], identifier[3])]
        if critical { parts.append(Der.bool(true)) }
        return Der.sequence(parts + [Der.octets(value)])
    }

    private static func identifier(_ key: P256.Signing.PublicKey) -> [UInt8] {
        Array(SHA256.hash(data: key.x963Representation).prefix(20))
    }
}
