import Foundation

/// How much an archive may turn into. A few MB can unpack to many GB, by accident or to fill up an iPhone.
public enum UnpackSize {
    /// Apps rarely need more than this. One that does isn't unpacked before someone has said that it's fine.
    public static let usual = 2_000_000_000
    /// More than any mod needs, all of its files together.
    public static let mod = 1_000_000_000

    /// Whether to ask before unpacking something.
    /// - Parameters:
    ///   - size: What it unpacks to.
    ///   - file: How big it is now. Apps shrink to a third or so, and hardly ever to a tenth.
    ///   - allowed: What someone said was fine before. An update may be a little bigger than that.
    public static func needsAsking(_ size: Int, file: Int, allowed: Int? = nil) -> Bool {
        guard size > usual || size > 500_000_000 && size / 10 > file else { return false }
        return allowed.map { size - size / 5 > $0 } ?? true
    }

    static let tooBig = ArchiveError("This file unpacks to more than Pinion can handle.")

    /// Throws if there's no room for this much in a folder, which doesn't have to be there yet.
    public static func checkSpace(for size: Int, in folder: URL) throws {
        // Signing takes a little more, and iOS needs some for itself. Small things still fit when there's not much left.
        guard let free = free(at: folder), size > free - min(size, 200_000_000) else { return }
        throw ArchiveError("Unpacking this takes \(text(size)), and only \(text(free)) is free. Free up some space first.")
    }

    public static func text(_ size: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) }

    /// Nil if the system doesn't say.
    private static func free(at folder: URL) -> Int? {
        var place = folder
        while place.path != "/", !FileManager.default.fileExists(atPath: place.path) { place.deleteLastPathComponent() }
        let now = ((try? FileManager.default.attributesOfFileSystem(forPath: place.path))?[.systemFreeSize] as? NSNumber)?.intValue
        #if canImport(Darwin)
        // With what iOS would clear up for it. It doesn't always know, and says 0 then.
        let soon = (try? place.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage.map { Int($0) }
        return [now, soon].compactMap { $0 }.max()
        #else
        return now
        #endif
    }
}
