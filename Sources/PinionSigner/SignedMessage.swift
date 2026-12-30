import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// The signature itself: a CMS message that vouches for a binary's list of hashes.
enum SignedMessage {
    static func make(for directory: [UInt8], identity: any SigningIdentity, date: Date) throws -> [UInt8] {
        let digest = Array(SHA256.hash(data: directory))
        let sha256 = Der.oid(2, 16, 840, 1, 101, 3, 4, 2, 1)
        let hashes = try PropertyListSerialization.data(
            fromPropertyList: ["cdhashes": [Data(digest.prefix(20))]], format: .xml, options: 0
        )

        func attribute(_ type: [UInt8], _ value: [UInt8]) -> [UInt8] { Der.sequence(type, Der.set([value])) }
        let attributes = [
            attribute(Der.oid(1, 2, 840, 113549, 1, 9, 3), Der.oid(1, 2, 840, 113549, 1, 7, 1)),
            attribute(Der.oid(1, 2, 840, 113549, 1, 9, 5), Der.utcTime(date)),
            attribute(Der.oid(1, 2, 840, 113549, 1, 9, 4), Der.octets(digest)),
            // Apple's own two: the same hash again, once cut short in a property list and once in full.
            attribute(Der.oid(1, 2, 840, 113635, 100, 9, 1), Der.octets(hashes)),
            attribute(Der.oid(1, 2, 840, 113635, 100, 9, 2), Der.sequence(sha256, Der.octets(digest))),
        ].sorted { $0.lexicographicallyPrecedes($1) }

        // What's signed is the attributes as a set, but they're stored under another tag.
        let signature = try identity.signature(for: Data(Der.set(attributes)))
        let certificate = identity.certificate
        let signer = Der.sequence(
            Der.integer(1),
            Der.sequence(certificate.issuer, certificate.serial),
            Der.sequence(sha256),
            Der.constructed(.init(tagWithNumber: 0, tagClass: .contextSpecific), attributes),
            Der.sequence(Der.oid(1, 2, 840, 113549, 1, 1, 1), Der.null),
            Der.octets(signature)
        )
        let certificates = ([certificate] + identity.chain).map { Array($0.der) }.sorted { $0.lexicographicallyPrecedes($1) }
        let signed = Der.sequence(
            Der.integer(1),
            Der.set([Der.sequence(sha256)]),
            Der.sequence(Der.oid(1, 2, 840, 113549, 1, 7, 1)),
            Der.constructed(.init(tagWithNumber: 0, tagClass: .contextSpecific), certificates),
            Der.set([signer])
        )
        return Der.sequence(Der.oid(1, 2, 840, 113549, 1, 7, 2), Der.context(0, signed))
    }
}
