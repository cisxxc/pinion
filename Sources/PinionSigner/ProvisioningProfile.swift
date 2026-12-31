import Foundation

public struct ProvisioningProfile: Sendable {
    public let name: String
    public let teamID: String
    public let expires: Date
    /// Nil for enterprise profiles, which work on any device.
    public let devices: [String]?
    public let certificates: [Data]
    /// Apple may look at what's signed with it when an app opens.
    public let checksPPQ: Bool
    public let data: Data
    private let entitlementsData: Data

    public enum Kind: String, Sendable { case development, adHoc, enterprise }

    public init(data: Data) throws {
        // It's a signed message around a property list. iOS checks the signature when it installs the app.
        guard
            let start = data.range(of: Data("<?xml".utf8)),
            let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
            let plist = try? PropertyListSerialization.propertyList(
                from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil
            ) as? [String: Any],
            let entitlements = plist["Entitlements"] as? [String: Any],
            let expires = plist["ExpirationDate"] as? Date,
            let team = (plist["TeamIdentifier"] as? [String])?.first
                ?? entitlements["com.apple.developer.team-identifier"] as? String
        else {
            throw SigningError("The provisioning profile couldn't be read.")
        }
        self.data = data
        self.expires = expires
        name = plist["Name"] as? String ?? "Unnamed profile"
        teamID = team
        devices = plist["ProvisionsAllDevices"] as? Bool == true ? nil : plist["ProvisionedDevices"] as? [String] ?? []
        checksPPQ = plist["PPQCheck"] as? Bool ?? false
        certificates = plist["DeveloperCertificates"] as? [Data] ?? []
        entitlementsData = try PropertyListSerialization.data(fromPropertyList: entitlements, format: .binary, options: 0)
    }

    public var entitlements: [String: Any] {
        (try? PropertyListSerialization.propertyList(from: entitlementsData, format: nil)) as? [String: Any] ?? [:]
    }

    public var kind: Kind {
        if devices == nil { return .enterprise }
        return entitlements["get-task-allow"] as? Bool == true ? .development : .adHoc
    }

    /// The one identifier it was made for, or nil if it covers any. Apps signed under another one
    /// still open, but iOS doesn't let them have the files that are chosen in them.
    public var onlyBundleID: String? {
        guard let identifier = entitlements["application-identifier"] as? String, !identifier.hasSuffix("*") else { return nil }
        return identifier.firstIndex(of: ".").map { String(identifier[identifier.index(after: $0)...]) }
    }

    /// What an app is signed with: its identity, and the permissions it asks for that the profile allows.
    func entitlements(for bundleID: String, requested: [String: Any]) -> [String: Any] {
        let allowed = entitlements
        var result: [String: Any] = [:]
        for key in requested.keys {
            guard let value = allowed[key] else { continue }
            if let text = value as? String {
                if text == "*" {
                    // Means "any", so the app's own value is the one to use.
                    result[key] = requested[key]
                } else if text.hasSuffix(".*") {
                    result[key] = String(text.dropLast()) + bundleID
                } else {
                    result[key] = text
                }
            } else if let list = value as? [String] {
                let exact = list.filter { !$0.contains("*") }
                if !exact.isEmpty { result[key] = exact }
            } else {
                result[key] = value
            }
        }

        var identifier = allowed["application-identifier"] as? String ?? "\(teamID).*"
        if identifier.hasSuffix("*") {
            identifier = "\(identifier.prefix { $0 != "." }).\(bundleID)"
        }
        result["application-identifier"] = identifier
        result["com.apple.developer.team-identifier"] = teamID
        result["keychain-access-groups"] = [identifier]
        result["get-task-allow"] = allowed["get-task-allow"] as? Bool ?? false
        return result
    }
}
