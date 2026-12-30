import Foundation

/// The two ways an app's permissions are written into its signature.
enum Entitlements {
    static func xml(_ entitlements: [String: Any]) throws -> [UInt8] {
        Array(try PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0))
    }

    static func der(_ entitlements: [String: Any]) throws -> [UInt8] {
        Der.constructed(
            .init(tagWithNumber: 16, tagClass: .application),
            [Der.integer(1), try encode(entitlements)]
        )
    }

    private static func encode(_ value: Any) throws -> [UInt8] {
        switch value {
        case let value as String:
            return Der.utf8(value)
        case let value as [String: Any]:
            let pairs = try value.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }.map {
                Der.sequence(Der.utf8($0.key), try encode($0.value))
            }
            return Der.constructed(.init(tagWithNumber: 16, tagClass: .contextSpecific), pairs)
        case let value as [Any]:
            return Der.sequence(try value.map(encode))
        case let value as NSNumber:
            // Property lists hand back both kinds as NSNumber.
            return isBool(value) ? Der.bool(value.boolValue) : Der.integer(value.intValue)
        case let value as Bool:
            return Der.bool(value)
        case let value as Int:
            return Der.integer(value)
        default:
            throw SigningError("The app has an entitlement of a kind that can't be signed.")
        }
    }

    private static func isBool(_ number: NSNumber) -> Bool {
        #if canImport(Darwin)
        CFGetTypeID(number) == CFBooleanGetTypeID()
        #else
        String(cString: number.objCType) == "c" || String(cString: number.objCType) == "B"
        #endif
    }
}
