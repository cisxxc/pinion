import Foundation
import PinionArchive
import PinionBackup
import PinionSigner
import PinionSources

/// How one app is set up. Kept in backups, and here for apps that a backup had but this device doesn't yet.
struct Recipe: Codable, Sendable, Identifiable, Equatable {
    var id: UUID
    /// The app's own, whatever it's signed as.
    var bundleID: String
    var name: String
    var options: SigningOptions
    var certificateID: UUID?
    var following: Following?
    var skipped: String?
    var isMuted: Bool?
    var mods: [UUID]?
    var fixesFilePicker: Bool?
    /// The icon that was chosen for it.
    var icon: Data?
    /// The one it's a copy of.
    var copyOf: UUID?
    var isPinned: Bool?
    var group: String?
}

/// What a backup or a settings file says. Everything's optional, so that later versions can add to it.
struct Backup: Codable, Sendable {
    struct Look: Codable, Sendable {
        var mode: String?
        var accent: String?
        var isCompatible: Bool?
        var notifies: Bool?
        var signing: SigningOptions?
        var protection: String?
        var presets: [SigningPreset]?
        var reminds: Bool?
        var ahead: String?
        var keepsPrevious: Bool?
    }
    struct Certificate: Codable, Sendable {
        var id: UUID
        var files: SavedCertificate.Files
        var isPreferred: Bool
    }

    static let format = 1

    var format = Backup.format
    var created = Date.now
    var pinion = OwnUpdate.currentVersion
    var look: Look?
    var sources: [String]?
    var apps: [Recipe]?
    /// The ones in `apps` whose IPA is included, with their other details.
    var library: [LibraryApp]?
    // Only ever in a file with a password:
    var certificates: [Certificate]?
    var mods: [SavedMod]?
    var authority: Data?
    var gitHubToken: String?
    /// The Apple Account, the pairing and the VPN's keys, as they are in the keychain.
    var account: [String: Data]?
    /// Which iPhone they're for.
    var device: String?
}

extension Backup {
    mutating func leaveOutSecrets() {
        (certificates, mods, library, authority, gitHubToken, account, device) = (nil, nil, nil, nil, nil, nil, nil)
        for index in (apps ?? []).indices { apps?[index].mods = nil }
    }
}

/// The parts that people can choose between.
struct BackupParts: Equatable, Sendable {
    var look = true
    var sources = true
    var apps = true
    var certificates = true
    /// The Apple Account, the pairing and so on. They're exported together with the certificates.
    var access = true
    var mods = true
    var files = false
    /// Where apps get their updates from. Whoever runs that place decides what they become, so it's only changed if someone says so.
    var follows = false
}

/// An app that would get its updates from somewhere else after an import.
struct SourceChange: Identifiable {
    var id: UUID
    var name: String
    var from: URL?
    var to: URL
    /// It's in the library already, and isn't only waited for.
    var isHere: Bool
}

/// What a backup brings that whoever made it can use as well, or that changes what's in apps that are here already.
struct BackupAccess: Equatable {
    var account: String?
    var certificates: [String] = []
    var hasConnection = false
    var hasToken = false
    var replacedMods: [String] = []
    /// Apps that are here and would get other mods.
    var moddedApps: [String] = []

    var hasAccess: Bool { account != nil || hasConnection || hasToken }

    /// What it comes down to with these parts, in words.
    func says(_ parts: BackupParts) -> [String] {
        func list(_ names: [String]) -> String { names.formatted(.list(type: .and)) }
        var result: [String] = []
        if parts.access {
            if let account { result.append(String(localized: "Signs Pinion in to \(account).")) }
            if hasConnection { result.append(String(localized: "Uses the pairing and VPN keys in this file.")) }
            if hasToken { result.append(String(localized: "Uses the GitHub token in this file.")) }
        }
        if parts.certificates, !certificates.isEmpty { result.append(String(localized: "Adds these certificates: \(list(certificates)).")) }
        if parts.mods, !replacedMods.isEmpty { result.append(String(localized: "Replaces these mods: \(list(replacedMods)).")) }
        if parts.apps, !moddedApps.isEmpty { result.append(String(localized: "Changes the mods in these apps: \(list(moddedApps)).")) }
        return result
    }
}

/// A file that's been opened, but not used yet.
struct OpenedBackup: Sendable {
    var backup: Backup
    /// Where its mods and apps are. Only there if it had a password.
    var folder: URL?

    func close() { if let folder { try? FileManager.default.removeItem(at: folder) } }
}

extension AppModel {
    /// Makes a file to share.
    /// - Parameter password: Without one, only what's safe for others to see goes in.
    func export(_ parts: BackupParts, password: String?) async throws -> URL {
        var backup = Backup()
        let defaults = UserDefaults.standard
        if parts.look {
            backup.look = .init(
                mode: Appearance.shared.mode.rawValue, accent: Appearance.shared.accent.hex,
                isCompatible: defaults.bool(forKey: Installer.compatibleKey), notifies: UpdateAlerts.isEnabled,
                signing: SigningDefaults.options, protection: SigningDefaults.protection.rawValue,
                presets: SigningDefaults.presets, reminds: UpdateAlerts.remindsAboutCertificates,
                ahead: DownloadsAhead.current.rawValue, keepsPrevious: Library.keepsPrevious
            )
        }
        if parts.sources { backup.sources = sources.all.map(\.url.absoluteString) }
        if parts.apps { backup.apps = library.apps.map { app in
                var recipe = app.recipe
                if app.iconChosen != nil { recipe.icon = try? Data(contentsOf: library.chosenIcon(for: app.id)) }
                return recipe
            } + library.waiting }

        let place = FileManager.default.temporaryDirectory.appendingPathComponent("Backup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let name = "Pinion \(password == nil ? "Settings" : "Backup") \(Date.now.formatted(.iso8601.year().month().day())).pinion"
        let result = place.appendingPathComponent(name)
        guard let password else {
            // These mean nothing to anyone else.
            backup.apps = backup.apps?.map { recipe in
                var recipe = recipe
                recipe.certificateID = nil
                recipe.mods = nil
                recipe.icon = nil
                (recipe.isPinned, recipe.group) = (nil, nil)
                return recipe
            }
            try Self.encoder.encode(backup).write(to: result)
            return result
        }

        if parts.certificates {
            backup.certificates = certificates.all.map { .init(id: $0.id, files: $0.files, isPreferred: $0.id == certificates.preferred?.id) }
            backup.authority = try localCertificate.authority?.saved()
            backup.gitHubToken = GitHubAccess.token
            backup.account = Dictionary(uniqueKeysWithValues: Self.accountItems.compactMap { name in Keychain.general.read(name).map { (name, $0) } })
            backup.device = link.pairing?.model
        }
        var files: [(from: URL, to: String)] = []
        if parts.mods {
            backup.mods = mods.all
            files += mods.all.map { (mods.mod($0).files, "mods/\($0.id)") }
        }
        if parts.apps, parts.files {
            backup.library = library.apps
            for app in library.apps {
                files.append((library.ipa(for: app.id), "apps/\(app.id).ipa"))
                files.append((library.icon(for: app.id), "apps/\(app.id).png"))
            }
        }
        let manifest = try Self.encoder.encode(backup)
        let copies = files
        try await Task.detached(priority: .userInitiated) {
            let manager = FileManager.default
            let folder = place.appendingPathComponent("contents"), zip = place.appendingPathComponent("contents.zip")
            // What's in them is only out in the open for as long as this takes.
            defer { for url in [folder, zip] { try? manager.removeItem(at: url) } }
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try manifest.write(to: folder.appendingPathComponent("backup.json"), options: .completeFileProtection)
            for (from, to) in copies where manager.fileExists(atPath: from.path) {
                let target = folder.appendingPathComponent(to)
                try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try manager.copyItem(at: from, to: target)
            }
            try StoredPackage(folder: folder).write(to: zip)
            try SealedFile.seal(zip, to: result, password: password)
        }.value
        return result
    }

    /// Reads a file without changing anything.
    nonisolated static func openBackup(_ url: URL, password: String?) async throws -> OpenedBackup {
        try await Task.detached(priority: .userInitiated) {
            var data = Data(), folder: URL?
            if SealedFile.isSealed(url) {
                guard let password else { throw SealedFile.WrongPassword() }
                let place = FileManager.default.temporaryDirectory.appendingPathComponent("Backup-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
                let zip = place.appendingPathComponent("contents.zip")
                do {
                    try SealedFile.open(url, to: zip, password: password)
                    let archive = try ZipReader(url: zip)
                    // Pinion doesn't compress them, so one that grows a lot isn't from here.
                    try archive.extract(to: place.appendingPathComponent("contents"), limit: max(UnpackSize.usual, archive.fileSize * 2))
                    try FileManager.default.removeItem(at: zip)
                    data = try Data(contentsOf: place.appendingPathComponent("contents/backup.json"))
                } catch {
                    try? FileManager.default.removeItem(at: place)
                    throw error
                }
                folder = place.appendingPathComponent("contents")
            } else {
                data = try Data(contentsOf: url)
            }
            guard var backup = try? decoder.decode(Backup.self, from: data) else { throw SigningError(String(localized: "This file isn’t from Pinion, or it’s damaged.")) }
            guard backup.format <= Backup.format else { throw SigningError(String(localized: "This file is from a newer version of Pinion. Update Pinion first.")) }
            // Pinion never puts these in a file without a password, so someone else did.
            if folder == nil { backup.leaveOutSecrets() }
            return OpenedBackup(backup: backup, folder: folder)
        }.value
    }

    /// What someone should know before they use a backup that may not be their own. It opens every certificate, so not too often.
    func access(in backup: Backup) -> BackupAccess {
        var result = BackupAccess()
        let new = (backup.account ?? [:]).filter { name, _ in
            Self.accountItems.contains(name) && Keychain.general.read(name) == nil && (name != "pairing" || backup.device == Self.machine)
        }
        if let data = new["account"] { result.account = (try? JSONDecoder().decode(AccountStore.Account.self, from: data))?.email ?? String(localized: "an Apple Account") }
        result.hasConnection = new.keys.contains { $0 != "account" }
        result.hasToken = backup.gitHubToken != nil && GitHubAccess.token == nil
        result.certificates = (backup.certificates ?? []).filter { !certificates.has($0.files, id: $0.id) }.compactMap { try? SavedCertificate(id: $0.id, files: $0.files).title }
        result.replacedMods = (backup.mods ?? []).compactMap { mods.match(for: $0)?.name }
        result.moddedApps = (backup.apps ?? []).compactMap { recipe in
            guard let app = library.app(for: recipe), app.isPinion != true, !Set(recipe.mods ?? []).isSubset(of: app.mods ?? []) else { return nil }
            return app.name
        }
        return result
    }

    /// The apps that a file wants to get updates from somewhere else, or from somewhere at all.
    func sourceChanges(in backup: Backup) -> [SourceChange] {
        (backup.apps ?? []).compactMap { recipe in
            guard let new = recipe.following, !OwnUpdate.isOwn(new.source) else { return nil }
            let app = library.app(for: recipe)
            guard app?.isPinion != true, app?.following.map({ $0.isSameListing(as: new) }) != true else { return nil }
            return SourceChange(id: recipe.id, name: app?.name ?? recipe.name, from: app?.following?.source, to: new.source, isHere: app != nil)
        }
    }

    /// The addresses in a file that aren't here yet.
    func newSources(in backup: Backup) -> [URL] { (backup.sources ?? []).compactMap { SourceAddress($0)?.url }.filter { sources[$0] == nil } }

    /// Adds what's in a backup to what's here. Nothing that's here is removed.
    /// - Returns: What couldn't be restored.
    func restore(_ opened: OpenedBackup, _ parts: BackupParts) async -> [String] {
        let backup = opened.backup
        var problems: [String] = []
        if parts.look, let look = backup.look {
            if let mode = look.mode.flatMap(Appearance.Mode.init) { Appearance.shared.mode = mode }
            if let accent = look.accent.flatMap(Accent.init) { Appearance.shared.accent = accent }
            if let isCompatible = look.isCompatible { UserDefaults.standard.set(isCompatible, forKey: Installer.compatibleKey) }
            if let signing = look.signing { SigningDefaults.options = signing }
            if let presets = look.presets { SigningDefaults.presets += presets.filter { new in !SigningDefaults.presets.contains { $0.id == new.id } } }
            if let protection = look.protection.flatMap(SigningDefaults.Protection.init) { SigningDefaults.protection = protection }
            if let reminds = look.reminds { UserDefaults.standard.set(reminds, forKey: UpdateAlerts.remindersKey) }
            if let ahead = look.ahead.flatMap(DownloadsAhead.init) { UserDefaults.standard.set(ahead.rawValue, forKey: DownloadsAhead.key) }
            if let keepsPrevious = look.keepsPrevious { UserDefaults.standard.set(keepsPrevious, forKey: Library.keepsPreviousKey) }
            if let notifies = look.notifies { UserDefaults.standard.set(notifies, forKey: UpdateAlerts.enabledKey) }
        }
        if parts.certificates {
            // What new apps are signed with stays as it is, if there's something already.
            let isFirst = certificates.all.isEmpty
            for certificate in backup.certificates ?? [] {
                do { try certificates.restore(certificate.files, id: certificate.id, isPreferred: isFirst && certificate.isPreferred) } catch {
                    problems.append(String(localized: "A certificate: \(error.said)"))
                }
            }
        }
        if parts.access {
            if let authority = backup.authority { localCertificate.restore(authority) }
            for (name, data) in backup.account ?? [:] where Self.accountItems.contains(name) && Keychain.general.read(name) == nil {
                // A pairing is for one iPhone, and another one has to make its own.
                if name == "pairing", backup.device != Self.machine { continue }
                try? Keychain.general.write(data, name)
            }
            accounts.load()
            link.load()
            if GitHubAccess.token == nil, let token = backup.gitHubToken { try? GitHubAccess.save(token) }
        }
        // Before the apps, which refer to them.
        var modIDs: [UUID: UUID] = [:]
        if parts.mods, let folder = opened.folder {
            for mod in backup.mods ?? [] {
                do { modIDs[mod.id] = try mods.restore(mod, from: folder.appendingPathComponent("mods/\(mod.id)")) } catch {
                    problems.append("\(mod.name): \(error.said)")
                }
            }
        }
        // They're shown straight away, and fetched when there's a connection.
        if parts.sources { sources.restore(backup.sources ?? []) }
        if parts.apps {
            for var recipe in backup.apps ?? [] {
                recipe.mods = recipe.mods?.compactMap { modIDs[$0] ?? (mods[$0] == nil ? nil : $0) }
                if let old = library.app(for: recipe)?.following, recipe.following?.isSameListing(as: old) == true {
                    // It knows best which version it is.
                    recipe.following = nil
                } else if !parts.follows { recipe.following = nil }
                if parts.files, let folder = opened.folder, var app = backup.library?.first(where: { $0.id == recipe.id }), library[recipe.id] == nil {
                    if !parts.follows { app.following = nil }
                    do { try library.restore(app, from: folder.appendingPathComponent("apps")) } catch { problems.append("\(recipe.name): \(error.said)") }
                }
                library.use(recipe)
            }
        }
        opened.close()
        Task { await refresh() }
        return problems
    }

    private static let accountItems = ["account", "accountState", "pairing", "loopback", "loopbackFile"]

    /// Such as `iPhone18,1`.
    static let machine: String = {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }()

    private nonisolated static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }
    private nonisolated static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }
}
