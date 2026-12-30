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

    init() {
        do {
            if let saved = Keychain.general.read("authority") {
                authority = try LocalAuthority(saved: saved)
            } else {
                let made = try LocalAuthority()
                // Only useful if it can be kept, as trusting it takes several steps.
                try Keychain.general.write(made.saved(), "authority")
                authority = made
            }
        } catch {
            authority = nil
            problem = error.localizedDescription
        }
        check()
    }

    /// From a backup, so that one that's been trusted already doesn't have to be again.
    func restore(_ saved: Data) {
        guard !isTrusted, let restored = try? LocalAuthority(saved: saved) else { return }
        try? Keychain.general.write(saved, "authority")
        authority = restored
        check()
    }

    func check() { isTrusted = (try? authority?.isTrusted()) ?? false }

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
            problem = error.localizedDescription
        }
    }
}
