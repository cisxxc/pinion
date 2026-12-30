import Foundation
import Observation
import PinionArchive
import PinionInstall
import PinionSigner
import UIKit

@MainActor @Observable
final class ProofModel {
    enum FileKind: CaseIterable, Identifiable {
        case certificate, profile, app
        var id: Self { self }

        var extensions: [String] {
            switch self {
            case .certificate: ["p12", "pfx"]
            case .profile: ["mobileprovision"]
            case .app: ["ipa"]
            }
        }
    }

    var password: String { didSet { save(password.data(using: .utf8), .password) } }
    var bundleID = ""
    var isEncrypted = false
    private(set) var isTrusted = false
    private(set) var certificateName: String?
    private(set) var profileName: String?
    private(set) var appName: String?
    private(set) var log: [String] = []
    private var isBusy = false

    private var certificate: Data?
    private var profile: Data?
    private var app: URL?
    private var authority: LocalAuthority?
    private var server: InstallServer?
    private var certificateServer: CertificateServer?
    private var lastPercent = -1

    var isReady: Bool { certificate != nil && profile != nil && app != nil && isTrusted && !isBusy }

    init() {
        password = Keychain.read(.password).map { String(decoding: $0, as: UTF8.self) } ?? ""
        certificate = Keychain.read(.certificate)
        profile = Keychain.read(.profile)
        certificateName = certificate == nil ? nil : "Saved"
        profileName = profile.flatMap { try? ProvisioningProfile(data: $0).name }
        try? FileManager.default.removeItem(at: Self.workFolder)
        do {
            if let saved = Keychain.read(.authority) {
                authority = try LocalAuthority(saved: saved)
            } else {
                let made = try LocalAuthority()
                // Only useful if it can be kept, as trusting it takes several steps.
                try Keychain.write(made.saved(), .authority)
                authority = made
            }
        } catch {
            log.append("Local certificate: \(error.localizedDescription)")
        }
        checkTrust()
    }

    func checkTrust() { isTrusted = (try? authority?.isTrusted()) ?? false }

    // MARK: Files

    /// - Parameter wanted: What it was chosen as. Files shared from other apps are told apart by their names.
    func open(_ url: URL, as wanted: FileKind? = nil) {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let kind = FileKind.allCases.first { $0.extensions.contains(url.pathExtension.lowercased()) }
            guard let kind, wanted == nil || kind == wanted else {
                let names = (wanted?.extensions ?? FileKind.allCases.flatMap(\.extensions)).map { ".\($0)" }
                throw SigningError("\(url.lastPathComponent) isn't the right kind of file. Choose a \(names.formatted(.list(type: .or))) file.")
            }
            switch kind {
            case .certificate:
                let data = try Data(contentsOf: url)
                certificate = data
                certificateName = url.lastPathComponent
                save(data, .certificate)
            case .profile:
                let data = try Data(contentsOf: url)
                let details = try ProvisioningProfile(data: data)
                profile = data
                profileName = "\(details.name) (\(details.kind.rawValue))"
                save(data, .profile)
                if details.kind == .enterprise {
                    log.append("Enterprise certificate: if it's shared, Apple can revoke it at any time and its apps will stop opening.")
                }
            case .app:
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent("Chosen.ipa")
                try? FileManager.default.removeItem(at: copy)
                try FileManager.default.copyItem(at: url, to: copy)
                app = copy
                appName = url.lastPathComponent
            }
            log.append("Added \(url.lastPathComponent)")
        } catch {
            log.append(error.localizedDescription)
        }
    }

    private func save(_ data: Data?, _ item: Keychain.Item) {
        guard let data else { return }
        do { try Keychain.write(data, item) } catch { log.append(error.localizedDescription) }
    }

    // MARK: Installing

    func offerLocalCertificate() async {
        guard let authority else { return }
        do {
            let server = try await CertificateServer(certificate: authority.certificate)
            certificateServer = server
            // Safari comes to the front to download it, so this has to keep running behind it for a moment.
            let task = UIApplication.shared.beginBackgroundTask()
            await UIApplication.shared.open(server.link)
            try? await Task.sleep(for: .seconds(20))
            UIApplication.shared.endBackgroundTask(task)
        } catch {
            log.append(error.localizedDescription)
        }
    }

    func signAndInstall() async {
        guard let certificate, let profile, let app, let authority else { return }
        isBusy = true
        defer { isBusy = false }
        server?.stop()
        server = nil
        lastPercent = -1
        log = []
        do {
            let password = password
            let options = SigningOptions(bundleID: bundleID.isEmpty ? nil : bundleID)
            let folder = Self.workFolder
            let signed = try await Task.detached(priority: .userInitiated) {
                try? FileManager.default.removeItem(at: folder)
                let identity = try KeychainIdentity(p12: certificate, password: password)
                let signer = try AppSigner(identity: identity, profile: ProvisioningProfile(data: profile))
                return try signer.sign(ipa: app, in: folder, options: options)
            }.value
            log.append("\(signed.name) \(signed.version) (\(signed.bundleID))")
            if let only = try ProvisioningProfile(data: profile).onlyBundleID, only != signed.bundleID {
                log.append("This profile is for \(only). The app should still open, but choosing files in it may not work. To avoid that, use \(only) as the bundle ID. Only one app at a time can have it.")
            }
            for timing in signed.timings {
                log.append("\(timing.step): \(timing.seconds.formatted(.number.precision(.fractionLength(3)))) s")
            }

            let server = try await InstallServer(app: signed, identity: authority.makeServerIdentity(), encrypted: isEncrypted) { [weak self] event in
                Task { @MainActor in self?.handle(event) }
            }
            self.server = server
            log.append("Asking iOS to install it")
            if await !UIApplication.shared.open(server.installLink) { log.append("iOS refused to open the install link") }
        } catch {
            log.append("Failed: \(error.localizedDescription)")
        }
    }

    private func handle(_ event: InstallServer.Event) {
        switch event {
        case .askedForManifest: log.append("iOS read the install details")
        case .sending(let fraction):
            let percent = Int(fraction * 4) * 25
            if percent > lastPercent, percent > 0 { log.append("Sent \(percent)%") }
            lastPercent = max(lastPercent, percent)
        case .sent: log.append("Sent to iOS. Look for it on the Home Screen.")
        case .failed(let message): log.append("Sending stopped: \(message)")
        }
    }

    private static let workFolder = FileManager.default.temporaryDirectory.appendingPathComponent("Signing")
}
