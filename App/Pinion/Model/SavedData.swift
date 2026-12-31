import Foundation
import Observation
import PinionSigner

/// What apps had saved before they were removed to make room for others.
@MainActor @Observable
final class SavedDataStore {
    struct Saved: Codable {
        var date: Date
        var size: Int64
    }

    private(set) var all: [UUID: Saved] = [:]
    private let folder = URL.applicationSupportDirectory.appendingPathComponent("Saved Data")
    private var list: URL { folder.appendingPathComponent("saved.json") }

    init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        all = (try? JSONDecoder().decode([UUID: Saved].self, from: Data(contentsOf: list))) ?? [:]
        // Whatever was being copied when Pinion last closed isn't whole.
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name != "saved.json" && UUID(uuidString: name).map({ all[$0] == nil }) ?? true {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    func files(for id: UUID) -> URL { folder.appendingPathComponent(id.uuidString) }

    func keep(_ id: UUID, size: Int64) {
        all[id] = Saved(date: .now, size: size)
        save()
    }

    func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: files(for: id))
        guard all.removeValue(forKey: id) != nil else { return }
        save()
    }

    private func save() { try? JSONEncoder().encode(all).write(to: list, options: .atomic) }
}

extension AppModel {
    /// Copies what an app has saved, to be put back when it's installed again.
    /// - Returns: How many files couldn't be copied.
    func saveData(of free: FreeApp) async throws -> Int {
        guard let id = free.app?.id else { return 0 }
        return try await saveData(from: free.id, for: id)
    }

    func saveData(from bundleID: String, for id: UUID) async throws -> Int {
        saved.remove(id)
        do {
            let copied = try await link.copyOut(bundleID, to: saved.files(for: id))
            saved.keep(id, size: copied.bytes)
            return copied.missing.count
        } catch {
            saved.remove(id)
            throw error
        }
    }

    /// - Returns: What to write in the log.
    func putBack(_ id: UUID) async throws -> String {
        guard saved.all[id] != nil, let bundleID = library[id]?.lastInstall?.bundleID else { return "Nothing to put back" }
        let copied = try await link.copyIn(bundleID, from: saved.files(for: id))
        guard copied.missing.isEmpty else { throw SigningError(String(localized: "Some of its data couldn’t be put back. It’s still in Pinion.")) }
        saved.remove(id)
        return "Put back \(copied.files) files"
    }

    /// Takes an app out of the library, and everything that belongs to it.
    func forget(_ id: UUID) {
        library.remove(id)
        saved.remove(id)
    }
}
