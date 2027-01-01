import Foundation
import Observation
import PinionInstall
import PinionSigner
import UIKit

/// The certificate that lets iOS accept apps from Pinion's own server. It's made on the device and trusted once.
@MainActor @Observable
final class LocalCertificate {
    private(set) var isTrusted = false
    private(set) var problem: String?
    private(set) var authority: LocalAuthority?
    private var server: CertificateServer?

    init() { check() }

    /// iOS can start Pinion while the device is locked, when none of this can be read. It's tried again later,
    /// as making a new one then would undo the trust in the one that's there.
    private func load() {
        do {
            switch Keychain.general.look(for: "authority") {
            case .found(let saved): authority = try LocalAuthority(saved: saved)
            case .unreadable: return
            case .missing:
                let made = try LocalAuthority()
                // Only useful if it can be kept, as trusting it takes several steps.
                try Keychain.general.write(made.saved(), "authority")
                authority = made
            }
            problem = nil
        } catch {
            problem = error.said
        }
    }

    /// From a backup, so that one that's been trusted already doesn't have to be again. Any other is left out: whoever made
    /// the backup has its key, and it may not be limited to this iPhone like the ones from Pinion are.
    func restore(_ saved: Data) {
        guard !isTrusted, let restored = try? LocalAuthority(saved: saved), (try? restored.isTrusted()) == true else { return }
        try? Keychain.general.write(saved, "authority")
        authority = restored
        check()
    }

    func check() {
        if authority == nil { load() }
        isTrusted = (try? authority?.isTrusted()) ?? false
    }

    /// Opens Safari, which is the only way to offer a certificate to iOS.
    func offer() async {
        guard let authority else { return }
        do {
            let server = try await CertificateServer(certificate: authority.certificate)
            self.server = server
            problem = nil
            // Safari comes to the front to download it, so this has to keep running behind it for a moment.
            let task = UIApplication.shared.beginBackgroundTask()
            await UIApplication.shared.open(server.link)
            try? await Task.sleep(for: .seconds(20))
            UIApplication.shared.endBackgroundTask(task)
        } catch {
            problem = error.said
        }
    }
}
