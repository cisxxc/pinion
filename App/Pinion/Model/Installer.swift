import Foundation
import Observation
import PinionInstall
import PinionSigner
import UIKit

/// Signs an app and hands it to iOS, one at a time.
@MainActor @Observable
final class Installer {
    enum Step: Equatable {
        /// Apple is asked for a profile first.
        case preparing
        case signing
        case asking
        case sending(Double)
        case sent
        /// iOS has said so, which it only does when it wasn't asked in the usual way.
        case installed
        case failed(String)

        var isFinished: Bool {
            switch self {
            case .sent, .installed, .failed: true
            default: false
            }
        }
    }

    private(set) var appID: UUID?
    private(set) var step: Step?
    /// What happened during the last install. Names and identifiers, but nothing secret.
    /// It's kept as it's written, so that it's still there if Pinion closes halfway.
    private(set) var log: [String] = [] { didSet { try? log.joined(separator: "\n").write(to: Self.logFile, atomically: true, encoding: .utf8) } }
    private static let logFile = URL.applicationSupportDirectory.appendingPathComponent("last-install.txt")
    let history = InstallHistory()
    @ObservationIgnored private var record: InstallRecord?

    /// An install that Pinion is still busy with.
    struct Unfinished: Codable {
        var appID: UUID
        var record: InstallRecord
        var install: LibraryApp.Install?
    }
    private static let unfinishedFile = URL.applicationSupportDirectory.appendingPathComponent("unfinished.json")
    /// The one that Pinion was busy with when it closed.
    private(set) var interrupted: Unfinished?

    init() {
        log = (try? String(contentsOf: Self.logFile, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
        interrupted = (try? Data(contentsOf: Self.unfinishedFile)).flatMap { try? JSONDecoder().decode(Unfinished.self, from: $0) }
        remember(nil)
    }

    private func remember(_ unfinished: Unfinished?) {
        guard let unfinished else { return (try? FileManager.default.removeItem(at: Self.unfinishedFile)) ?? () }
        try? JSONEncoder().encode(unfinished).write(to: Self.unfinishedFile, options: .atomic)
    }

    /// - Returns: What it was, the first time that it's asked.
    func takeInterrupted() -> Unfinished? {
        defer { interrupted = nil }
        return interrupted
    }
    private var server: InstallServer?
    @ObservationIgnored private var link: DeviceLink?
    private var folder: URL?
    /// Changes with each install, so that one that was stopped can tell.
    private var run = UUID()

    static let compatibleKey = "compatibleInstalls"

    /// Not by asking iOS, so nobody has to tap anything.
    var isDirect: Bool { link != nil }
    var isBusy: Bool { step.map { !$0.isFinished } ?? false }

    func step(for id: UUID) -> Step? { appID == id ? step : nil }

    /// For when there's something to do before it can be signed.
    func prepare(_ app: LibraryApp) {
        guard !isBusy else { return }
        finish()
        (appID, step) = (app.id, .preparing)
    }

    /// - Parameters:
    ///   - options: The app's own, with whatever the certificate needs.
    ///   - link: How to reach this iPhone directly, for certificates that iOS doesn't take apps from in the usual way.
    func install(_ app: LibraryApp, options: SigningOptions, ipa: URL, icon: CustomIcon?, mods: [Mod], with certificate: SavedCertificate, authority: LocalAuthority?, link: DeviceLink?, library: Library, afterwards: (() async throws -> String)? = nil) async {
        guard !isBusy || step == .preparing && appID == app.id else { return }
        finish()
        let run = self.run
        // An update that arrives while this one is being signed is newer than it.
        let began = Date.now
        appID = app.id
        step = .signing
        let bundleID = options.bundleID(for: app.details.bundleID)
        record = InstallRecord(name: app.name, version: app.details.version, bundleID: bundleID, certificate: certificate.files.account == nil ? certificate.profile(for: bundleID).name : certificate.title)
        log = ["\(app.name) \(app.details.version)", "Certificate: \(certificate.name), \(certificate.profile.kind.rawValue)"]
        log.append("Pinion \(OwnUpdate.currentName), iOS \(UIDevice.current.systemVersion), \(app.size.formatted(.byteCount(style: .file)))")
        if link != nil { log.append("Pinion itself: \(Self.ownSignature(beside: certificate))") }
        if let record { remember(.init(appID: app.id, record: record)) }
        for mod in mods { log.append("Mod: \([mod.contents.name, mod.contents.version].compactMap(\.self).joined(separator: " "))") }
        // Long enough to finish if the app is left for a moment.
        let task = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(task) }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Signing-\(UUID().uuidString)")
        do {
            self.folder = folder
            let own = app.keptFrom, apart = library.groups(apartFrom: app)
            let signed = try await Task.detached(priority: .userInitiated) {
                try certificate.signer(keeping: own, apart: apart).sign(
                    ipa: ipa, in: folder, options: options, icon: icon, mods: mods, hooks: Bundle.main.url(forResource: "ElleKit", withExtension: "zip"),
                    allowed: app.allowedSize
                )
            }.value
            guard run == self.run else { throw CancellationError() }
            for timing in signed.timings {
                log.append("\(timing.step): \(timing.seconds.formatted(.number.precision(.fractionLength(3)))) s")
            }
            log.append("Signed as \(signed.bundleID)")

            let install = LibraryApp.Install(date: began, version: app.details.version, bundleID: signed.bundleID, expires: certificate.expires(for: signed.bundleID), certificateID: certificate.id, isFree: certificate.isFree ? true : nil, signer: certificate.fingerprint,
                team: certificate.profile.teamID, profiles: certificate.files.account == nil ? nil : certificate.profiles.compactMap(\.onlyBundleID))
            if let link {
                self.link = link
                step = .sending(0)
                log.append("Installing it directly")
                if let record { remember(.init(appID: app.id, record: record, install: install)) }
                try await link.install(signed.app, said: { [weak self] line in
                    if let self, run == self.run { log.append(line) }
                }) { [weak self] fraction in
                    if let self, run == self.run, case .sending = step { step = .sending(fraction) }
                }
                guard run == self.run else { throw CancellationError() }
                log.append("Installed")
                library.update(app.id) { $0.lastInstall = install }
                if let afterwards { log.append(try await afterwards()) }
                step = .installed
                keep(nil)
                try? FileManager.default.removeItem(at: folder)
                await link.check()
                return
            }
            guard let authority else { throw SigningError(String(localized: "Allow Local Installs in Settings first.")) }
            let server = try await InstallServer(
                app: signed, identity: authority.makeServerIdentity(),
                encrypted: UserDefaults.standard.bool(forKey: Self.compatibleKey)
            ) { [weak self] event in
                Task { @MainActor in
                    guard self?.run == run else { return }
                    self?.handle(event) { library.update(app.id) { $0.lastInstall = install } }
                }
            }
            guard run == self.run else { return server.stop() }
            self.server = server
            step = .asking
            // From here on it's up to iOS, and there's no telling whether someone tapped Cancel.
            remember(nil)
            log.append("Asking iOS to install it")
            if await !UIApplication.shared.open(server.installLink) { throw SigningError(String(localized: "iOS didn’t open the install link.")) }
        } catch {
            // It was stopped, and may have written more since.
            guard run == self.run else {
                try? FileManager.default.removeItem(at: folder)
                return
            }
            step = .failed(error.said)
            keep(error.said)
            log.append("Failed: \(error.localizedDescription)")
        }
    }

    /// It failed in a way that Compatible Installs may well get around.
    private(set) var couldBeCompatible = false

    /// Stops the server and clears up. iOS doesn't say when it has finished, or if someone tapped Cancel.
    func finish() {
        run = UUID()
        couldBeCompatible = false
        remember(nil)
        server?.stop()
        server = nil
        link?.stopInstalling()
        link = nil
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
        step = nil
        appID = nil
    }

    /// Ending the certificate that Pinion was signed with would stop Pinion as well.
    private static func ownSignature(beside certificate: SavedCertificate) -> String {
        guard let own = OwnSignature.profile else { return "no profile" }
        let who = certificate.matches(own) ? "the same certificate" : own.teamID == certificate.profile.teamID ? "another certificate from the same account" : "another account"
        return "\(own.isFree ? "free" : own.kind.rawValue), \(who)"
    }

    private func keep(_ problem: String?) {
        remember(nil)
        guard var record else { return }
        self.record = nil
        record.problem = problem
        history.add(record)
    }

    private func handle(_ event: InstallServer.Event, whenSent: () -> Void) {
        guard step != nil else { return }
        switch event {
        case .askedForManifest:
            log.append("iOS read the install details")
        case .sending(let fraction):
            if step != .sent { step = .sending(fraction) }
        case .sent:
            if step != .sent {
                log.append("Sent to iOS")
                keep(nil)
            }
            step = .sent
            whenSent()
        case .failed(let message):
            log.append("Sending stopped: \(message)")
            if step != .sent {
                let said = String(localized: "iOS stopped receiving the app. Try again, or turn on Compatible Installs in Settings.")
                couldBeCompatible = !UserDefaults.standard.bool(forKey: Self.compatibleKey)
                step = .failed(said)
                keep(said)
            }
        }
    }
}
