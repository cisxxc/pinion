import Foundation
import Observation

struct InstallRecord: Codable, Identifiable, Sendable {
    var id = UUID()
    var date = Date.now
    var name: String
    var version: String
    var bundleID: String
    var certificate: String
    /// Missing if it went well, as far as Pinion can tell.
    var problem: String?
}

@MainActor @Observable
final class InstallHistory {
    /// The newest first.
    private(set) var all: [InstallRecord] = []
    private let file = URL.applicationSupportDirectory.appendingPathComponent("history.json")

    init() { all = (try? JSONDecoder().decode([InstallRecord].self, from: Data(contentsOf: file))) ?? [] }

    func add(_ record: InstallRecord) {
        all = Array(([record] + all).prefix(300))
        save()
    }

    func clear() {
        all = []
        save()
    }

    private func save() { try? JSONEncoder().encode(all).write(to: file, options: .atomic) }
}
