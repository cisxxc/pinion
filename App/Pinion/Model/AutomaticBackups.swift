import Foundation
import Observation
import PinionSigner
import UIKit

/// Makes a full backup every week, without the apps themselves, as those can be fetched again.
@MainActor @Observable
final class AutomaticBackups {
    private static let isOnKey = "backsUpByItself", lastKey = "lastBackup", folderKey = "backupFolder", copiesKey = "backupCopies"
    private static let account = "backupPassword"
    /// How many to keep, in each place.
    private nonisolated static let kept = 4

    private(set) var isOn = UserDefaults.standard.bool(forKey: isOnKey)
    private(set) var last = UserDefaults.standard.object(forKey: lastKey) as? Date
    private(set) var isWorking = false
    private(set) var problem: String?
    /// The ones kept in Pinion, the newest first.
    private(set) var all: [URL] = []
    private(set) var folderName: String?
    private var bookmark = UserDefaults.standard.data(forKey: folderKey)
    private let place = URL.applicationSupportDirectory.appendingPathComponent("Backups")

    init() {
        look()
        folderName = folder()?.lastPathComponent
    }

    func turnOn(password: String) throws {
        try Keychain.general.write(Data(password.utf8), Self.account)
        isOn = true
        UserDefaults.standard.set(true, forKey: Self.isOnKey)
    }

    func turnOff() {
        isOn = false
        problem = nil
        UserDefaults.standard.set(false, forKey: Self.isOnKey)
        Keychain.general.delete(Self.account)
    }

    /// Checks that Pinion can really write there, as iOS can hand over a folder and then refuse.
    func use(_ folder: URL) throws {
        let isScoped = folder.startAccessingSecurityScopedResource()
        defer { if isScoped { folder.stopAccessingSecurityScopedResource() } }
        let test = folder.appendingPathComponent(".pinion-test")
        do {
            try Data("test".utf8).write(to: test)
            try? FileManager.default.removeItem(at: test)
            let data = try folder.bookmarkData()
            bookmark = data
            UserDefaults.standard.set(data, forKey: Self.folderKey)
            UserDefaults.standard.removeObject(forKey: Self.copiesKey)
            folderName = folder.lastPathComponent
            problem = nil
        } catch {
            throw SigningError(String(localized: "iOS doesn’t let Pinion write to that folder. This happens if its profile is made for another app. Backups are still kept in Pinion, and you can save them from here."))
        }
    }

    func forgetFolder() {
        bookmark = nil
        folderName = nil
        problem = nil
        UserDefaults.standard.removeObject(forKey: Self.folderKey)
        UserDefaults.standard.removeObject(forKey: Self.copiesKey)
    }

    func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        look()
    }

    func runIfDue(_ model: AppModel) async {
        guard isOn, last.map({ $0.timeIntervalSinceNow < -7 * 86400 }) ?? true else { return }
        await run(model)
    }

    func run(_ model: AppModel) async {
        // Certificates can't be read while the device is locked, and a backup without them would only look like one.
        guard isOn, !isWorking, UIApplication.shared.isProtectedDataAvailable,
              let password = Keychain.general.read(Self.account).map({ String(decoding: $0, as: UTF8.self) }) else { return }
        isWorking = true
        defer { isWorking = false }
        let task = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(task) }
        do {
            let made = try await model.export(BackupParts(), password: password)
            defer { try? FileManager.default.removeItem(at: made.deletingLastPathComponent()) }
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            let mine = place.appendingPathComponent(made.lastPathComponent)
            try? FileManager.default.removeItem(at: mine)
            try FileManager.default.copyItem(at: made, to: mine)
            look()
            for old in all.dropFirst(Self.kept) { try? FileManager.default.removeItem(at: old) }
            look()
            last = .now
            UserDefaults.standard.set(last, forKey: Self.lastKey)
            problem = nil
            if bookmark != nil { try await copyOut(mine) }
        } catch {
            problem = error.said
        }
    }

    private func copyOut(_ file: URL) async throws {
        guard let folder = folder() else { throw SigningError(String(localized: "The folder for backups can’t be found any more. Choose it again.")) }
        let before = UserDefaults.standard.stringArray(forKey: Self.copiesKey) ?? []
        let names = [file.lastPathComponent] + before.filter { $0 != file.lastPathComponent }
        try await Task.detached {
            let isScoped = folder.startAccessingSecurityScopedResource()
            defer { if isScoped { folder.stopAccessingSecurityScopedResource() } }
            var refused: NSError?, failed: (any Error)?
            // So that iCloud Drive and the like don't read it halfway.
            NSFileCoordinator().coordinate(writingItemAt: folder.appendingPathComponent(file.lastPathComponent), options: .forReplacing, error: &refused) { target in
                do {
                    try? FileManager.default.removeItem(at: target)
                    try FileManager.default.copyItem(at: file, to: target)
                } catch { failed = error }
            }
            if let refused { throw refused }
            if let failed { throw failed }
            // Only ever ones that Pinion put there.
            for name in names.dropFirst(Self.kept) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
        }.value
        UserDefaults.standard.set(Array(names.prefix(Self.kept)), forKey: Self.copiesKey)
    }

    private func folder() -> URL? {
        guard let bookmark else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale) else { return nil }
        if isStale {
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            if let new = try? url.bookmarkData() {
                self.bookmark = new
                UserDefaults.standard.set(new, forKey: Self.folderKey)
            }
        }
        return url
    }

    /// Their names have the date in them, so they sort by it.
    private func look() {
        all = ((try? FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "pinion" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}
