import Foundation
import PinionArchive

/// The app or one of its extensions, as Apple has to know it before it can have a profile.
public struct BundleNeeds: Sendable, Equatable {
    /// What it's going to be signed as.
    public var id: String
    public var name: String
    /// The permissions it asks for, by their technical names.
    public var permissions: [String]

    public init(id: String, name: String, permissions: [String]) {
        self.id = id
        self.name = name
        self.permissions = permissions
    }

    /// One for the app and everything in it. Extensions can use the app's own ID, as long as that allows what they ask for.
    public static func shared(_ all: [BundleNeeds]) -> [BundleNeeds] {
        guard var app = all.first else { return [] }
        app.permissions = Set(all.flatMap(\.permissions)).sorted()
        return [app]
    }

    /// The app first, and then every extension that stays in it.
    public static func all(in ipa: URL, options: SigningOptions) throws -> [BundleNeeds] {
        let details = try AppDetails.read(from: ipa).details
        let id = options.bundleID(for: details.bundleID)
        var result = [BundleNeeds(id: id, name: options.name ?? details.name, permissions: details.permissions)]
        guard !options.removesExtensions else { return result }

        let archive = try ZipReader(url: ipa)
        for entry in archive.entries where entry.path.hasSuffix(".appex/Info.plist") {
            // Payload, the app, and then where it is in there.
            let folder = entry.path.dropLast("/Info.plist".count)
            let path = folder.split(separator: "/").dropFirst(2).joined(separator: "/")
            guard options.leavesOut?.contains(path) != true,
                  let data = try archive.contents(of: entry.path),
                  let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let original = info["CFBundleIdentifier"] as? String, let executable = info["CFBundleExecutable"] as? String
            else { continue }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("details-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: file) }
            var permissions: [String] = []
            if try archive.extract("\(folder)/\(executable)", to: file), (try? MachO.thin(file)) != nil { permissions = MachO.entitlements(of: file).keys.sorted() }
            // The same way that the signer renames them.
            let isInside = original == details.bundleID || original.hasPrefix(details.bundleID + ".")
            result.append(.init(id: isInside ? id + original.dropFirst(details.bundleID.count) : original, name: (path as NSString).lastPathComponent.replacingOccurrences(of: ".appex", with: ""), permissions: permissions))
        }
        return result
    }
}
