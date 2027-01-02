import CryptoKit
import Foundation
import MachO
import Observation
import PinionBackup
import PinionSigner
import PinionSources

struct SavedMod: Identifiable, Codable, Sendable {
    let id: UUID
    var contents: Mod.Contents
    /// The name of the file it came from, and what identifies exactly that file.
    var fileName: String
    var fingerprint: String
    var added: Date
    /// The GitHub project it's from, if it's from one.
    var origin: ModOrigin?
    /// Whether newer versions are used without asking. They are, unless this says otherwise.
    var updatesItself: Bool?
    /// The one before this, in case this one is no good.
    var previous: Previous?
    /// A version not to use, as someone went back from it.
    var skipped: String?

    struct Previous: Codable, Sendable {
        var contents: Mod.Contents
        var fileName: String
        var fingerprint: String
        var added: Date
        var origin: ModOrigin?
    }

    var name: String { contents.name }
}

/// The mods that have been added, each unpacked in a folder of its own.
@MainActor @Observable
final class ModStore {
    private(set) var all: [SavedMod] = []
    private(set) var isImporting = false
    /// Newer versions that were found.
    var updates: [UUID: ModFile] = [:]
    @ObservationIgnored var lastCheck = Date.distantPast
    private let folder = URL.applicationSupportDirectory.appendingPathComponent("Mods")

    init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let saved = SavedLists.read([SavedMod].self, from: SavedLists.mods)
        outcome = saved.outcome
        all = (saved.value ?? []).filter { FileManager.default.fileExists(atPath: files(for: $0.id).path) }
    }

    subscript(id: UUID) -> SavedMod? { all.first { $0.id == id } }
    /// Whether the list could be read. One that's locked isn't saved over.
    private(set) var outcome = KeptList.Outcome.fine
    private func files(for id: UUID) -> URL { folder.appendingPathComponent(id.uuidString) }
    private func previousFiles(for id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString)-previous") }

    func mod(_ saved: SavedMod) -> Mod { Mod(files: files(for: saved.id), contents: saved.contents) }

    /// A newer copy of a mod that's here already takes its place, so the apps that use it get the new one.
    /// - Parameter replacing: The one to replace, whatever it's called.
    @discardableResult
    func add(_ url: URL, replacing: UUID? = nil) async throws -> SavedMod {
        isImporting = true
        defer { isImporting = false }
        let new = files(for: UUID())
        let (mod, fingerprint) = try await Task.detached(priority: .userInitiated) {
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            let mod = try Mod(importing: url, into: new, isSystem: Self.isSystem)
            let hash = SHA256.hash(data: try Data(contentsOf: url, options: .alwaysMapped))
            return (mod, hash.prefix(8).map { String(format: "%02x", $0) }.joined())
        }.value

        let old = replacing.flatMap { self[$0] } ?? all.first { Self.isSame($0.contents, mod.contents) }
        var saved = SavedMod(id: old?.id ?? UUID(), contents: mod.contents, fileName: url.lastPathComponent, fingerprint: fingerprint, added: .now, updatesItself: old?.updatesItself)
        let place = files(for: saved.id)
        do {
            if let old, old.fingerprint != fingerprint, Library.keepsPrevious {
                let before = previousFiles(for: old.id)
                try? FileManager.default.removeItem(at: before)
                try FileManager.default.moveItem(at: place, to: before)
                saved.previous = .init(contents: old.contents, fileName: old.fileName, fingerprint: old.fingerprint, added: old.added, origin: old.origin)
            } else {
                // Adding the same file again doesn't change which one came before it.
                saved.previous = old?.fingerprint == fingerprint ? old?.previous : nil
                try? FileManager.default.removeItem(at: place)
            }
            try FileManager.default.moveItem(at: new, to: place)
        } catch {
            try? FileManager.default.removeItem(at: new)
            throw error
        }
        if let index = all.firstIndex(where: { $0.id == saved.id }) { all[index] = saved } else { all.append(saved) }
        all.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        updates[saved.id] = nil
        save()
        return saved
    }

    /// Swaps a mod with the version before it. Doing it again undoes it.
    func goBack(_ id: UUID) throws {
        guard let mod = self[id], let previous = mod.previous else { return }
        let manager = FileManager.default, current = files(for: id), other = previousFiles(for: id), aside = folder.appendingPathComponent("aside")
        try? manager.removeItem(at: aside)
        try manager.moveItem(at: current, to: aside)
        do {
            try manager.moveItem(at: other, to: current)
        } catch {
            try? manager.moveItem(at: aside, to: current)
            throw error
        }
        try manager.moveItem(at: aside, to: other)
        change(id) {
            $0.previous = .init(contents: mod.contents, fileName: mod.fileName, fingerprint: mod.fingerprint, added: mod.added, origin: mod.origin)
            // Otherwise it would come straight back.
            let isOlder = previous.added < mod.added
            $0.skipped = isOlder ? mod.origin?.key : nil
            $0.contents = previous.contents
            $0.fileName = previous.fileName
            $0.fingerprint = previous.fingerprint
            $0.added = previous.added
            $0.origin = previous.origin ?? mod.origin
        }
        updates[id] = nil
    }

    func forgetPrevious(_ id: UUID) {
        try? FileManager.default.removeItem(at: previousFiles(for: id))
        change(id) { $0.previous = nil }
    }

    func follow(_ id: UUID, _ origin: ModOrigin?) { change(id) { $0.origin = origin } }
    func setUpdatesItself(_ id: UUID, _ isOn: Bool) { change(id) { $0.updatesItself = isOn } }

    private func change(_ id: UUID, _ change: (inout SavedMod) -> Void) {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        change(&all[index])
        if all[index].origin == nil { updates[id] = nil }
        save()
    }

    /// How much room they take up.
    func size() async -> Int64 {
        let folder = folder
        return await Task.detached { Storage.size(of: folder) }.value
    }

    /// The one that a backup's would take the place of.
    func match(for mod: SavedMod) -> SavedMod? { all.first { $0.id == mod.id || Self.isSame($0.contents, mod.contents) } }

    /// From a backup.
    /// - Returns: What it's known by here, as it may take the place of one that's here already.
    func restore(_ mod: SavedMod, from source: URL) throws -> UUID {
        guard FileManager.default.fileExists(atPath: source.path) else { throw SigningError(String(localized: "Its files are missing from the backup.")) }
        for item in mod.contents.items { try item.check(in: source) }
        let id = match(for: mod)?.id ?? mod.id
        let place = files(for: id)
        try? FileManager.default.removeItem(at: place)
        try FileManager.default.copyItem(at: source, to: place)
        all.removeAll { $0.id == id }
        all.append(SavedMod(id: id, contents: mod.contents, fileName: mod.fileName, fingerprint: mod.fingerprint, added: mod.added, origin: mod.origin, updatesItself: mod.updatesItself))
        all.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        save()
        return id
    }

    func remove(_ id: UUID) {
        all.removeAll { $0.id == id }
        save()
        try? FileManager.default.removeItem(at: files(for: id))
        try? FileManager.default.removeItem(at: previousFiles(for: id))
    }

    private func save() {
        guard outcome != .locked else { return }
        try? JSONEncoder().encode(all).write(to: SavedLists.mods, options: .atomic)
    }

    private static func isSame(_ one: Mod.Contents, _ two: Mod.Contents) -> Bool {
        if one.packageID != nil || two.packageID != nil { return one.packageID == two.packageID }
        return one.items == two.items
    }

    private nonisolated static func isSystem(_ path: String) -> Bool {
        #if targetEnvironment(simulator)
        true
        #else
        _dyld_shared_cache_contains_path(path)
        #endif
    }
}

extension Mod {
    /// Lets people choose files in an app whose profile is made for another one.
    static func filePickerFix() throws -> Mod {
        guard let built = Bundle.main.url(forResource: "FilePickerFix", withExtension: "bin") else { throw SigningError(String(localized: "The file picker fix is missing from Pinion.")) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FilePickerFix")
        let file = folder.appendingPathComponent("FilePickerFix.dylib")
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: built, to: file)
        return Mod(files: folder, contents: .init(
            name: "File Picker Fix", items: [.init(name: "FilePickerFix.dylib", kind: .library)]
        ))
    }
}
