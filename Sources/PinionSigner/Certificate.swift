import Foundation
import SwiftASN1

/// The parts of a certificate that signing needs.
public struct Certificate: Sendable, Equatable {
    public let der: Data
    public let commonName: String
    public let teamID: String?
    public let starts: Date
    public let expires: Date
    package let serial: [UInt8]
    package let issuer: [UInt8]
    package let subject: [UInt8]

    public init(der: Data) throws {
        do {
            let outer = try Self.children(DER.parse(Array(der)))
            var fields = try Self.children(outer.first ?? Self.invalid())
            // The version is left out of the oldest kind.
            if fields.first?.identifier == ASN1Identifier(tagWithNumber: 0, tagClass: .contextSpecific) {
                fields.removeFirst()
            }
            guard fields.count >= 6 else { throw Self.unreadable }
            self.der = der
            serial = Array(fields[0].encodedBytes)
            issuer = Array(fields[2].encodedBytes)
            subject = Array(fields[4].encodedBytes)
            commonName = Self.attribute([2, 5, 4, 3], in: fields[4]) ?? "Unnamed certificate"
            teamID = Self.attribute([2, 5, 4, 11], in: fields[4])
            let dates = try Self.children(fields[3])
            guard dates.count == 2, let start = Self.date(dates[0]), let end = Self.date(dates[1]) else { throw Self.unreadable }
            starts = start
            expires = end
        } catch {
            throw Self.unreadable
        }
    }

    private static let unreadable = SigningError("The certificate couldn't be read.")
    private static func invalid() throws -> ASN1Node { throw unreadable }

    private static func children(_ node: ASN1Node) throws -> [ASN1Node] {
        guard case .constructed(let nodes) = node.content else { throw unreadable }
        return Array(nodes)
    }

    private static func attribute(_ identifier: [UInt], in name: ASN1Node) -> String? {
        guard let wanted = try? ASN1ObjectIdentifier(elements: identifier) else { return nil }
        for set in (try? children(name)) ?? [] {
            for pair in (try? children(set)) ?? [] {
                guard
                    let parts = try? children(pair), parts.count == 2,
                    (try? ASN1ObjectIdentifier(derEncoded: parts[0])) == wanted,
                    case .primitive(let bytes) = parts[1].content
                else { continue }
                return String(decoding: bytes, as: UTF8.self)
            }
        }
        return nil
    }

    private static func date(_ node: ASN1Node) -> Date? {
        guard case .primitive(let bytes) = node.content else { return nil }
        var digits = String(decoding: bytes, as: UTF8.self)
        guard digits.hasSuffix("Z") else { return nil }
        digits.removeLast()
        if node.identifier == .utcTime {
            guard let year = Int(digits.prefix(2)) else { return nil }
            digits = (year < 50 ? "20" : "19") + digits
        }
        guard digits.count == 14 else { return nil }
        var numbers: [Int] = []
        var rest = Substring(digits)
        for length in [4, 2, 2, 2, 2, 2] {
            guard let number = Int(rest.prefix(length)) else { return nil }
            numbers.append(number)
            rest = rest.dropFirst(length)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(
            year: numbers[0], month: numbers[1], day: numbers[2],
            hour: numbers[3], minute: numbers[4], second: numbers[5]
        ))
    }
}

/// A certificate and the use of its private key. The key itself is never handed over.
public protocol SigningIdentity: Sendable {
    var certificate: Certificate { get }
    /// What links the certificate to Apple's root, nearest first.
    var chain: [Certificate] { get }
    /// An RSA PKCS #1 v1.5 signature of the SHA-256 of `message`.
    func signature(for message: Data) throws -> Data
}
