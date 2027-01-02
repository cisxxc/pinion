import Foundation
import PinionBackup

/// Where the lists that matter are, and the copies of them.
enum SavedLists {
    static let library = place("Library/library.json"), waiting = place("Library/waiting.json"), mods = place("Mods/mods.json"), data = place("Saved Data/saved.json")
    private static let copies = ListCopies(folder: URL.applicationSupportDirectory.appendingPathComponent("Copies"))
    private static let key = "lastOpened"
    private static var version: String { "\(OwnUpdate.currentVersion) (\(OwnUpdate.currentBuild))" }

    private static func place(_ path: String) -> URL { URL.applicationSupportDirectory.appendingPathComponent(path) }

    /// Copies everything the first time that another version is opened, before it has read or changed any of it. Whatever reads a list
    /// waits for this.
    private static let hasLooked: Void = {
        guard UserDefaults.standard.string(forKey: key) != version else { return }
        if take() { UserDefaults.standard.set(version, forKey: key) }
    }()

    @discardableResult
    static func take() -> Bool { copies.take([library, waiting, mods, data], for: version) }

    static func read<Value: Decodable>(_ type: Value.Type, from file: URL) -> (value: Value?, outcome: KeptList.Outcome) {
        _ = hasLooked
        return KeptList.read(type, from: file, copies: copies.of(file))
    }
}
