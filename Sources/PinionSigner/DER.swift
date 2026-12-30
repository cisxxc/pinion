import Foundation
import SwiftASN1

/// The few shapes of DER that signatures and certificates are built from, as ready-encoded bytes.
/// swift-asn1 does the encoding, so lengths and identifiers are never worked out by hand.
package enum Der {
    package typealias Bytes = [UInt8]

    package static func primitive(_ identifier: ASN1Identifier, _ content: some Sequence<UInt8>) -> Bytes {
        var serializer = DER.Serializer()
        serializer.appendPrimitiveNode(identifier: identifier) { $0.append(contentsOf: content) }
        return serializer.serializedBytes
    }

    package static func constructed(_ identifier: ASN1Identifier, _ children: [Bytes]) -> Bytes {
        var serializer = DER.Serializer()
        serializer.appendConstructedNode(identifier: identifier) { coder in
            for child in children { coder.serializeRawBytes(child) }
        }
        return serializer.serializedBytes
    }

    package static func sequence(_ children: Bytes...) -> Bytes { constructed(.sequence, children) }
    package static func sequence(_ children: [Bytes]) -> Bytes { constructed(.sequence, children) }

    /// DER wants the members of a set in the order of their encoding.
    package static func set(_ children: [Bytes]) -> Bytes {
        constructed(.set, children.sorted { $0.lexicographicallyPrecedes($1) })
    }

    package static func context(_ number: UInt, _ children: Bytes...) -> Bytes {
        constructed(ASN1Identifier(tagWithNumber: number, tagClass: .contextSpecific), children)
    }

    package static func contextPrimitive(_ number: UInt, _ content: some Sequence<UInt8>) -> Bytes {
        primitive(ASN1Identifier(tagWithNumber: number, tagClass: .contextSpecific), content)
    }

    package static func octets(_ content: some Sequence<UInt8>) -> Bytes { primitive(.octetString, content) }
    package static func bits(_ content: some Sequence<UInt8>, unused: UInt8 = 0) -> Bytes {
        primitive(.bitString, [unused] + Array(content))
    }
    package static func utf8(_ string: String) -> Bytes { primitive(.utf8String, string.utf8) }
    package static func bool(_ value: Bool) -> Bytes { primitive(.boolean, [value ? 0xFF : 0]) }
    package static let null = primitive(.null, [])

    package static func integer(_ value: Int) -> Bytes {
        var bytes = withUnsafeBytes(of: Int64(value).bigEndian) { Array($0) }
        while bytes.count > 1, (bytes[0] == 0 && bytes[1] < 0x80) || (bytes[0] == 0xFF && bytes[1] >= 0x80) {
            bytes.removeFirst()
        }
        return primitive(.integer, bytes)
    }

    package static func oid(_ components: UInt...) -> Bytes {
        var serializer = DER.Serializer()
        do {
            try serializer.serialize(ASN1ObjectIdentifier(elements: components))
        } catch {
            preconditionFailure("Not an object identifier: \(components)")
        }
        return serializer.serializedBytes
    }

    package static func utcTime(_ date: Date) -> Bytes {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func two(_ value: Int?) -> String { (value! % 100 < 10 ? "0" : "") + String(value! % 100) }
        let text = two(parts.year) + two(parts.month) + two(parts.day) + two(parts.hour) + two(parts.minute) + two(parts.second) + "Z"
        return primitive(.utcTime, text.utf8)
    }
}
