import Foundation
import PinionArchive

/// The list of a bundle's files and their hashes, kept in `_CodeSignature/CodeResources`.
enum ResourceSeal {
    struct File {
        /// Relative to the bundle.
        let path: String
        let digest: FileDigest?
        /// Where it goes, if it's a link.
        let link: String?
    }

    static func make(_ files: [File], executable: String?) throws -> Data {
        var old: [String: Any] = [:]
        var new: [String: Any] = [:]
        for file in files where file.path != executable && file.path != "_CodeSignature/CodeResources" {
            let name = file.path.split(separator: "/").last ?? ""
            let isBase = file.path.hasPrefix("Base.lproj/")
            let isLocalized = file.path.contains(".lproj/") && !isBase
            if isLocalized, file.path.hasSuffix(".lproj/locversion.plist") { continue }

            if let digest = file.digest {
                old[file.path] = isLocalized ? ["hash": digest.sha1, "optional": true] as [String: Any] : digest.sha1
            }
            guard name != ".DS_Store", file.path != "Info.plist", file.path != "PkgInfo" else { continue }
            var entry: [String: Any] = [:]
            if let link = file.link { entry["symlink"] = link }
            if let digest = file.digest { entry["hash2"] = digest.sha256 }
            if isLocalized { entry["optional"] = true }
            new[file.path] = entry
        }
        return try PropertyListSerialization.data(
            fromPropertyList: ["files": old, "files2": new, "rules": rules, "rules2": rules2],
            format: .xml,
            options: 0
        )
    }

    private static var rules: [String: Any] {
        [
            "^.*": true,
            "^.*\\.lproj/": ["optional": true, "weight": 1000.0] as [String: Any],
            "^.*\\.lproj/locversion.plist$": ["omit": true, "weight": 1100.0] as [String: Any],
            "^Base\\.lproj/": ["weight": 1010.0],
            "^version.plist$": true,
        ]
    }

    private static var rules2: [String: Any] {
        [
            ".*\\.dSYM($|/)": ["weight": 11.0],
            "^(.*/)?\\.DS_Store$": ["omit": true, "weight": 2000.0] as [String: Any],
            "^.*": true,
            "^.*\\.lproj/": ["optional": true, "weight": 1000.0] as [String: Any],
            "^.*\\.lproj/locversion.plist$": ["omit": true, "weight": 1100.0] as [String: Any],
            "^Base\\.lproj/": ["weight": 1010.0],
            "^Info\\.plist$": ["omit": true, "weight": 20.0] as [String: Any],
            "^PkgInfo$": ["omit": true, "weight": 20.0] as [String: Any],
            "^embedded\\.provisionprofile$": ["weight": 20.0],
            "^version\\.plist$": ["weight": 20.0],
        ]
    }
}
