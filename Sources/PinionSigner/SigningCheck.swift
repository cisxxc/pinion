import Foundation

/// Something worth knowing before an app is signed, rather than after it fails.
public struct SigningCheck: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable {
        case encrypted, wrongPlatform, needsNewerOS, iPadOnly, expired, expiresSoon, otherBundleID, lostPermissions, sharedLogins, otherLogins, tooBig
    }

    public let kind: Kind
    /// The app can't work, so there's no point in signing it.
    public let stopsSigning: Bool
    public let message: String
    public var id: Kind { kind }

    public init(kind: Kind, stopsSigning: Bool = false, message: String) {
        (self.kind, self.stopsSigning, self.message) = (kind, stopsSigning, message)
    }

    /// - Parameters:
    ///   - expires: When the certificate stops working, if that isn't when its profile does.
    ///   - osVersion: What the device runs, such as "27.1".
    ///   - isPad: Whether the device is an iPad.
    public static func run(
        _ app: AppDetails, with profile: ProvisioningProfile?, options: SigningOptions,
        expires: Date? = nil, osVersion: String, isPad: Bool, now: Date = Date()
    ) -> [SigningCheck] {
        var result: [SigningCheck] = []
        func add(_ kind: Kind, stops: Bool = false, _ message: String) {
            result.append(.init(kind: kind, stopsSigning: stops, message: message))
        }

        if app.isEncrypted {
            add(.encrypted, stops: true, "This app is still encrypted by the App Store. You need a decrypted copy of it.")
        }
        if !app.platforms.isEmpty, !app.platforms.contains("iPhoneOS") {
            add(.wrongPlatform, stops: true, "This app isn't made for iPhone or iPad.")
        }
        if let needed = app.minimumOS, isVersion(needed, newerThan: osVersion) {
            if options.runsOnAnyVersion == true {
                add(.needsNewerOS, "This app was made for iOS \(needed) or later, so it may close when it needs something that’s missing.")
            } else {
                add(.needsNewerOS, stops: true, "This app needs iOS \(needed) or later. This device has \(osVersion). You can try it anyway under More Options.")
            }
        }
        if !isPad, app.families == [2], options.runsOnAnyDevice != true {
            add(.iPadOnly, stops: true, "This app is only made for iPad. You can try it anyway under More Options.")
        }

        guard let profile else { return result }
        let expires = expires ?? profile.expires
        let days = Int((expires.timeIntervalSince(now) / 86400).rounded(.down))
        if expires <= now {
            add(.expired, stops: true, "The certificate or its profile has expired. Add a new one.")
        } else if days < 14 {
            add(.expiresSoon, days == 1 ? "The app will stop opening tomorrow, when the certificate expires." : "The app will stop opening in \(days) days, when the certificate expires.")
        }
        let bundleID = options.bundleID(for: app.bundleID)
        if let only = profile.onlyBundleID, only != bundleID {
            add(.otherBundleID, "The profile is made for \(only). The app should open, but choosing files in it may not work.")
        }
        let lost = lostPermissions(app, profile)
        if !lost.isEmpty {
            add(.lostPermissions, "The profile doesn't allow \(lost.joined(separator: ", ")), so those won't work.")
        }
        return result
    }

    /// The ones people notice when they're gone. Most others make no difference to how an app works.
    static let noticeable = [
        ("aps-environment", "notifications sent over the internet"),
        ("com.apple.security.application-groups", "sharing data with widgets"),
        ("com.apple.developer.icloud-services", "iCloud"),
        ("com.apple.developer.associated-domains", "opening its web links"),
        ("com.apple.developer.applesignin", "Sign in with Apple"),
        ("com.apple.developer.healthkit", "Health"),
        ("com.apple.developer.homekit", "Home"),
        ("com.apple.developer.networking.networkextension", "VPN and network features"),
        ("com.apple.developer.siri", "Siri"),
    ]

    private static func lostPermissions(_ app: AppDetails, _ profile: ProvisioningProfile) -> [String] {
        let allowed = profile.entitlements
        return noticeable.filter { app.permissions.contains($0.0) && allowed[$0.0] == nil }.map(\.1)
    }

    static func isVersion(_ version: String, newerThan other: String) -> Bool {
        let one = version.split(separator: ".").map { Int($0) ?? 0 }
        let two = other.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(one.count, two.count) {
            let a = index < one.count ? one[index] : 0
            let b = index < two.count ? two[index] : 0
            if a != b { return a > b }
        }
        return false
    }
}
