import Foundation

/// What the app says about itself that some of the options change.
public struct AppTraits: Sendable, Codable, Equatable {
    /// What it was built for, such as "26.2". iOS goes by it to decide how the app looks.
    public var sdk: String?
    /// It asked for the design from before Liquid Glass.
    public var keepsOldDesign = false
    public var sharesFiles = false
    public var isSmooth = false
    /// "Light" or "Dark", if it only has that one.
    public var appearance: String?
    public var isGame: Bool?

    init(_ info: [String: Any], sdk: String?) {
        self.sdk = sdk
        keepsOldDesign = info["UIDesignRequiresCompatibility"] as? Bool ?? false
        sharesFiles = (info["UIFileSharingEnabled"] as? Bool ?? false) && (info["LSSupportsOpeningDocumentsInPlace"] as? Bool ?? false)
        isSmooth = info["CADisableMinimumFrameDurationOnPhone"] as? Bool ?? false
        isGame = info["GCSupportsGameMode"] as? Bool ?? false
        appearance = (info["UIUserInterfaceStyle"] as? String).flatMap { ["Light", "Dark"].contains($0) ? $0 : nil }
    }

    private var sdkMajor: Int? { sdk.flatMap { Int($0.prefix { $0 != "." }) } }
    /// Whether it has Liquid Glass as it is, or nil if there's no telling.
    public var hasGlass: Bool? {
        sdkMajor.map { $0 >= 27 || $0 == 26 && !keepsOldDesign }
    }
    /// iOS doesn't let apps that were built for 27 or later go without Liquid Glass, so it has to think that this one wasn't.
    public var insistsOnGlass: Bool { sdkMajor.map { $0 >= 27 } ?? false }
}

/// The options that only make a difference to some apps.
public enum ExtraOption: String, CaseIterable, Sendable, Identifiable {
    case glass, appearance, smooth, game, files, links, memory, everything, anyDevice, anyVersion, fullScreen, duo, modsExtensions, groups, profile

    public var id: Self { self }

    static let memoryPermissions = ["com.apple.developer.kernel.increased-memory-limit", "com.apple.developer.kernel.extended-virtual-addressing"]

    static let appGroups = "com.apple.security.application-groups"

    /// What a profile allows, apart from what every app gets and what an app has to fill in itself.
    static func others(in profile: ProvisioningProfile) -> [String: Any] {
        let usual = ["application-identifier", "com.apple.developer.team-identifier", "keychain-access-groups", "get-task-allow"]
        return profile.entitlements.filter { !usual.contains($0.key) && $0.value as? String != "*" }
    }

    /// The ones that would change something about this app, on this device, with this profile.
    public static func available(for app: AppDetails, with profile: ProvisioningProfile?, osVersion: String, isPad: Bool, isSmoothScreen: Bool) -> [ExtraOption] {
        guard let traits = app.traits else { return [] }
        return allCases.filter { option in
            switch option {
            case .glass: traits.hasGlass != nil
            case .appearance: true
            case .files: !traits.sharesFiles
            case .game: traits.isGame != true
            case .links: app.contents?.schemes.isEmpty == false
            case .everything: profile.map { others(in: $0).keys.contains { !app.permissions.contains($0) } } ?? false
            case .fullScreen: isPad
            case .duo: !isPad && traits.sdk.map { SigningCheck.isVersion("27.1", newerThan: $0) } ?? false
            case .modsExtensions: app.extensionCount > 0
            case .groups: app.permissions.contains(appGroups) && profile?.entitlements[appGroups] != nil
            case .profile: true
            case .smooth: isSmoothScreen && !isPad && !traits.isSmooth
            case .memory: memoryPermissions.contains { profile?.entitlements[$0] as? Bool == true && !app.permissions.contains($0) }
            case .anyDevice: !app.families.isEmpty && !app.families.contains(isPad ? 2 : 1)
            case .anyVersion: app.minimumOS.map { SigningCheck.isVersion($0, newerThan: osVersion) } ?? false
            }
        }
    }
}

/// A set of options with a name, such as "Games".
public struct SigningPreset: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var options: SigningOptions

    public init(name: String, options: SigningOptions) {
        id = UUID()
        self.name = name
        self.options = options.shareable
    }
}

extension SigningOptions {
    /// Without what only makes sense for one app.
    public var shareable: SigningOptions {
        var result = self
        (result.bundleID, result.name, result.ppqSuffix, result.version, result.leavesOut, result.sharesLogins) = (nil, nil, nil, nil, nil, nil)
        return result
    }

    /// These options with a preset's in place of all the ones that a preset can have.
    public func using(_ preset: SigningPreset, _ available: [ExtraOption], hasExtensions: Bool) -> SigningOptions {
        var own = SigningOptions(bundleID: bundleID, name: name)
        (own.ppqSuffix, own.version, own.leavesOut, own.sharesLogins) = (ppqSuffix, version, leavesOut, sharesLogins)
        return own.applying(preset.options, available, hasExtensions: hasExtensions)
    }

    /// These options with someone's usual ones on top, as far as they make a difference to the app. What isn't chosen there stays as it is.
    public func applying(_ usual: SigningOptions, _ available: [ExtraOption], hasExtensions: Bool) -> SigningOptions {
        var result = self
        func take<T>(_ path: WritableKeyPath<SigningOptions, T?>) { if let value = usual[keyPath: path] { result[keyPath: path] = value } }
        for option in available {
            switch option {
            case .glass: take(\.usesGlass)
            case .appearance: take(\.appearance)
            case .smooth: take(\.isSmooth)
            case .game: take(\.isGame)
            case .files: take(\.sharesFiles)
            case .links: take(\.refusesLinks)
            case .memory: take(\.getsMoreMemory)
            case .everything: take(\.getsEverything)
            case .anyDevice: take(\.runsOnAnyDevice)
            case .anyVersion: take(\.runsOnAnyVersion)
            case .fullScreen: take(\.isFullScreen)
            case .duo: take(\.fillsDuo)
            case .modsExtensions: take(\.modsExtensions)
            case .groups: take(\.leavesOutGroups)
            case .profile: take(\.leavesOutProfile)
            }
        }
        if usual.removesExtensions, hasExtensions { result.removesExtensions = true }
        return result
    }

    /// Changes an app's Info.plist the way the options say.
    func apply(to info: inout [String: Any]) {
        if let usesGlass { info["UIDesignRequiresCompatibility"] = usesGlass ? nil : true }
        if let appearance { info["UIUserInterfaceStyle"] = appearance }
        if sharesFiles == true {
            info["UIFileSharingEnabled"] = true
            info["LSSupportsOpeningDocumentsInPlace"] = true
        }
        if isSmooth == true { info["CADisableMinimumFrameDurationOnPhone"] = true }
        if runsOnAnyDevice == true { info["UIDeviceFamily"] = [1, 2] }
        if runsOnAnyVersion == true { info["MinimumOSVersion"] = "15.0" }
        if isGame == true { info["GCSupportsGameMode"] = true }
        if isFullScreen == true { info["UIRequiresFullScreen"] = true }
        if refusesLinks == true { info["CFBundleURLTypes"] = nil }
        if let version {
            info["CFBundleShortVersionString"] = version
            info["CFBundleVersion"] = version
        }
    }
}
