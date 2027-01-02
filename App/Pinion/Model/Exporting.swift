import Foundation
import PinionArchive
import PinionSigner
import UIKit

extension AppModel {
    /// Signs an app and packs it as an IPA, to install in some other way or on another device.
    func exportSigned(_ id: UUID) async throws -> URL {
        let (app, options, certificate, icon, mods) = try await prepare(id)
        let ipa = library.ipa(for: id), version = app.details.version, own = app.keptFrom, apart = library.groups(apartFrom: app)
        let name = "\(app.name) \(options.version ?? version)".map { "/:\\?*\"<>|".contains($0) ? "-" : String($0) }.joined()
        return try await Task.detached(priority: .userInitiated) {
            let files = FileManager.default
            let folder = files.temporaryDirectory.appendingPathComponent("Signing-\(UUID().uuidString)")
            defer { try? files.removeItem(at: folder.appendingPathComponent("app")) }
            let signed = try certificate.signer(keeping: own, apart: apart).sign(
                ipa: ipa, in: folder.appendingPathComponent("app"), options: options, icon: icon, mods: mods, hooks: Bundle.main.url(forResource: "ElleKit", withExtension: "zip"),
                allowed: app.allowedSize
            )
            let result = folder.appendingPathComponent("\(name).ipa")
            let package = try StoredPackage(folder: signed.folder, digests: signed.digests)
            try UnpackSize.checkSpace(for: package.size, in: folder)
            try package.write(to: result)
            return result
        }.value
    }
}
