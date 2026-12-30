import Foundation
import Observation
import PinionSigner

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

    var name: String { options.name ?? details.name }
}

/// The apps that have been imported. Only the original IPA is kept: signing is quick enough to do each time.
@MainActor @Observable
final class Library {
    private(set) var apps: [LibraryApp] = []
    private(set) var importing: [String] = []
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
    }

    subscript(id: UUID) -> LibraryApp? { apps.first { $0.id == id } }
    nonisolated func ipa(for id: UUID) -> URL { folder.appendingPathComponent("\(id).ipa") }
    nonisolated func icon(for id: UUID) -> URL { folder.appendingPathComponent("\(id).png") }
    private var list: URL { folder.appendingPathComponent("library.json") }

    /// - Parameter url: A file that's Pinion's own to move, such as a copy from the file picker.
    @discardableResult
    func add(_ url: URL) async throws -> LibraryApp {
        let name = url.deletingPathExtension().lastPathComponent
        importing.append(name)
        defer { importing.removeAll { $0 == name } }

        let id = UUID()
        let destination = ipa(for: id)
        let iconFile = icon(for: id)
        let (details, size) = try await Task.detached(priority: .userInitiated) {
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

        var app = LibraryApp(id: id, details: details, size: size, added: .now)
        // Another version of something that's here already is most likely wanted the same way.
        if let earlier = apps.filter({ $0.details.bundleID == details.bundleID }).max(by: { $0.added < $1.added }) {
            app.options = earlier.options
            app.certificateID = earlier.certificateID
        }
        apps.append(app)
        save()
        return app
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
