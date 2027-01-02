import Foundation
import PinionArchive

/// Something that changes how an app works, unpacked and ready to go into one.
public struct Mod: Sendable {
    /// The folder with everything named in `contents`.
    public let files: URL
    public let contents: Contents

    public init(files: URL, contents: Contents) {
        self.files = files
        self.contents = contents
    }

    public struct Contents: Codable, Sendable, Equatable {
        public var name: String
        public var version: String?
        public var author: String?
        public var about: String?
        /// The package's identifier, for one that came as a `.deb`.
        public var packageID: String?
        public var items: [Item]
        /// The apps it's made for, by bundle ID. Empty if it doesn't say.
        public var apps: [String]
        /// What it uses that isn't part of it, by file name.
        public var needs: [String]
        /// It relies on ElleKit, which Pinion adds.
        public var usesHooks: Bool

        public init(
            name: String, version: String? = nil, author: String? = nil, about: String? = nil, packageID: String? = nil,
            items: [Item], apps: [String] = [], needs: [String] = [], usesHooks: Bool = false
        ) {
            self.name = name
            self.version = version
            self.author = author
            self.about = about
            self.packageID = packageID
            self.items = items
            self.apps = apps
            self.needs = needs
            self.usesHooks = usesHooks
        }
    }

    public struct Item: Codable, Sendable, Equatable, Hashable {
        public enum Kind: String, Codable, Sendable {
            /// Loaded when the app starts.
            case library
            /// Loaded by something else, when that needs it.
            case support
            case framework
            /// Pictures, translations and such.
            case bundle
        }
        public var name: String
        public var kind: Kind

        public init(name: String, kind: Kind) {
            self.name = name
            self.kind = kind
        }

        /// Throws if it's somewhere else than in `folder`, or has links that lead out of it. What a backup says could be anything.
        public func check(in folder: URL) throws {
            let problem = SigningError("\(name) has a name in it that isn't safe to use.")
            guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else { throw problem }
            let files = FileManager.default, place = folder.appendingPathComponent(name)
            guard (try? files.destinationOfSymbolicLink(atPath: place.path)) == nil else { throw problem }
            var links: [String: String] = [:]
            for path in (try? files.subpathsOfDirectory(atPath: place.path)) ?? [] {
                if let target = try? files.destinationOfSymbolicLink(atPath: place.appendingPathComponent(path).path) { links[path] = target }
            }
            guard links.keys.allSatisfy({ ZipReader.staysInside($0, links: links) }) else { throw problem }
        }
    }

    static let hooksPath = "CydiaSubstrate.framework/CydiaSubstrate"

    /// Whether it's one of the names that ElleKit goes by, or something it stands in for.
    static func isHooks(_ path: String) -> Bool {
        ["CydiaSubstrate", "libsubstrate.dylib", "libellekit.dylib", "libhooker.dylib", "libblackjack.dylib"].contains((path as NSString).lastPathComponent)
    }

    /// A library's own name, such as `Kit.framework/Kit`, and the file or folder that holds it.
    static func name(ofLibrary path: String) -> (first: String, whole: String) {
        let parts = path.split(separator: "/").map(String.init)
        let start = parts.lastIndex { $0.hasSuffix(".framework") } ?? max(0, parts.count - 1)
        return (parts.isEmpty ? "" : parts[start], parts[start...].joined(separator: "/"))
    }
}

// MARK: - Importing

extension Mod {
    /// Reads a `.dylib`, a `.deb`, or a `.zip` of any of these or of frameworks and bundles.
    /// - Parameters:
    ///   - folder: Where to put what's in it. Made by this, and only left there if all goes well.
    ///   - isSystem: Whether iOS comes with the library at a path that starts with `/usr/lib/`.
    public init(importing url: URL, into folder: URL, isSystem: (String) -> Bool = { _ in true }) throws {
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent("Mod-\(UUID().uuidString)")
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }
        do {
            var importer = Importer(work: work, folder: folder, fallbackName: url.deletingPathExtension().lastPathComponent)
            try importer.take(url)
            self.init(files: folder, contents: try importer.finish(isSystem: isSystem))
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
    }

    private struct Importer {
        let work: URL
        let folder: URL
        let fallbackName: String
        private let files = FileManager.default
        private var items: [Item] = []
        private var apps: Set<String> = []
        private var fields: [String: String] = [:]
        /// How much more it may unpack to, with everything that's inside of each other.
        private var left = UnpackSize.mod

        init(work: URL, folder: URL, fallbackName: String) {
            self.work = work
            self.folder = folder
            self.fallbackName = fallbackName
        }

        mutating func take(_ url: URL) throws {
            switch url.pathExtension.lowercased() {
            case "dylib": try add(url, .library)
            case "deb":
                let deb = try DebReader(url: url)
                let place = work.appendingPathComponent(UUID().uuidString)
                try deb.extract(to: place, limit: left)
                left -= deb.unpackedSize
                if fields.isEmpty { fields = deb.fields }
                try takePackage(place)
            case "zip":
                let place = work.appendingPathComponent(UUID().uuidString)
                let archive = try ZipReader(url: url)
                try archive.extract(to: place, limit: left)
                left -= archive.unpackedSize
                try takeEverything(place)
            default: throw SigningError("\(url.lastPathComponent) isn't a mod. Choose a .dylib, .deb or .zip file.")
            }
        }

        /// Looks where packages put things on a jailbroken phone.
        private mutating func takePackage(_ root: URL) throws {
            for path in ["Library/MobileSubstrate/DynamicLibraries", "usr/lib/TweakInject"] {
                for url in children(root.appendingPathComponent(path)) where url.pathExtension == "dylib" {
                    try add(url, .library)
                    let filter = url.deletingPathExtension().appendingPathExtension("plist")
                    if
                        let data = try? Data(contentsOf: filter),
                        let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
                    {
                        apps.formUnion((plist["Filter"] as? [String: Any])?["Bundles"] as? [String] ?? [])
                    }
                }
            }
            for url in children(root.appendingPathComponent("Library/Frameworks")) where url.pathExtension == "framework" { try add(url, .framework) }
            for url in children(root.appendingPathComponent("usr/lib")) where url.pathExtension == "dylib" { try add(url, .support) }
            try takeBundles(root.appendingPathComponent("Library/Application Support"))
        }

        private mutating func takeBundles(_ folder: URL) throws {
            for url in children(folder) where isFolder(url) {
                if url.pathExtension == "bundle" { try add(url, .bundle) } else { try takeBundles(url) }
            }
        }

        private mutating func takeEverything(_ folder: URL) throws {
            for url in children(folder) where url.lastPathComponent != "__MACOSX" {
                switch url.pathExtension.lowercased() {
                case "framework" where isFolder(url): try add(url, .framework)
                case "bundle" where isFolder(url): try add(url, .bundle)
                case "dylib", "deb": try take(url)
                case _ where isFolder(url): try takeEverything(url)
                default: break
                }
            }
        }

        private mutating func add(_ url: URL, _ kind: Item.Kind) throws {
            let name = url.lastPathComponent
            // Pinion has its own copy, which works without a jailbreak.
            guard name != "CydiaSubstrate.framework", !Mod.isHooks(name), !items.contains(where: { $0.name == name }) else { return }
            let destination = folder.appendingPathComponent(name)
            try files.copyItem(at: url, to: destination)
            for binary in try binaries(in: destination) {
                try MachO.thin(binary)
                guard try !MachO.isARM64e(binary) else {
                    throw SigningError("\(name) only works in Apple's own apps on a jailbroken phone. Look for a version made for arm64.")
                }
            }
            if kind != .bundle, try !isFolder(destination) && binaries(in: destination).isEmpty { throw SigningError("\(name) isn't a library.") }
            items.append(Item(name: name, kind: kind))
        }

        func finish(isSystem: (String) -> Bool) throws -> Contents {
            guard items.contains(where: { $0.kind != .bundle }) else {
                throw SigningError("There's nothing in this file that can go into an app.")
            }
            let own = Set(items.map(\.name))
            var needs: Set<String> = []
            var usesHooks = false
            for item in items where item.kind != .bundle {
                for binary in try binaries(in: folder.appendingPathComponent(item.name)) {
                    for library in try MachO.libraries(of: binary) {
                        if Mod.isHooks(library.path) { usesHooks = true; continue }
                        let name = Mod.name(ofLibrary: library.path).first
                        let isKnown = own.contains(name) || library.path.hasPrefix("/System/") || name.hasPrefix("libswift")
                            || library.path.hasPrefix("/usr/lib/") && isSystem(library.path)
                        if !isKnown, !library.isOptional { needs.insert(name) }
                    }
                }
            }
            return Contents(
                name: fields["Name"] ?? fields["Package"] ?? fallbackName, version: fields["Version"],
                // Written as `Name <address>`
                author: (fields["Author"] ?? fields["Maintainer"])?.split(separator: "<").first.map { $0.trimmingCharacters(in: .whitespaces) },
                about: fields["Description"], packageID: fields["Package"],
                items: items, apps: apps.sorted(), needs: needs.sorted(), usesHooks: usesHooks
            )
        }

        private func binaries(in url: URL) throws -> [URL] {
            guard isFolder(url) else { return MachO.isMachO(url) ? [url] : [] }
            return try files.subpathsOfDirectory(atPath: url.path).map { url.appendingPathComponent($0) }.filter { !isFolder($0) && MachO.isMachO($0) }
        }

        private func children(_ folder: URL) -> [URL] {
            ((try? files.contentsOfDirectory(atPath: folder.path)) ?? []).sorted().map { folder.appendingPathComponent($0) }
        }

        private func isFolder(_ url: URL) -> Bool {
            var isFolder: ObjCBool = false
            return files.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue
        }
    }
}

// MARK: - Checking

extension Mod {
    /// What could go wrong with these mods in one app.
    public static func problems(with mods: [Contents], bundleID: String) -> [String] {
        var result: [String] = []
        let all = Set(mods.flatMap { $0.items.map(\.name) })
        for mod in mods {
            let missing = mod.needs.filter { !all.contains($0) }
            if !missing.isEmpty { result.append("\(mod.name) needs \(missing.joined(separator: ", ")). Add that as a mod too, unless the app has it already.") }
            // Some are made for every app that uses a framework, and list that instead.
            if !mod.apps.isEmpty, !mod.apps.contains(bundleID), !mod.apps.contains(where: { $0.hasPrefix("com.apple.") }) {
                result.append("\(mod.name) is made for another app.")
            }
        }
        var owners: [String: String] = [:]
        for mod in mods {
            for item in mod.items {
                if let other = owners[item.name], other != mod.name { result.append("\(other) and \(mod.name) both have \(item.name). The one from \(mod.name) is used.") }
                owners[item.name] = mod.name
            }
        }
        return result
    }
}
