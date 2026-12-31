import Foundation
import PinionArchive

/// What's inside an app, as far as it matters to someone who's about to install it.
public struct AppContents: Sendable, Codable, Equatable {
    public struct Library: Sendable, Codable, Equatable, Identifiable {
        /// Where it is in the app, such as `Frameworks/Tweak.dylib`.
        public var path: String
        public var size: Int
        /// The app loads it when it opens.
        public var isLoaded: Bool
        /// It's loaded after everything of iOS's own, which is where tools that add mods put them.
        public var looksAdded: Bool

        public var id: String { path }
        public var name: String { (path as NSString).lastPathComponent }
        /// Apps are nearly always built with frameworks of their own, and don't open without them.
        public var isRemovable: Bool { looksAdded || name.hasSuffix(".dylib") && !name.hasPrefix("libswift") }
    }

    public struct Extension: Sendable, Codable, Equatable, Identifiable {
        public var path: String
        public var name: String
        /// Such as `com.apple.share-services`.
        public var kind: String

        public var id: String { path }
    }

    public var libraries: [Library]
    public var extensions: [Extension]
    /// What it can ask for, such as `NSCameraUsageDescription`, with the reason it gives.
    public var privacy: [String: String]
    /// What its links start with.
    public var schemes: [String]

    init(_ info: [String: Any], in archive: ZipReader, at app: String, loads: [String]) {
        var sizes: [String: Int] = [:]
        for entry in archive.entries where entry.path.hasPrefix(app + "/") && !entry.isDirectory {
            let parts = entry.path.dropFirst(app.count + 1).split(separator: "/").map(String.init)
            let start = parts.first == "Frameworks" ? 1 : 0
            guard parts.count > start, parts[start].hasSuffix(".framework") || (parts.count == start + 1 && parts[start].hasSuffix(".dylib")) else { continue }
            sizes[parts[...start].joined(separator: "/"), default: 0] += entry.size
        }
        func isSystem(_ path: String) -> Bool { path.hasPrefix("/System/") || path.hasPrefix("/usr/lib/") }
        let lastOfSystem = loads.lastIndex(where: isSystem) ?? -1
        libraries = sizes.map { path, size in
            let name = (path as NSString).lastPathComponent
            let place = loads.lastIndex { !isSystem($0) && $0.split(separator: "/").contains(Substring(name)) }
            return Library(path: path, size: size, isLoaded: place != nil, looksAdded: !name.hasPrefix("libswift") && place.map { $0 > lastOfSystem } ?? false)
        }.sorted { $0.path < $1.path }

        extensions = archive.entries.compactMap { entry in
            guard entry.path.hasPrefix(app + "/"), entry.path.hasSuffix(".appex/Info.plist"),
                  let data = try? archive.contents(of: entry.path),
                  let inner = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { return nil }
            let path = String(entry.path.dropFirst(app.count + 1).dropLast("/Info.plist".count))
            let kind = (inner["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"] as? String
                ?? (inner["EXAppExtensionAttributes"] as? [String: Any])?["EXExtensionPointIdentifier"] as? String
            return Extension(path: path, name: ((path as NSString).lastPathComponent as NSString).deletingPathExtension, kind: kind ?? "")
        }.sorted { $0.path < $1.path }

        privacy = info.reduce(into: [:]) { result, item in
            if item.key.hasPrefix("NS"), item.key.hasSuffix("UsageDescription"), let reason = item.value as? String { result[item.key] = reason }
        }
        schemes = Set((info["CFBundleURLTypes"] as? [[String: Any]] ?? []).flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }).sorted()
    }

    init(libraries: [Library] = [], extensions: [Extension] = [], privacy: [String: String] = [:], schemes: [String] = []) {
        self.libraries = libraries
        self.extensions = extensions
        self.privacy = privacy
        self.schemes = schemes
    }

    private static let privacyNames = [
        "NSCameraUsageDescription": "Camera", "NSMicrophoneUsageDescription": "Microphone", "NSPhotoLibraryUsageDescription": "Photos",
        "NSPhotoLibraryAddUsageDescription": "Saving to Photos", "NSContactsUsageDescription": "Contacts", "NSCalendarsUsageDescription": "Calendar",
        "NSCalendarsFullAccessUsageDescription": "Calendar", "NSCalendarsWriteOnlyAccessUsageDescription": "Adding to Calendar",
        "NSRemindersUsageDescription": "Reminders", "NSRemindersFullAccessUsageDescription": "Reminders",
        "NSLocationWhenInUseUsageDescription": "Location while open", "NSLocationAlwaysAndWhenInUseUsageDescription": "Location at any time",
        "NSLocationAlwaysUsageDescription": "Location at any time", "NSLocationUsageDescription": "Location", "NSMotionUsageDescription": "Motion and fitness",
        "NSBluetoothAlwaysUsageDescription": "Bluetooth", "NSBluetoothPeripheralUsageDescription": "Bluetooth", "NSLocalNetworkUsageDescription": "Devices on your network",
        "NSFaceIDUsageDescription": "Face ID", "NSSpeechRecognitionUsageDescription": "Speech recognition", "NSSiriUsageDescription": "Siri",
        "NSAppleMusicUsageDescription": "Music and media", "NSHealthShareUsageDescription": "Reading Health", "NSHealthUpdateUsageDescription": "Writing to Health",
        "NSHomeKitUsageDescription": "Home", "NSUserTrackingUsageDescription": "Tracking you across apps", "NSFocusStatusUsageDescription": "Focus status",
        "NSNearbyInteractionUsageDescription": "Nearby devices", "NFCReaderUsageDescription": "NFC",
    ]

    /// Such as "Camera".
    public static func name(ofPrivacy key: String) -> String {
        if let name = privacyNames[key] { return name }
        // The parts of the technical name are words, more or less.
        let words = key.dropFirst(2).dropLast("UsageDescription".count)
        return words.reduce(into: "") { $0 += $1.isUppercase && $0.last?.isLowercase == true ? " \($1)" : "\($1)" }
    }
}

/// How one version of an app differs from another.
public struct AppChanges: Sendable, Equatable {
    /// What it can ask for that it couldn't before.
    public var privacy: [String] = []
    public var permissions: [String] = []
    public var addedLibraries: [String] = []
    public var removedLibraries: [String] = []
    public var addedExtensions: [String] = []
    public var removedExtensions: [String] = []
    public var minimumOS: String?

    /// Worth stopping for: it wants something from the person that it didn't before.
    public var needsLook: Bool { !privacy.isEmpty }
    public var isEmpty: Bool { self == AppChanges() }

    public init() {}

    public init(from old: AppDetails, to new: AppDetails) {
        permissions = SigningCheck.noticeable.filter { new.permissions.contains($0.0) && !old.permissions.contains($0.0) }.map(\.1)
        if new.minimumOS != old.minimumOS { minimumOS = new.minimumOS }
        guard let before = old.contents, let after = new.contents else { return }
        let had = Set(before.privacy.keys.map(AppContents.name(ofPrivacy:)))
        privacy = Set(after.privacy.keys.map(AppContents.name(ofPrivacy:))).subtracting(had).sorted()
        func added<T: Identifiable>(_ list: [T], since other: [T], _ name: (T) -> String) -> [String] where T.ID == String {
            let known = Set(other.map(\.id))
            return list.filter { !known.contains($0.id) }.map(name)
        }
        addedLibraries = added(after.libraries, since: before.libraries, \.name)
        removedLibraries = added(before.libraries, since: after.libraries, \.name)
        addedExtensions = added(after.extensions, since: before.extensions, \.name)
        removedExtensions = added(before.extensions, since: after.extensions, \.name)
    }
}
