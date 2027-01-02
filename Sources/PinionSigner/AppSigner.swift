import Foundation
import PinionArchive

/// How one app is signed. Kept with the app, so that it's signed the same way next time.
public struct SigningOptions: Sendable, Codable, Equatable {
    /// Signs the app under another identifier, and its extensions to match.
    public var bundleID: String?
    /// The name shown under the icon.
    public var name: String?
    /// Leaves out widgets, share sheets and other extensions, which often need permissions of their own.
    public var removesExtensions = false

    // These came later, so apps that were set up before won't have them. Nil is "as it is in the app".
    /// Whether it has the design that came with iOS 26.
    public var usesGlass: Bool?
    /// "Light" or "Dark", whatever the device uses.
    public var appearance: String?
    /// Shows its documents in Files.
    public var sharesFiles: Bool?
    /// Lets it draw 120 times a second.
    public var isSmooth: Bool?
    /// Lets it use more memory, if the profile does.
    public var getsMoreMemory: Bool?
    public var runsOnAnyDevice: Bool?
    public var runsOnAnyVersion: Bool?
    /// Goes after the bundle ID, so that Apple can't match it to an app in the App Store. The same each time, or updates would
    /// install as new apps.
    public var ppqSuffix: String?
    /// The version to show instead of its own.
    public var version: String?
    public var isGame: Bool?
    /// Takes the whole screen on an iPad.
    public var isFullScreen: Bool?
    /// Fills the unfolded iPhone Duo.
    public var fillsDuo: Bool?
    /// Leaves links to the app to others.
    public var refusesLinks: Bool?
    /// Gets everything the profile allows, whether it asks or not.
    public var getsEverything: Bool?
    public var leavesOutGroups: Bool?
    public var leavesOutProfile: Bool?
    /// Puts mods in its extensions as well.
    public var modsExtensions: Bool?
    /// Libraries and extensions to leave out, by where they are in the app.
    public var leavesOut: [String]?
    /// Lets it into keychain groups that other apps use as well. Someone has to choose this for each app, so it's never in a preset.
    public var sharesLogins: Bool?

    public static func newSuffix() -> String {
        let letters = "abcdefghijklmnopqrstuvwxyz"
        return String(letters.randomElement()!) + String((0..<5).map { _ in (letters + "0123456789").randomElement()! })
    }

    /// What an app is signed as.
    public func bundleID(for original: String) -> String {
        [bundleID ?? original, ppqSuffix].compactMap(\.self).joined(separator: ".")
    }

    public init(bundleID: String? = nil, name: String? = nil, removesExtensions: Bool = false) {
        self.bundleID = bundleID
        self.name = name
        self.removesExtensions = removesExtensions
    }
}

public struct SignedApp: Sendable {
    /// The folder that holds `Payload`.
    public let folder: URL
    public let app: URL
    public let name: String
    public let bundleID: String
    public let version: String
    /// What's known about the files, by their path in `folder`.
    public let digests: [String: FileDigest]
    public let timings: [Timing]

    public struct Timing: Sendable {
        public let step: String
        public let seconds: Double

        public init(step: String, seconds: Double) {
            self.step = step
            self.seconds = seconds
        }
    }
}

/// Signs an app and everything inside it.
public struct AppSigner: Sendable {
    public let identity: any SigningIdentity
    public let profile: ProvisioningProfile
    /// More of them for the same certificate. Each app and extension gets the one that fits it best.
    public let others: [ProvisioningProfile]
    /// The bundle ID of the app that's doing this. Nothing else is signed as that, or gets into its keychain, where the certificates are.
    public let own: String?
    /// Keychain groups of other apps, which aren't given to this one. In small letters and without a team.
    public let apart: Set<String>

    /// Throws if these couldn't produce an app that opens.
    public init(identity: any SigningIdentity, profile: ProvisioningProfile, others: [ProvisioningProfile] = [], keeping own: String? = nil, apart: Set<String> = [], now: Date = Date()) throws {
        guard profile.certificates.contains(identity.certificate.der) else {
            throw SigningError("This provisioning profile is for a different certificate.")
        }
        guard identity.certificate.expires > now else { throw SigningError("The certificate has expired.") }
        guard profile.expires > now else { throw SigningError("The provisioning profile has expired.") }
        self.identity = identity
        self.profile = profile
        self.own = own
        self.apart = apart
        self.others = others.filter { $0.certificates.contains(identity.certificate.der) && $0.expires > now }
    }

    func profile(for bundleID: String) -> ProvisioningProfile { ProvisioningProfile.best(of: [profile] + others, for: bundleID) ?? profile }

    /// Bundle IDs that only differ in their capitals may count as the same one.
    static func isSame(_ bundleID: String, _ own: String?) -> Bool { own.map { bundleID.lowercased() == $0.lowercased() } ?? false }

    /// Throws if an app would take the place of the one that's signing it.
    public static func check(_ bundleID: String, keeping own: String?) throws {
        guard isSame(bundleID, own) else { return }
        throw SigningError("This app uses Pinion's own ID, so it could replace Pinion and read your certificates. To update Pinion itself, use its page in Settings.")
    }

    /// Unpacks an IPA into `folder` and signs it there.
    /// - Parameters:
    ///   - icon: What to show on the Home Screen instead of the app's own icon.
    ///   - mods: What to add to the app. Of files with the same name, the last one counts.
    ///   - hooks: A zip with the `CydiaSubstrate.framework` to add for mods that need it.
    ///   - allowed: How much it may unpack to, if someone said that it's fine for it to be more than usual.
    public func sign(ipa: URL, in folder: URL, options: SigningOptions = .init(), icon: CustomIcon? = nil, mods: [Mod] = [], hooks: URL? = nil, allowed: Int? = nil, date: Date = Date()) throws -> SignedApp {
        let clock = ContinuousClock()
        var digests: [String: FileDigest] = [:]
        let archive = try ZipReader(url: ipa)
        // The file itself has the last word, whatever was known about it before.
        guard !UnpackSize.needsAsking(archive.unpackedSize, file: archive.fileSize, allowed: allowed) else {
            throw SigningError("This unpacks to \(UnpackSize.text(archive.unpackedSize)), which is a lot. Open it in the library to go on.")
        }
        let unpacking = try clock.measure { digests = try archive.extract(to: folder, limit: .max) }

        // Anything beside the app isn't part of it, and iOS doesn't want it back.
        let files = FileManager.default
        for name in try files.contentsOfDirectory(atPath: folder.path) where name != "Payload" {
            try files.removeItem(at: folder.appendingPathComponent(name))
        }
        let payload = folder.appendingPathComponent("Payload")
        let apps = ((try? files.contentsOfDirectory(atPath: payload.path)) ?? []).filter { $0.hasSuffix(".app") }
        guard apps.count == 1 else { throw SigningError("This IPA doesn't have an app in it.") }

        var signing = Signing(signer: self, options: options, icon: icon, mods: mods, hooks: hooks, date: date, root: folder, digests: digests)
        let app = payload.appendingPathComponent(apps[0])
        var info: [String: Any] = [:]
        let time = try clock.measure { info = try signing.run(app) }
        return SignedApp(
            folder: folder,
            app: app,
            name: info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? apps[0],
            bundleID: info["CFBundleIdentifier"] as? String ?? "",
            version: info["CFBundleShortVersionString"] as? String ?? info["CFBundleVersion"] as? String ?? "1.0",
            digests: signing.digests,
            timings: [
                .init(step: "Unpack", seconds: unpacking.seconds),
                .init(step: "Sign", seconds: time.seconds),
            ]
        )
    }
}

extension Duration {
    public var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}

/// One run of the signer over one app.
private struct Signing {
    let signer: AppSigner
    let options: SigningOptions
    let icon: CustomIcon?
    let mods: [Mod]
    let hooks: URL?
    let date: Date
    let root: URL
    var digests: [String: FileDigest]
    /// What the app itself is signed as.
    private var host = ""
    private let files = FileManager.default

    init(signer: AppSigner, options: SigningOptions, icon: CustomIcon?, mods: [Mod], hooks: URL?, date: Date, root: URL, digests: [String: FileDigest]) {
        self.signer = signer
        self.options = options
        self.icon = icon
        self.mods = mods
        self.hooks = hooks
        self.date = date
        self.root = root
        self.digests = digests
    }

    private static let bundleKinds: Set<String> = ["app", "appex", "framework", "xctest"]

    mutating func run(_ app: URL) throws -> [String: Any] {
        try prepare(app)
        let paths = try files.subpathsOfDirectory(atPath: app.path)

        // Every bundle, deepest first: each one's signature covers what's inside it.
        var bundles = paths.filter { path in
            Self.bundleKinds.contains((path as NSString).pathExtension)
                && files.fileExists(atPath: app.appendingPathComponent(path).appendingPathComponent("Info.plist").path)
        }
        bundles.sort { $0.split(separator: "/").count > $1.split(separator: "/").count }

        var executables = Set<String>()
        for bundle in bundles + [""] {
            if let name = try info(app.appendingPathComponent(bundle))["CFBundleExecutable"] as? String {
                executables.insert(bundle.isEmpty ? name : "\(bundle)/\(name)")
            }
        }

        // Loose libraries belong to whichever bundle they're in, so they come before all of them.
        for path in paths where !executables.contains(path) {
            let url = app.appendingPathComponent(path)
            guard isPlainFile(url), MachO.isMachO(url) else { continue }
            try MachO.thin(url)
            try signature((path as NSString).lastPathComponent.replacingOccurrences(of: ".dylib", with: "")).sign(url)
            forget(url)
        }
        for bundle in bundles { try sign(app.appendingPathComponent(bundle), isApp: false) }
        try sign(app, isApp: true)
        return try info(app)
    }

    // MARK: Preparing

    private mutating func prepare(_ app: URL) throws {
        var details = try info(app)
        guard let original = details["CFBundleIdentifier"] as? String else {
            throw SigningError("The app doesn't have an identifier.")
        }

        // Left over from the App Store: the old signatures, profiles and encryption details.
        for path in try files.subpathsOfDirectory(atPath: app.path) {
            let name = (path as NSString).lastPathComponent
            let url = app.appendingPathComponent(path)
            if name == "_CodeSignature" || name == "SC_Info" || name == "embedded.mobileprovision", files.fileExists(atPath: url.path) {
                try remove(url)
            }
        }

        if options.removesExtensions {
            for name in ["PlugIns", "Extensions", "Watch"] {
                let folder = app.appendingPathComponent(name)
                if files.fileExists(atPath: folder.path) { try remove(folder) }
            }
        }
        try leaveOut(from: app)
        if let icon {
            for (name, data) in icon.files {
                let url = app.appendingPathComponent(name)
                try data.write(to: url)
                forget(url)
            }
            CustomIcon.use(in: &details)
        }
        if let name = options.name {
            details["CFBundleDisplayName"] = name
            // A name for the phone's language would be shown instead.
            for path in try files.contentsOfDirectory(atPath: app.path) where path.hasSuffix(".lproj") {
                let url = app.appendingPathComponent(path).appendingPathComponent("InfoPlist.strings")
                guard
                    let data = try? Data(contentsOf: url),
                    var strings = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                    strings["CFBundleDisplayName"] != nil
                else { continue }
                strings["CFBundleDisplayName"] = name
                try PropertyListSerialization.data(fromPropertyList: strings, format: .binary, options: 0).write(to: url)
                forget(url)
            }
        }

        options.apply(to: &details)
        if let usesGlass = options.usesGlass, let name = details["CFBundleExecutable"] as? String {
            let executable = app.appendingPathComponent(name)
            try MachO.thin(executable)
            // iOS only gives the new design to apps that were built for 26 or later, and only lets those built for 26 refuse it.
            try MachO.changeSDK(of: executable, to: 26 << 16) { usesGlass ? $0 >> 16 < 26 : $0 >> 16 > 26 }
            forget(executable)
        }
        if options.fillsDuo == true, options.usesGlass != false, let name = details["CFBundleExecutable"] as? String {
            let executable = app.appendingPathComponent(name), first: UInt32 = 27 << 16 | 1 << 8
            try MachO.thin(executable)
            try MachO.changeSDK(of: executable, to: first) { $0 < first }
            forget(executable)
        }
        if options.runsOnAnyVersion == true {
            for path in try files.subpathsOfDirectory(atPath: app.path) where path.hasSuffix(".appex") {
                let bundle = app.appendingPathComponent(path)
                guard var inner = try? info(bundle) else { continue }
                inner["MinimumOSVersion"] = details["MinimumOSVersion"]
                try save(inner, to: bundle)
            }
        }

        // Limits the app to certain models, whatever it would run on.
        details["UISupportedDevices"] = nil
        let identifier = options.bundleID(for: original)
        try AppSigner.check(identifier, keeping: signer.own)
        host = identifier
        if identifier != original {
            details["CFBundleIdentifier"] = identifier
            for path in try files.subpathsOfDirectory(atPath: app.path) where ["app", "appex"].contains((path as NSString).pathExtension) {
                let bundle = app.appendingPathComponent(path)
                guard var inner = try? info(bundle) else { continue }
                func renamed(_ value: Any?) -> Any? {
                    guard let text = value as? String, text == original || text.hasPrefix(original + ".") else { return value }
                    return identifier + text.dropFirst(original.count)
                }
                inner["CFBundleIdentifier"] = renamed(inner["CFBundleIdentifier"])
                inner["WKCompanionAppBundleIdentifier"] = renamed(inner["WKCompanionAppBundleIdentifier"])
                try save(inner, to: bundle)
            }
        }
        try save(details, to: app)
        if !mods.isEmpty {
            guard let executable = details["CFBundleExecutable"] as? String else { throw SigningError("The app's executable is missing.") }
            try addMods(to: app, executable: executable)
        }

        guard options.leavesOutProfile != true else { return }
        let main = signer.profile(for: identifier)
        func embed(_ profile: ProvisioningProfile, in bundle: URL) throws {
            let destination = bundle.appendingPathComponent("embedded.mobileprovision")
            try profile.data.write(to: destination)
            forget(destination)
        }
        try embed(main, in: app)
        // Extensions that have none of their own open with the app's. A free account's has just the one ID in it, so they get a copy.
        let shares = main.isFree && main.onlyBundleID != nil
        guard !signer.others.isEmpty || shares else { return }
        for path in try files.subpathsOfDirectory(atPath: app.path) where path.hasSuffix(".appex") {
            let bundle = app.appendingPathComponent(path)
            guard let inner = try? info(bundle)["CFBundleIdentifier"] as? String, case let profile = signer.profile(for: inner), profile.data != main.data || shares else { continue }
            try embed(profile, in: bundle)
        }
    }

    /// Takes out libraries and extensions, and has whatever loaded them do without.
    private mutating func leaveOut(from app: URL) throws {
        var libraries: Set<Substring> = []
        for path in options.leavesOut ?? [] {
            let parts = path.split(separator: "/")
            guard let name = parts.last, !parts.contains(".."), [".framework", ".dylib", ".appex"].contains(where: name.hasSuffix) else { continue }
            let url = app.appendingPathComponent(path)
            guard files.fileExists(atPath: url.path) else { continue }
            try remove(url)
            if !name.hasSuffix(".appex") { libraries.insert(name) }
        }
        guard !libraries.isEmpty else { return }
        for path in try files.subpathsOfDirectory(atPath: app.path) {
            let url = app.appendingPathComponent(path)
            guard isPlainFile(url), MachO.isMachO(url) else { continue }
            try MachO.thin(url)
            try MachO.makeOptional(in: url) { $0.hasPrefix("/System/") ? false : !libraries.isDisjoint(with: $0.split(separator: "/")) }
            forget(url)
        }
    }

    // MARK: Mods

    private mutating func addMods(to app: URL, executable: String) throws {
        let frameworks = app.appendingPathComponent("Frameworks")
        try files.createDirectory(at: frameworks, withIntermediateDirectories: true)

        var added: Set<URL> = []
        var loaded: [String] = []
        for mod in mods {
            for item in mod.contents.items {
                try item.check(in: mod.files)
                let to = (item.kind == .bundle ? app : frameworks).appendingPathComponent(item.name)
                if files.fileExists(atPath: to.path) { try remove(to) }
                try files.copyItem(at: mod.files.appendingPathComponent(item.name), to: to)
                var binary = to, name = item.name
                if item.kind == .framework {
                    guard let executable = try? info(to)["CFBundleExecutable"] as? String else { continue }
                    binary = to.appendingPathComponent(executable)
                    name += "/" + executable
                }
                if item.kind != .bundle { added.insert(binary) }
                if item.kind == .library || item.kind == .framework, !loaded.contains(name) { loaded.append(name) }
            }
        }

        // Mods are made for a jailbroken phone, where everything they use has a place of its own. Here
        // it's all in the app's Frameworks folder.
        let present = Set(try files.contentsOfDirectory(atPath: frameworks.path))
        var needsHooks = false
        for url in added {
            let up = url.deletingLastPathComponent().path == frameworks.path ? "" : "../"
            try MachO.changeLibraries(of: url, rename: { path in
                if Mod.isHooks(path) {
                    needsHooks = true
                    return "@loader_path/\(up)\(Mod.hooksPath)"
                }
                let name = Mod.name(ofLibrary: path)
                guard present.contains(name.first), !path.hasPrefix("/System/") else { return nil }
                return "@loader_path/\(up)\(name.whole)"
            })
        }
        if needsHooks, !files.fileExists(atPath: frameworks.appendingPathComponent(Mod.hooksPath).path) {
            guard let hooks else { throw SigningError("One of the mods needs ElleKit, which is missing.") }
            let old = frameworks.appendingPathComponent("CydiaSubstrate.framework")
            if files.fileExists(atPath: old.path) { try remove(old) }
            _ = try ZipReader(url: hooks).extract(to: frameworks)
        }

        // An app that was modded before may load an older copy of the same thing from another place.
        let binary = app.appendingPathComponent(executable)
        try MachO.thin(binary)
        let places = Dictionary(loaded.map { (($0 as NSString).lastPathComponent, "@executable_path/Frameworks/\($0)") }) { $1 }
        try MachO.changeLibraries(of: binary, adding: loaded.map { "@executable_path/Frameworks/\($0)" }, rename: { path in
            path.hasPrefix("@") ? places[(path as NSString).lastPathComponent] : nil
        })
        forget(binary)

        guard options.modsExtensions == true else { return }
        for path in try files.subpathsOfDirectory(atPath: app.path) where path.hasSuffix(".appex") {
            let bundle = app.appendingPathComponent(path)
            guard let name = try? info(bundle)["CFBundleExecutable"] as? String else { continue }
            let inner = bundle.appendingPathComponent(name)
            let up = String(repeating: "../", count: path.split(separator: "/").count)
            try MachO.thin(inner)
            // One without room for it is better off as it was.
            try? MachO.changeLibraries(of: inner, adding: loaded.map { "@executable_path/\(up)Frameworks/\($0)" })
            forget(inner)
        }
    }

    // MARK: Signing

    private mutating func sign(_ bundle: URL, isApp: Bool) throws {
        let details = try info(bundle)
        guard let name = details["CFBundleExecutable"] as? String else { return }
        let executable = bundle.appendingPathComponent(name)
        guard isPlainFile(executable), MachO.isMachO(executable) else {
            if isApp { throw SigningError("The app's executable is missing.") }
            return
        }
        // Read before anything changes, as signing replaces it.
        try MachO.thin(executable)
        let identifier = details["CFBundleIdentifier"] as? String ?? name
        var requested = MachO.entitlements(of: executable)
        if isApp, options.getsMoreMemory == true {
            for permission in ExtraOption.memoryPermissions { requested[permission] = true }
        }
        if isApp, options.getsEverything == true { requested.merge(ExtraOption.others(in: signer.profile(for: identifier))) { own, _ in own } }
        if options.leavesOutGroups == true { requested[ExtraOption.appGroups] = nil }

        let resources = try ResourceSeal.make(try contents(of: bundle, except: name), executable: name)
        let folder = bundle.appendingPathComponent("_CodeSignature")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try resources.write(to: folder.appendingPathComponent("CodeResources"))
        forget(folder.appendingPathComponent("CodeResources"))

        var signature = signature(identifier)
        signature.infoPlist = try Data(contentsOf: bundle.appendingPathComponent("Info.plist"))
        signature.resources = resources
        if ["app", "appex"].contains(bundle.pathExtension) {
            try AppSigner.check(identifier, keeping: signer.own)
            signature.entitlements = signer.profile(for: identifier).entitlements(for: identifier, requested: requested, host: isApp ? nil : host, keeping: signer.own, apart: signer.apart)
        }
        try signature.sign(executable)
        // Some IPAs are packed without it, and iOS won't open an app that isn't executable.
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        forget(executable)
    }

    private func signature(_ identifier: String) -> CodeSignature {
        CodeSignature(identifier: identifier, teamID: signer.profile.teamID, identity: signer.identity, date: date)
    }

    /// Everything in a bundle, hashing only the files that have changed since they were unpacked.
    private mutating func contents(of bundle: URL, except executable: String) throws -> [ResourceSeal.File] {
        var result: [ResourceSeal.File] = []
        var missing: [(path: String, url: URL)] = []
        for path in try files.subpathsOfDirectory(atPath: bundle.path) where path != executable {
            let url = bundle.appendingPathComponent(path)
            if let link = try? files.destinationOfSymbolicLink(atPath: url.path) {
                result.append(.init(path: path, digest: nil, link: link))
            } else if let digest = digests[key(url)] {
                result.append(.init(path: path, digest: digest, link: nil))
            } else if isPlainFile(url) {
                missing.append((path, url))
            }
        }
        let work = missing
        let found = Locked<[Int: FileDigest]>([:])
        try concurrently(work.count) { index in
            let digest = try FileDigest(contentsOf: work[index].url)
            found.withLock { $0[index] = digest }
        }
        for (index, digest) in found.withLock({ $0 }) {
            digests[key(work[index].url)] = digest
            result.append(.init(path: work[index].path, digest: digest, link: nil))
        }
        return result
    }

    // MARK: Files

    private func key(_ url: URL) -> String { String(url.path.dropFirst(root.path.count + 1)) }
    private mutating func forget(_ url: URL) { digests[key(url)] = nil }

    private mutating func remove(_ url: URL) throws {
        let prefix = key(url)
        try files.removeItem(at: url)
        digests = digests.filter { $0.key != prefix && !$0.key.hasPrefix(prefix + "/") }
    }

    private func isPlainFile(_ url: URL) -> Bool {
        (try? files.attributesOfItem(atPath: url.path)[.type]) as? FileAttributeType == .typeRegular
    }

    private func info(_ bundle: URL) throws -> [String: Any] {
        guard
            let data = try? Data(contentsOf: bundle.appendingPathComponent("Info.plist")),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else {
            throw SigningError("\(bundle.lastPathComponent) doesn't have a readable Info.plist.")
        }
        // It's read and written, so it has to be in there.
        if let name = plist["CFBundleExecutable"] as? String, name.split(separator: "/").contains("..") {
            throw SigningError("\(bundle.lastPathComponent) has a name in it that isn't safe to use.")
        }
        return plist
    }

    private mutating func save(_ info: [String: Any], to bundle: URL) throws {
        let url = bundle.appendingPathComponent("Info.plist")
        try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0).write(to: url)
        forget(url)
    }
}
