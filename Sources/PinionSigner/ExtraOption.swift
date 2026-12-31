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

    init(_ info: [String: Any], sdk: String?) {
        self.sdk = sdk
        keepsOldDesign = info["UIDesignRequiresCompatibility"] as? Bool ?? false
        sharesFiles = (info["UIFileSharingEnabled"] as? Bool ?? false) && (info["LSSupportsOpeningDocumentsInPlace"] as? Bool ?? false)
        isSmooth = info["CADisableMinimumFrameDurationOnPhone"] as? Bool ?? false
        appearance = (info["UIUserInterfaceStyle"] as? String).flatMap { ["Light", "Dark"].contains($0) ? $0 : nil }
    }

    private var sdkMajor: Int? { sdk.flatMap { Int($0.prefix { $0 != "." }) } }
    /// Whether it has Liquid Glass as it is, or nil if that can't be changed: iOS doesn't let apps that were
    /// built for 27 or later go without.
    public var hasGlass: Bool? {
        guard let major = sdkMajor, major < 27 else { return nil }
        return major == 26 && !keepsOldDesign
    }
}

/// The options that only make a difference to some apps.
public enum ExtraOption: String, CaseIterable, Sendable, Identifiable {
    case glass, appearance, files, smooth, memory, anyDevice, anyVersion

    public var id: Self { self }

    static let memoryPermissions = ["com.apple.developer.kernel.increased-memory-limit", "com.apple.developer.kernel.extended-virtual-addressing"]

    /// The ones that would change something about this app, on this device, with this profile.
    public static func available(for app: AppDetails, with profile: ProvisioningProfile?, osVersion: String, isPad: Bool, isSmoothScreen: Bool) -> [ExtraOption] {
        guard let traits = app.traits else { return [] }
        return allCases.filter { option in
            switch option {
            case .glass: traits.hasGlass != nil
            case .appearance: true
            case .files: !traits.sharesFiles
            case .smooth: isSmoothScreen && !isPad && !traits.isSmooth
            case .memory: memoryPermissions.contains { profile?.entitlements[$0] as? Bool == true && !app.permissions.contains($0) }
            case .anyDevice: !app.families.isEmpty && !app.families.contains(isPad ? 2 : 1)
            case .anyVersion: app.minimumOS.map { SigningCheck.isVersion($0, newerThan: osVersion) } ?? false
            }
        }
    }
}

extension SigningOptions {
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
    }
}
