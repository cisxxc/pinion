import Foundation

/// Reads the lists that Pinion keeps, such as the library, so that one it can't read is never lost.
///
/// Someone who goes back from a beta opens an older Pinion on what a newer one has saved. If that started over with an empty list,
/// the next change would be saved over the one that was there.
public enum KeptList {
    public enum Outcome: Sendable, Equatable {
        /// It was read, or there's none yet.
        case fine
        /// It's there, but not for now. Nothing may be saved over it.
        case locked
        /// It couldn't be understood, and is kept beside where it was.
        case broken(isRecovered: Bool)
    }

    /// - Parameter copies: Earlier ones to go back to, the newest first.
    public static func read<Value: Decodable>(_ type: Value.Type, from file: URL, copies: [URL] = []) -> (value: Value?, outcome: Outcome) {
        guard FileManager.default.fileExists(atPath: file.path) else { return (nil, .fine) }
        guard let data = try? Data(contentsOf: file) else { return (nil, .locked) }
        if let value = try? JSONDecoder().decode(type, from: data) { return (value, .fine) }
        // If there's no room to keep it, it has to stay where it is.
        guard setAside(data, from: file) else { return (nil, .locked) }
        for copy in copies {
            if let data = try? Data(contentsOf: copy), let value = try? JSONDecoder().decode(type, from: data) { return (value, .broken(isRecovered: true)) }
        }
        return (nil, .broken(isRecovered: false))
    }

    private static func setAside(_ data: Data, from file: URL) -> Bool {
        let folder = file.deletingLastPathComponent(), name = file.deletingPathExtension().lastPathComponent
        for number in 1... {
            let place = folder.appendingPathComponent("\(name)-unreadable-\(number).json")
            // The same one is found again each time, until something is saved.
            if let known = try? Data(contentsOf: place) { if known == data { return true } else { continue } }
            return (try? data.write(to: place, options: .atomic)) != nil
        }
        return false
    }
}

/// Copies of those lists, from just before another version of Pinion got to them.
public struct ListCopies: Sendable {
    let folder: URL
    let kept: Int

    public init(folder: URL, kept: Int = 4) { (self.folder, self.kept) = (folder, kept) }

    /// - Returns: Whether everything that's there was copied.
    @discardableResult
    public func take(_ files: [URL], for version: String, now: Date = Date()) -> Bool {
        let manager = FileManager.default, files = files.filter { manager.fileExists(atPath: $0.path) }
        guard !files.isEmpty else { return true }
        // Names sort by when they were made, as these all have as many digits.
        let place = folder.appendingPathComponent("\(Int(now.timeIntervalSince1970 * 10)) \(version.replacingOccurrences(of: "/", with: "-"))")
        do {
            try manager.createDirectory(at: place, withIntermediateDirectories: true)
            for file in files { try manager.copyItem(at: file, to: place.appendingPathComponent(file.lastPathComponent)) }
        } catch {
            try? manager.removeItem(at: place)
            return false
        }
        for old in all.dropFirst(kept) { try? manager.removeItem(at: old) }
        return true
    }

    private var all: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// The newest first.
    public func of(_ file: URL) -> [URL] { all.map { $0.appendingPathComponent(file.lastPathComponent) }.filter { FileManager.default.fileExists(atPath: $0.path) } }
}
