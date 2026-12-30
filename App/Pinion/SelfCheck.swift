#if DEBUG
import Foundation
import PinionInstall
import PinionSigner

/// Signs and serves an app without asking iOS to install it, which is as far as a simulator can go.
/// scripts/check-app.sh runs this, and puts the files it needs in the app's Documents folder.
enum SelfCheck {
    static var isWanted: Bool { ProcessInfo.processInfo.arguments.contains("--self-check") }

    static func run() async {
        do {
            let documents = URL.documentsDirectory
            func file(_ name: String) throws -> Data { try Data(contentsOf: documents.appendingPathComponent(name)) }

            guard let saved = Keychain.read(.authority) else { throw SigningError("The keychain didn't keep the authority.") }
            let authority = try LocalAuthority(saved: saved)
            guard try authority.isTrusted() else {
                try authority.certificate.write(to: documents.appendingPathComponent("authority.cer"))
                finish("NOT TRUSTED YET")
            }

            let identity = try KeychainIdentity(p12: file("id.p12"), password: "test")
            let signer = try AppSigner(identity: identity, profile: ProvisioningProfile(data: file("profile.plist")))
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let app = try signer.sign(ipa: documents.appendingPathComponent("in.ipa"), in: folder)
            let server = try await InstallServer(app: app, identity: authority.makeServerIdentity(), encrypted: true) { _ in }

            // Fetched the way iOS does it: the manifest first, then whatever it points at.
            let link = URLComponents(url: server.installLink, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "url" }?.value
            guard let link, let address = URL(string: link) else { throw SigningError("The install link is wrong.") }
            let (manifest, _) = try await URLSession.shared.data(from: address)
            let plist = try PropertyListSerialization.propertyList(from: manifest, format: nil) as? [String: Any]
            let item = (plist?["items"] as? [[String: Any]])?.first
            let asset = (item?["assets"] as? [[String: Any]])?.first
            guard let source = (asset?["url"] as? String).flatMap(URL.init) else { throw SigningError("The manifest is wrong.") }
            let (package, _) = try await URLSession.shared.data(from: source)
            try package.write(to: documents.appendingPathComponent("served.ipa"))
            server.stop()
            finish("PASSED")
        } catch {
            finish("FAILED: \(error)")
        }
    }

    private static func finish(_ result: String) -> Never {
        print("self-check \(result)")
        exit(0)
    }
}
#endif
