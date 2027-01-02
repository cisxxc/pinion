import Foundation
import PinionArchive

/// What an IPA says about itself, read without unpacking all of it.
public struct AppDetails: Sendable, Codable, Equatable {
    public var name: String
    public var bundleID: String
    public var version: String
    public var minimumOS: String?
    /// 1 is iPhone and 2 is iPad.
    public var families: [Int]
    public var platforms: [String]
    public var isEncrypted: Bool
    public var extensionCount: Int
    /// The permissions it was made with, by their technical names.
    public var permissions: [String]
    /// Missing for apps that were added before Pinion read it.
    public var traits: AppTraits?
    public var contents: AppContents?
    /// The keychain groups it asks for, without a team. Missing for apps that were added before Pinion read them.
    public var keychainGroups: [String]?
    /// What all of it takes up once it's unpacked. Missing for apps that were added before Pinion read it.
    public var unpackedSize: Int?

    /// - Returns: The details, and the icon as it is in the app, if there is one outside its asset catalogue.
    public static func read(from ipa: URL) throws -> (details: AppDetails, icon: Data?) {
        let archive = try ZipReader(url: ipa)
        let apps = Set(archive.entries.compactMap { entry -> String? in
            let parts = entry.path.split(separator: "/")
            return parts.count >= 2 && parts[0] == "Payload" && parts[1].hasSuffix(".app") ? "Payload/\(parts[1])" : nil
        })
        guard apps.count == 1, let app = apps.first else { throw SigningError("This IPA doesn't have an app in it.") }
        guard
            let data = try archive.contents(of: "\(app)/Info.plist"),
            let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let bundleID = info["CFBundleIdentifier"] as? String,
            let executable = info["CFBundleExecutable"] as? String
        else {
            throw SigningError("This app doesn't have a readable Info.plist.")
        }

        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("details-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard try archive.extract("\(app)/\(executable)", to: temporary) else { throw SigningError("The app's executable is missing.") }
        try MachO.thin(temporary)
        let binary = try MachO(url: temporary)
        let entitlements = MachO.entitlements(of: temporary)

        let details = AppDetails(
            name: info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? executable,
            bundleID: bundleID,
            version: info["CFBundleShortVersionString"] as? String ?? info["CFBundleVersion"] as? String ?? "1.0",
            minimumOS: info["MinimumOSVersion"] as? String,
            families: (info["UIDeviceFamily"] as? [Any] ?? []).compactMap { $0 as? Int ?? ($0 as? String).flatMap(Int.init) },
            platforms: info["CFBundleSupportedPlatforms"] as? [String] ?? [],
            isEncrypted: binary.isEncrypted,
            extensionCount: archive.entries.count { $0.path.hasPrefix("\(app)/") && $0.path.hasSuffix(".appex/Info.plist") },
            permissions: entitlements.keys.sorted(),
            traits: AppTraits(info, sdk: binary.sdk),
            contents: AppContents(info, in: archive, at: app, loads: try MachO.libraries(of: temporary).map(\.path)),
            keychainGroups: (entitlements["keychain-access-groups"] as? [String] ?? []).compactMap(ProvisioningProfile.plainGroup),
            unpackedSize: archive.unpackedSize
        )
        return (details, try? iconEntry(info, in: archive, app).flatMap { try archive.contents(of: $0.path) })
    }

    static func iconEntry(_ info: [String: Any], in archive: ZipReader, _ app: String) -> ZipReader.Entry? {
        var names: [String] = info["CFBundleIconFiles"] as? [String] ?? []
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            let primary = (info[key] as? [String: Any])?["CFBundlePrimaryIcon"] as? [String: Any]
            names += primary?["CFBundleIconFiles"] as? [String] ?? []
        }
        names = names.map { $0.hasSuffix(".png") ? String($0.dropLast(4)) : $0 }
        // The biggest file is the sharpest one.
        return archive.entries.filter { entry in
            guard entry.path.hasPrefix("\(app)/"), entry.path.hasSuffix(".png") else { return false }
            let file = entry.path.dropFirst(app.count + 1)
            return !file.contains("/") && names.contains { file.hasPrefix($0) }
        }.max { $0.size < $1.size }
    }
}
