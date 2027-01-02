import Foundation
import Observation
import PinionArchive
import PinionBackup
import PinionSigner
import PinionSources
import UIKit

struct LibraryApp: Identifiable, Codable, Sendable, Equatable {
    struct Install: Codable, Sendable, Equatable {
        var date: Date
        var version: String
        var bundleID: String
        /// When the certificate it was signed with ends, and the app stops opening.
        var expires: Date
        var certificateID: UUID?
        /// From a free account, so it had a week to begin with.
        var isFree: Bool?
        /// Which certificate it was signed with, as an account can have another one by now.
        var signer: String?
        var team: String?
        /// The app IDs whose profiles it opens with.
        var profiles: [String]?

        var isShort: Bool { isFree == true }
    }

    let id: UUID
    var details: AppDetails
    var size: Int
    var added: Date
    var options = SigningOptions()
    var certificateID: UUID?
    var lastInstall: Install?
    // These came with a later version of Pinion, so a library that was saved before won't have them.
    var following: Following?
    /// A version not to offer.
    var skipped: String?
    var isMuted: Bool?
    var mods: [UUID]?
    /// Not set unless someone chose, as Pinion can tell when it's needed.
    var fixesFilePicker: Bool?
    /// When an icon was chosen for it, if one was.
    var iconChosen: Date?
    /// The version before this one, kept in case this one is no good.
    var previous: Previous?
    /// The app this is a copy of. They share a version, and nothing else.
    var copyOf: UUID?
    /// What's installed, for comparing with what's here.
    var installed: AppDetails?
    var installedSize: Int?
    /// Someone has had the chance to see how it differs.
    var sawChanges: Bool?

    /// Kept at the top.
    var isPinned: Bool?
    /// The name of the group it's in.
    var group: String?
    /// Pinion downloaded it from its own source just now. `following` can't tell, as backups and settings files have that as well.
    var isPinion: Bool?
    /// Someone said that it's fine for it to unpack to this much.
    var allowedSize: Int?

    /// What it unpacks to, if that's so much that someone has to say it's fine first.
    var asksForSize: Int? { details.unpackedSize.flatMap { UnpackSize.needsAsking($0, file: size, allowed: allowedSize) ? $0 : nil } }

    /// What `AppSigner` has to keep this app away from.
    var keptFrom: String? { isPinion == true ? nil : Bundle.main.bundleIdentifier }

    /// How what's here differs from what's installed.
    var changes: AppChanges? {
        guard awaitsInstall, let installed, installed.version != details.version || installed.contents != details.contents else { return nil }
        return AppChanges(from: installed, to: details)
    }
    /// It wants something new, and nobody has seen that yet.
    var needsLook: Bool { sawChanges != true && changes?.needsLook == true }

    struct Previous: Codable, Sendable, Equatable {
        var details: AppDetails
        var size: Int
        var following: Following?
        var isPinion: Bool?
    }

    var recipe: Recipe {
        Recipe(
            id: id, bundleID: details.bundleID, name: name, options: options, certificateID: certificateID, following: following,
            skipped: skipped, isMuted: isMuted, mods: mods, fixesFilePicker: fixesFilePicker, copyOf: copyOf,
            isPinned: isPinned, group: group
        )
    }

    mutating func use(_ recipe: Recipe) {
        // That's for whoever has the app to say, and not for a file.
        let sharesLogins = options.sharesLogins
        options = recipe.options
        options.sharesLogins = sharesLogins
        certificateID = recipe.certificateID
        if isPinion != true, let new = recipe.following { (following, skipped) = (new, recipe.skipped) }
        isMuted = recipe.isMuted
        // Whatever goes into Pinion can read all that it keeps.
        if isPinion != true { mods = recipe.mods }
        fixesFilePicker = recipe.fixesFilePicker
        // Backups from before 0.14 don't say.
        (isPinned, group) = (recipe.isPinned ?? isPinned, recipe.group ?? group)
    }

    var name: String { options.name ?? details.name }
    /// It was swapped for another version, and that one hasn't been installed yet.
    var awaitsInstall: Bool { lastInstall.map { $0.date < added } ?? false }
}

/// The apps that have been imported. Only the original IPA is kept: signing is quick enough to do each time.
@MainActor @Observable
final class Library {
    private(set) var apps: [LibraryApp] = []
    private(set) var importing: [String] = []
    /// How apps that aren't here yet are to be set up, from a backup.
    private(set) var waiting: [Recipe] = []
    private let folder: URL
    /// Whether the lists could be read. One that's locked isn't saved over.
    private(set) var outcomes: [KeptList.Outcome] = []

    init() {
        folder = URL.applicationSupportDirectory.appendingPathComponent("Library")
        var url = folder
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // Apps are big and can be fetched again, so they'd only fill up a backup.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        let saved = SavedLists.read([LibraryApp].self, from: SavedLists.library), recipes = SavedLists.read([Recipe].self, from: SavedLists.waiting)
        apps = (saved.value ?? []).filter { FileManager.default.fileExists(atPath: ipa(for: $0.id).path) }
        waiting = recipes.value ?? []
        outcomes = [saved.outcome, recipes.outcome]
    }

    /// Sets up an app the way a backup says, now or once it's added.
    func use(_ recipe: Recipe) {
        if let app = app(for: recipe) {
            update(app.id) { $0.use(recipe) }
            if let icon = recipe.icon { try? setIcon(icon, for: app.id) }
            makeWaitingCopies(of: app.id, was: recipe.id)
        } else if let first = recipe.copyOf, let app = self[first] ?? original(recipe.bundleID) {
            _ = try? duplicate(app.id, from: recipe)
        } else {
            waiting.removeAll { $0.id == recipe.id }
            waiting.append(recipe)
            saveWaiting()
        }
    }

    /// The one that's here already and would be set up by it.
    func app(for recipe: Recipe) -> LibraryApp? { self[recipe.id] ?? (recipe.copyOf == nil ? original(recipe.bundleID) : nil) }

    /// The first app with this identifier that isn't a copy.
    private func original(_ bundleID: String) -> LibraryApp? { apps.first { $0.details.bundleID == bundleID && !isCopy($0) } }

    private func makeWaitingCopies(of id: UUID, was old: UUID) {
        for recipe in waiting where recipe.copyOf == old {
            waiting.removeAll { $0.id == recipe.id }
            _ = try? duplicate(id, from: recipe)
        }
        saveWaiting()
    }

    // MARK: Copies

    /// One whose original has gone counts as an app of its own.
    func isCopy(_ app: LibraryApp) -> Bool { app.copyOf.map { self[$0] != nil } ?? false }
    func copies(of id: UUID) -> [LibraryApp] { apps.filter { $0.copyOf == id } }

    /// Makes another of an app, that installs beside it. iOS keeps files that are the same only once, so it takes up no more space.
    @discardableResult
    func duplicate(_ id: UUID, from recipe: Recipe? = nil) throws -> LibraryApp {
        guard var app = self[id] else { throw SigningError(String(localized: "The app was removed from the library.")) }
        if let first = app.copyOf.flatMap({ self[$0] }) { app = first }
        let new = recipe?.id ?? UUID()
        try FileManager.default.copyItem(at: ipa(for: app.id), to: ipa(for: new))
        try? FileManager.default.copyItem(at: icon(for: app.id), to: icon(for: new))

        var copy = LibraryApp(id: new, details: app.details, size: app.size, added: .now)
        copy.following = app.following
        copy.skipped = app.skipped
        copy.group = app.group
        copy.allowedSize = app.allowedSize
        if let recipe {
            copy.use(recipe)
            if let icon = recipe.icon, (try? icon.write(to: chosenIcon(for: new))) != nil { copy.iconChosen = .now }
        } else {
            copy.options = app.options
            copy.certificateID = app.certificateID
            copy.mods = app.mods
            copy.fixesFilePicker = app.fixesFilePicker
            let bundleID = app.options.bundleID ?? app.details.bundleID
            if copy.options.ppqSuffix != nil { copy.options.ppqSuffix = SigningOptions.newSuffix() }
            let taken = Set(apps.compactMap(\.options.bundleID))
            let number = (2...).first { !taken.contains("\(bundleID).copy\($0)") } ?? 2
            copy.options.bundleID = "\(bundleID).copy\(number)"
            copy.options.name = "\(app.name) \(number)"
            let picture = app.iconChosen == nil ? icon(for: app.id) : chosenIcon(for: app.id)
            if let badged = UIImage(contentsOfFile: picture.path)?.badged(number), (try? badged.write(to: chosenIcon(for: new))) != nil { copy.iconChosen = .now }
        }
        copy.copyOf = app.id
        apps.append(copy)
        save()
        return copy
    }

    /// Fills in what earlier versions of Pinion didn't read from an app.
    func readTraits(_ id: UUID) async {
        guard let app = self[id], app.details.traits == nil || app.details.contents == nil || app.details.keychainGroups == nil else { return }
        let file = ipa(for: id)
        let details = await Task.detached(priority: .userInitiated) { try? AppDetails.read(from: file).details }.value
        guard let details, self[id]?.details.version == app.details.version else { return }
        update(id) { ($0.details.traits, $0.details.contents, $0.details.keychainGroups) = (details.traits, details.contents, details.keychainGroups) }
        update(id) { $0.details.unpackedSize = details.unpackedSize }
    }

    /// Finds out what an app unpacks to, where that isn't known yet. It only takes the list of what's in it.
    func readSize(_ id: UUID) async {
        guard let app = self[id], app.details.unpackedSize == nil else { return }
        let file = ipa(for: id)
        let size = await Task.detached(priority: .userInitiated) { try? ZipReader(url: file).unpackedSize }.value
        guard let size, self[id]?.details == app.details else { return }
        update(id) { $0.details.unpackedSize = size }
    }

    // MARK: Logins

    /// Reads which keychain groups each app asks for, where that isn't known yet.
    func readGroups() async {
        for app in apps where app.details.keychainGroups == nil { await readTraits(app.id) }
    }

    /// Other apps, without other versions and copies of the same one: those are meant to be alike.
    private func others(than app: LibraryApp) -> [LibraryApp] { apps.filter { $0.id != app.id && $0.details.bundleID.lowercased() != app.details.bundleID.lowercased() } }

    /// What other apps are known by. Each keeps its logins under that, and nothing else has any business there.
    private func ownGroups(of app: LibraryApp) -> Set<String> {
        Set([app.details.bundleID, app.options.bundleID(for: app.details.bundleID), app.lastInstall?.bundleID].compactMap { $0?.lowercased() })
    }

    /// The keychain groups that an app doesn't get.
    func groups(apartFrom app: LibraryApp) -> Set<String> {
        // Its own source says what Pinion gets.
        guard app.isPinion != true else { return [] }
        let others = others(than: app)
        var result = others.reduce(into: Set<String>()) { $0.formUnion(ownGroups(of: $1)) }
        if app.options.sharesLogins != true { for other in others { result.formUnion((other.details.keychainGroups ?? []).map { $0.lowercased() }) } }
        return result
    }

    /// The names of the apps whose logins it asks for: ones that it can share if that's chosen, and ones that it never gets.
    func sharers(of app: LibraryApp) -> (shared: [String], kept: [String]) {
        let wanted = Set((app.details.keychainGroups ?? []).map { $0.lowercased() })
        guard app.isPinion != true, !wanted.isEmpty else { return ([], []) }
        let others = others(than: app)
        func names(_ isOne: (LibraryApp) -> Bool) -> [String] { Set(others.filter(isOne).map(\.name)).sorted() }
        let kept = others.reduce(into: Set<String>()) { $0.formUnion(ownGroups(of: $1)) }
        return (names { !wanted.subtracting(kept).isDisjoint(with: ($0.details.keychainGroups ?? []).map { $0.lowercased() }) }, names { !wanted.isDisjoint(with: ownGroups(of: $0)) })
    }

    func forget(_ recipe: Recipe) {
        waiting.removeAll { $0.id == recipe.id || $0.copyOf == recipe.id }
        saveWaiting()
    }

    /// Puts back an app with its file, from a backup's folder.
    func restore(_ app: LibraryApp, from folder: URL) throws {
        try FileManager.default.copyItem(at: folder.appendingPathComponent("\(app.id).ipa"), to: ipa(for: app.id))
        try? FileManager.default.copyItem(at: folder.appendingPathComponent("\(app.id).png"), to: icon(for: app.id))
        var app = app
        // Backups don't have these. The icon comes with the recipe.
        (app.previous, app.iconChosen, app.isPinion, app.options.sharesLogins) = (nil, nil, nil, nil)
        app.allowedSize = nil
        apps.append(app)
        save()
    }

    private func saveWaiting() {
        guard outcomes[1] != .locked else { return }
        try? JSONEncoder().encode(waiting).write(to: SavedLists.waiting, options: .atomic)
    }

    subscript(id: UUID) -> LibraryApp? { apps.first { $0.id == id } }
    nonisolated func ipa(for id: UUID) -> URL { folder.appendingPathComponent("\(id).ipa") }
    nonisolated func icon(for id: UUID) -> URL { folder.appendingPathComponent("\(id).png") }
    nonisolated func chosenIcon(for id: UUID) -> URL { folder.appendingPathComponent("\(id)-chosen.png") }
    nonisolated private func previousIPA(for id: UUID) -> URL { folder.appendingPathComponent("\(id)-previous.ipa") }
    nonisolated private func previousIcon(for id: UUID) -> URL { folder.appendingPathComponent("\(id)-previous.png") }

    static let keepsPreviousKey = "keepsPreviousVersions"
    static var keepsPrevious: Bool { UserDefaults.standard.object(forKey: keepsPreviousKey) as? Bool ?? true }

    /// - Parameter icon: A square PNG, or nothing to go back to the app's own.
    func setIcon(_ icon: Data?, for id: UUID) throws {
        let file = chosenIcon(for: id)
        if let icon { try icon.write(to: file, options: .atomic) } else { try? FileManager.default.removeItem(at: file) }
        update(id) {
            $0.iconChosen = icon == nil ? nil : .now
            // What's installed isn't what's here any more.
            $0.added = .now
        }
    }

    /// Swaps an app with the version before it. Doing it again undoes it.
    func goBack(_ id: UUID) throws {
        guard let app = self[id], let previous = app.previous else { return }
        let files = FileManager.default
        for (current, other) in [(ipa(for: id), previousIPA(for: id)), (icon(for: id), previousIcon(for: id))] {
            let aside = folder.appendingPathComponent("\(id)-aside")
            try? files.removeItem(at: aside)
            if files.fileExists(atPath: current.path) { try files.moveItem(at: current, to: aside) }
            if files.fileExists(atPath: other.path) { try files.moveItem(at: other, to: current) }
            if files.fileExists(atPath: aside.path) { try files.moveItem(at: aside, to: other) }
        }
        update(id) {
            // It was here before, so there's nothing new about it.
            $0.sawChanges = true
            if app.lastInstall?.version == app.details.version { ($0.installed, $0.installedSize) = (app.details, app.size) }
            $0.previous = .init(details: app.details, size: app.size, following: app.following, isPinion: app.isPinion)
            $0.isPinion = previous.isPinion
            $0.details = previous.details
            $0.size = previous.size
            $0.following = previous.following ?? app.following
            // Leaving a version behind is a reason not to be offered it again.
            $0.skipped = VersionOrder.isNewer(app.details.version, than: previous.details.version) ? app.following?.versionID : nil
            $0.added = .now
        }
    }

    func forgetPrevious(_ id: UUID) {
        try? FileManager.default.removeItem(at: previousIPA(for: id))
        try? FileManager.default.removeItem(at: previousIcon(for: id))
        update(id) { $0.previous = nil }
    }

    /// - Parameter url: A file that's Pinion's own to move, such as a copy from the file picker.
    @discardableResult
    func add(_ url: URL, isDownload: Bool = false) async throws -> LibraryApp {
        // A download has its own place in the list.
        let name = url.deletingPathExtension().lastPathComponent
        if !isDownload { importing.append(name) }
        defer { importing.removeAll { $0 == name } }

        let id = UUID()
        let (details, size) = try await take(url, as: id)
        var app = LibraryApp(id: id, details: details, size: size, added: .now)
        var old: UUID?
        // Another version of something that's here already is most likely wanted the same way.
        if let earlier = apps.filter({ $0.details.bundleID == details.bundleID && !isCopy($0) }).max(by: { $0.added < $1.added }) {
            app.options = earlier.options
            app.options.sharesLogins = nil
            app.certificateID = earlier.certificateID
            app.mods = earlier.mods
            app.fixesFilePicker = earlier.fixesFilePicker
            app.group = earlier.group
            if earlier.iconChosen != nil, (try? FileManager.default.copyItem(at: chosenIcon(for: earlier.id), to: chosenIcon(for: id))) != nil { app.iconChosen = .now }
        } else if let recipe = waiting.first(where: { $0.bundleID == details.bundleID && $0.copyOf == nil }) {
            app.use(recipe)
            if let icon = recipe.icon, (try? icon.write(to: chosenIcon(for: id))) != nil { app.iconChosen = .now }
            waiting.removeAll { $0.id == recipe.id }
            saveWaiting()
            old = recipe.id
        }
        apps.append(app)
        save()
        if let old { makeWaitingCopies(of: id, was: old) }
        return app
    }

    /// Swaps an app for another version of it. Everything that was chosen for it stays.
    func replace(_ id: UUID, with url: URL) async throws {
        // So that there's something to compare with.
        await readTraits(id)
        let new = UUID()
        let (details, size) = try await take(url, as: new)
        // It may have been removed in the meantime.
        guard let old = self[id] else {
            try? FileManager.default.removeItem(at: ipa(for: new))
            try? FileManager.default.removeItem(at: icon(for: new))
            throw SigningError(String(localized: "The app was removed from the library."))
        }
        let keeps = Self.keepsPrevious && old.lastInstall != nil
        // One that was never installed isn't worth going back to, but the one before it is.
        let keepsEarlier = keeps && old.previous != nil && old.lastInstall?.version != old.details.version
        if !keepsEarlier { for file in [previousIPA(for: id), previousIcon(for: id)] { try? FileManager.default.removeItem(at: file) } }
        if keeps, !keepsEarlier {
            try FileManager.default.copyItem(at: ipa(for: id), to: previousIPA(for: id))
            try? FileManager.default.copyItem(at: icon(for: id), to: previousIcon(for: id))
        }
        _ = try FileManager.default.replaceItemAt(ipa(for: id), withItemAt: ipa(for: new))
        try? FileManager.default.removeItem(at: icon(for: id))
        try? FileManager.default.moveItem(at: icon(for: new), to: icon(for: id))
        update(id) {
            if !keepsEarlier { $0.previous = keeps ? .init(details: old.details, size: old.size, following: old.following, isPinion: old.isPinion) : nil }
            // Whoever knows where the new one is from says so afterwards.
            $0.isPinion = nil
            // Unless this one was never installed, and the one before it still is.
            if let install = old.lastInstall, install.version == old.details.version || old.installed == nil { ($0.installed, $0.installedSize) = (old.details, old.size) }
            $0.sawChanges = nil
            $0.details = details
            $0.size = size
            $0.added = .now
        }
    }

    /// Copies an IPA into the library's folder and reads it.
    private func take(_ url: URL, as id: UUID) async throws -> (AppDetails, Int) {
        let destination = ipa(for: id)
        let iconFile = icon(for: id)
        return try await Task.detached(priority: .userInitiated) {
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            try FileManager.default.copyItem(at: url, to: destination)
            do {
                let (details, icon) = try AppDetails.read(from: destination)
                try icon?.write(to: iconFile)
                let size = try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                return (details, size)
            } catch {
                try? FileManager.default.removeItem(at: destination)
                throw error
            }
        }.value
    }

    func update(_ id: UUID, _ change: (inout LibraryApp) -> Void) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        change(&apps[index])
        save()
    }

    // MARK: Groups

    var groups: [String] { Set(apps.compactMap(\.group)).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }

    func group(_ ids: Set<UUID>, as name: String?) {
        for index in apps.indices where ids.contains(apps[index].id) { apps[index].group = name }
        save()
    }

    func pin(_ ids: Set<UUID>, _ isPinned: Bool) {
        for index in apps.indices where ids.contains(apps[index].id) { apps[index].isPinned = isPinned ? true : nil }
        save()
    }

    /// Has apps get their updates from where their source has gone.
    func follow(_ old: URL, to address: SourceAddress, in feed: SourceFeed) {
        for index in apps.indices {
            guard let following = apps[index].following, following.source == old else { continue }
            var moved = following.moved(to: address)
            if moved.find(in: feed) == nil {
                // A source and a project's releases don't call an app the same.
                let app = apps[index]
                guard let listing = feed.apps.first(where: { $0.bundleID == app.details.bundleID }) ?? feed.apps.first(where: { $0.name.localizedCaseInsensitiveCompare(following.name) == .orderedSame }) else { continue }
                moved = Following(listing, version: following.version, build: following.build, date: following.date, from: address.url)
            }
            apps[index].following = moved
        }
        for index in waiting.indices where waiting[index].following?.source == old { waiting[index].following = waiting[index].following?.moved(to: address) }
        save()
        saveWaiting()
    }

    func remove(_ id: UUID) {
        apps.removeAll { $0.id == id }
        // The first copy takes its place, so that the others still get updates.
        if let heir = apps.firstIndex(where: { $0.copyOf == id }) {
            apps[heir].copyOf = nil
            for index in apps.indices where apps[index].copyOf == id { apps[index].copyOf = apps[heir].id }
        }
        save()
        try? FileManager.default.removeItem(at: ipa(for: id))
        for file in [icon(for: id), chosenIcon(for: id), previousIPA(for: id), previousIcon(for: id)] { try? FileManager.default.removeItem(at: file) }
    }

    private func save() {
        guard outcomes[0] != .locked else { return }
        try? JSONEncoder().encode(apps).write(to: SavedLists.library, options: .atomic)
    }
}
