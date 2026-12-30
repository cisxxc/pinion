import Foundation
import Observation
import PinionSigner
import PinionSources

struct LibraryApp: Identifiable, Codable, Sendable, Equatable {
    struct Install: Codable, Sendable, Equatable {
        var date: Date
        var version: String
        var bundleID: String
        /// When the certificate it was signed with ends, and the app stops opening.
        var expires: Date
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

    var recipe: Recipe {
        Recipe(
            id: id, bundleID: details.bundleID, name: name, options: options, certificateID: certificateID, following: following,
            skipped: skipped, isMuted: isMuted, mods: mods, fixesFilePicker: fixesFilePicker
        )
    }

    mutating func use(_ recipe: Recipe) {
        options = recipe.options
        certificateID = recipe.certificateID
        following = recipe.following ?? following
        skipped = recipe.skipped
        isMuted = recipe.isMuted
        mods = recipe.mods
        fixesFilePicker = recipe.fixesFilePicker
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

    init() {
        folder = URL.applicationSupportDirectory.appendingPathComponent("Library")
        var url = folder
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // Apps are big and can be fetched again, so they'd only fill up a backup.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        if let data = try? Data(contentsOf: list), let saved = try? JSONDecoder().decode([LibraryApp].self, from: data) {
            apps = saved.filter { FileManager.default.fileExists(atPath: ipa(for: $0.id).path) }
        }
        waiting = (try? JSONDecoder().decode([Recipe].self, from: Data(contentsOf: folder.appendingPathComponent("waiting.json")))) ?? []
    }

    /// Sets up an app the way a backup says, now or once it's added.
    func use(_ recipe: Recipe) {
        if let app = self[recipe.id] ?? apps.first(where: { $0.details.bundleID == recipe.bundleID }) {
            update(app.id) { $0.use(recipe) }
        } else {
            waiting.removeAll { $0.id == recipe.id }
            waiting.append(recipe)
            saveWaiting()
        }
    }

    func forget(_ recipe: Recipe) {
        waiting.removeAll { $0.id == recipe.id }
        saveWaiting()
    }

    /// Puts back an app with its file, from a backup's folder.
    func restore(_ app: LibraryApp, from folder: URL) throws {
        try FileManager.default.copyItem(at: folder.appendingPathComponent("\(app.id).ipa"), to: ipa(for: app.id))
        try? FileManager.default.copyItem(at: folder.appendingPathComponent("\(app.id).png"), to: icon(for: app.id))
        apps.append(app)
        save()
    }

    private var waitingList: URL { folder.appendingPathComponent("waiting.json") }
    private func saveWaiting() { try? JSONEncoder().encode(waiting).write(to: waitingList, options: .atomic) }

    subscript(id: UUID) -> LibraryApp? { apps.first { $0.id == id } }
    nonisolated func ipa(for id: UUID) -> URL { folder.appendingPathComponent("\(id).ipa") }
    nonisolated func icon(for id: UUID) -> URL { folder.appendingPathComponent("\(id).png") }
    private var list: URL { folder.appendingPathComponent("library.json") }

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
        // Another version of something that's here already is most likely wanted the same way.
        if let earlier = apps.filter({ $0.details.bundleID == details.bundleID }).max(by: { $0.added < $1.added }) {
            app.options = earlier.options
            app.certificateID = earlier.certificateID
            app.mods = earlier.mods
            app.fixesFilePicker = earlier.fixesFilePicker
        } else if let recipe = waiting.first(where: { $0.bundleID == details.bundleID }) {
            app.use(recipe)
            forget(recipe)
        }
        apps.append(app)
        save()
        return app
    }

    /// Swaps an app for another version of it. Everything that was chosen for it stays.
    func replace(_ id: UUID, with url: URL) async throws {
        let new = UUID()
        let (details, size) = try await take(url, as: new)
        // It may have been removed in the meantime.
        guard self[id] != nil else {
            try? FileManager.default.removeItem(at: ipa(for: new))
            try? FileManager.default.removeItem(at: icon(for: new))
            throw SigningError("The app was removed from the library.")
        }
        _ = try FileManager.default.replaceItemAt(ipa(for: id), withItemAt: ipa(for: new))
        try? FileManager.default.removeItem(at: icon(for: id))
        try? FileManager.default.moveItem(at: icon(for: new), to: icon(for: id))
        update(id) {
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

    func remove(_ id: UUID) {
        apps.removeAll { $0.id == id }
        save()
        try? FileManager.default.removeItem(at: ipa(for: id))
        try? FileManager.default.removeItem(at: icon(for: id))
    }

    private func save() {
        try? JSONEncoder().encode(apps).write(to: list, options: .atomic)
    }
}
