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
    /// From an Apple Account without the paid developer programme. It lasts a week, and iOS only takes three apps with one.
    public let isFree: Bool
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
        let lifetime = (plist["CreationDate"] as? Date).map { expires.timeIntervalSince($0) } ?? (plist["TimeToLive"] as? Double).map { $0 * 86400 } ?? .infinity
        isFree = plist["ProvisionsAllDevices"] as? Bool != true && lifetime < 8 * 86400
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

    /// A keychain group without the team in front of it, or nil if it doesn't stand for a single one.
    static func plainGroup(_ group: String) -> String? {
        var name = Substring(group)
        if let first = group.split(separator: ".").first, first.count == 10, first.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) { name = name.dropFirst(11) }
        return name.isEmpty || name.contains("*") || name.contains("$") ? nil : String(name)
    }

    /// How closely it's made for a bundle ID: 0 is not at all, and exactly for it is the most.
    func fit(_ bundleID: String) -> Int {
        guard let identifier = entitlements["application-identifier"] as? String, let dot = identifier.firstIndex(of: ".") else { return 0 }
        let pattern = identifier[identifier.index(after: dot)...]
        if pattern == bundleID { return .max }
        guard pattern.hasSuffix("*"), bundleID.hasPrefix(pattern.dropLast()) else { return 0 }
        return pattern.count
    }

    /// The one to use for a bundle ID. Expired ones only count if there's nothing else, and the first is used if none fits.
    public static func best(of profiles: [ProvisioningProfile], for bundleID: String, now: Date = Date()) -> ProvisioningProfile? {
        let valid = profiles.filter { $0.expires > now }
        let choices = valid.isEmpty ? profiles : valid
        var best = choices.first
        for profile in choices.dropFirst() where profile.fit(bundleID) > best?.fit(bundleID) ?? 0 { best = profile }
        return best
    }

    /// What an app is signed with: its identity, and the permissions it asks for that the profile allows.
    /// - Parameters:
    ///   - host: The bundle ID of the app that an extension is in, whose keychain it can use as well.
    ///   - own: The bundle ID of whoever is signing, whose keychain nothing else gets.
    ///   - apart: Keychain groups that it doesn't get, in small letters and without a team.
    func entitlements(for bundleID: String, requested: [String: Any], host: String? = nil, keeping own: String? = nil, apart: Set<String> = []) -> [String: Any] {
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
        var groups = [identifier]
        if let host, case let shared = "\(identifier.prefix { $0 != "." }).\(host)", shared != identifier,
           (allowed["keychain-access-groups"] as? [String] ?? []).contains(where: { $0 == shared || $0.hasSuffix("*") && shared.hasPrefix($0.dropLast()) }) {
            groups.append(shared)
        }
        // Ones that it shares with others from the same team, under the team that it has now.
        let team = "\(identifier.prefix { $0 != "." })."
        for group in requested["keychain-access-groups"] as? [String] ?? [] {
            guard let name = Self.plainGroup(group), !AppSigner.isSame(name, own), !apart.contains(name.lowercased()), case let new = team + name, !groups.contains(new),
                  (allowed["keychain-access-groups"] as? [String] ?? []).contains(where: { $0 == new || $0.hasSuffix("*") && new.hasPrefix($0.dropLast()) })
            else { continue }
            groups.append(new)
        }
        result["keychain-access-groups"] = groups
        result["get-task-allow"] = allowed["get-task-allow"] as? Bool ?? false
        return result
    }
}
