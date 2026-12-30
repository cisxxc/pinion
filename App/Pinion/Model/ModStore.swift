import CryptoKit
import Foundation
import MachO
import Observation
import PinionSigner

struct SavedMod: Identifiable, Codable, Sendable {
    let id: UUID
    var contents: Mod.Contents
    /// The name of the file it came from, and what identifies exactly that file.
    var fileName: String
    var fingerprint: String
    var added: Date

    var name: String { contents.name }
}

/// The mods that have been added, each unpacked in a folder of its own.
@MainActor @Observable
final class ModStore {
    private(set) var all: [SavedMod] = []
    private(set) var isImporting = false
    private let folder = URL.applicationSupportDirectory.appendingPathComponent("Mods")

    init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: list), let saved = try? JSONDecoder().decode([SavedMod].self, from: data) {
            all = saved.filter { FileManager.default.fileExists(atPath: files(for: $0.id).path) }
        }
    }

    subscript(id: UUID) -> SavedMod? { all.first { $0.id == id } }
    private var list: URL { folder.appendingPathComponent("mods.json") }
    private func files(for id: UUID) -> URL { folder.appendingPathComponent(id.uuidString) }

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
        let saved = SavedMod(id: old?.id ?? UUID(), contents: mod.contents, fileName: url.lastPathComponent, fingerprint: fingerprint, added: .now)
        let place = files(for: saved.id)
        do {
            try? FileManager.default.removeItem(at: place)
            try FileManager.default.moveItem(at: new, to: place)
        } catch {
            try? FileManager.default.removeItem(at: new)
            throw error
        }
        if let index = all.firstIndex(where: { $0.id == saved.id }) { all[index] = saved } else { all.append(saved) }
        all.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        save()
        return saved
    }

    /// From a backup.
    /// - Returns: What it's known by here, as it may take the place of one that's here already.
    func restore(_ mod: SavedMod, from source: URL) throws -> UUID {
        guard FileManager.default.fileExists(atPath: source.path) else { throw SigningError("Its files are missing from the backup.") }
        let id = all.first { $0.id == mod.id || Self.isSame($0.contents, mod.contents) }?.id ?? mod.id
        let place = files(for: id)
        try? FileManager.default.removeItem(at: place)
        try FileManager.default.copyItem(at: source, to: place)
        all.removeAll { $0.id == id }
        all.append(SavedMod(id: id, contents: mod.contents, fileName: mod.fileName, fingerprint: mod.fingerprint, added: mod.added))
        all.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        save()
        return id
    }

    func remove(_ id: UUID) {
        all.removeAll { $0.id == id }
        save()
        try? FileManager.default.removeItem(at: files(for: id))
    }

    private func save() { try? JSONEncoder().encode(all).write(to: list, options: .atomic) }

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
        guard let built = Bundle.main.url(forResource: "FilePickerFix", withExtension: "bin") else { throw SigningError("The file picker fix is missing from Pinion.") }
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
