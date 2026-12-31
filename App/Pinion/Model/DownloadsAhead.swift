import Foundation

/// Whether updates are downloaded before anyone asks for them.
enum DownloadsAhead: String, CaseIterable {
    case off, wiFi, always

    static let key = "downloadsAhead"
    static let triedKey = "triedAhead"
    static var current: DownloadsAhead { UserDefaults.standard.string(forKey: key).flatMap(Self.init) ?? .wiFi }

    /// Whether there's plenty of room, going by how much iOS is happy to give to things nobody asked for.
    static func hasRoom(for size: Int64?) -> Bool {
        let free = try? URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForOpportunisticUsageKey]).volumeAvailableCapacityForOpportunisticUsage
        // The download, the copy in the library, and some to spare.
        return (free ?? 0) > 3 * (size ?? 300_000_000)
    }
}
