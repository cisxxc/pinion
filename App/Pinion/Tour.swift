#if DEBUG
import Foundation
import PinionInstall
import PinionSigner
import PinionSources
import UIKit
import UserNotifications

/// Sets Pinion up with made-up apps, for the pictures in the readme. scripts/tour.sh records it.
enum Tour {
    static let arguments = ProcessInfo.processInfo.arguments
    static let isOn = arguments.contains("--tour")
    static let address = URL(string: "http://127.0.0.1:8177/apps.json")!

    /// What the file picker gives, in order. It isn't Pinion's own screen, and a recording can't rely on it.
    @MainActor private static var files = ["Certificate.p12", "Profile.mobileprovision", "Reader.ipa"]

    @MainActor static func nextFile() -> URL? {
        guard isOn, !files.isEmpty else { return nil }
        return URL.documentsDirectory.appendingPathComponent(files.removeFirst())
    }

    @MainActor static func runIfWanted(_ model: AppModel) async {
        if arguments.contains("--bench") { await bench() }
        guard isOn, arguments.contains("--filled") else { return }
        do {
            if arguments.contains("--ask") { await model.alerts.ask() }
            try await fill(model)
            show(arguments.last ?? "", model)
        } catch {
            model.problem = "The tour couldn't start: \(error.localizedDescription)"
        }
    }

    @MainActor private static func fill(_ model: AppModel) async throws {
        let documents = URL.documentsDirectory
        if model.certificates.all.isEmpty {
            try model.certificates.add(
                p12: Data(contentsOf: documents.appendingPathComponent("Certificate.p12")), password: "wings",
                profile: Data(contentsOf: documents.appendingPathComponent("Profile.mobileprovision"))
            )
        }
        _ = await model.sources.add("\(address.absoluteString) http://127.0.0.1:8177/more.json")
        for (name, days) in [("Reader", 329), ("Podcasts", 329), ("Arcade", 21), ("Sketchpad", nil), ("Timer", nil)] as [(String, Int?)] {
            // Reader is there already after the first recording, but not as something that's installed.
            let existing = model.library.apps.first { $0.name == name }
            if let existing, existing.following != nil { continue }
            let app = if let existing { existing } else { try await model.library.add(documents.appendingPathComponent("\(name).ipa")) }
            let listing = model.sources[address]?.feed?.apps.first { $0.name == name }
            model.library.update(app.id) {
                $0.lastInstall = days.map {
                    .init(date: .now, version: app.details.version, bundleID: app.details.bundleID, expires: .now.addingTimeInterval(Double($0) * 86400 + 3600))
                }
                if let listing { $0.following = Following(listing, version: app.details.version, from: address) }
            }
        }
        let mod = try await model.mods.add(documents.appendingPathComponent("Night Reader.zip"))
        if let reader = model.library.apps.first(where: { $0.name == "Reader" }), reader.mods == nil {
            model.use(mod.id, in: reader.id, true)
            model.library.update(reader.id) { $0.lastInstall?.date = .now }
        }
    }

    @MainActor private static func show(_ screen: String, _ model: AppModel) {
        let reader = model.library.apps.first { $0.name == "Reader" }
        switch screen {
        case "sources": model.page = .sources
        case "source": (model.page, model.sourcePath) = (.sources, [.source(address)])
        case "signing": model.sheet = reader.map { .signing($0) }
        case "mods": model.page = .mods
        case "appearance": (model.page, model.settingsPath) = (.settings, [.appearance])
        case "about": (model.page, model.settingsPath) = (.settings, [.about])
        default: model.page = .library
        }
    }

    /// Once Pinion is out of sight, a new version comes out, and then iOS lets it check. Only the waiting is made up.
    @MainActor static func leftTheApp(_ model: AppModel) {
        guard isOn, arguments.contains("update") else { return }
        let task = UIApplication.shared.beginBackgroundTask()
        var lines: [String] = []
        func note(_ line: String) {
            lines.append("\(Date.now.formatted(date: .omitted, time: .standard)) \(line)")
            try? Data(lines.joined(separator: "\n").utf8).write(to: URL.documentsDirectory.appendingPathComponent("update.txt"))
        }
        Task {
            note("left, with \(UIApplication.shared.backgroundTimeRemaining) s")
            let web = URL.documentsDirectory.appendingPathComponent("web")
            try? Data(contentsOf: web.appendingPathComponent("later.json")).write(to: web.appendingPathComponent("apps.json"))
            try? await Task.sleep(for: .seconds(1.5))
            note("checking")
            await model.checkInBackground()
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            let shown = await UNUserNotificationCenter.current().deliveredNotifications().map(\.request.content.title)
            note("found \(model.updates.map(\.version.version)), state \(UIApplication.shared.applicationState.rawValue), allowed \(settings.authorizationStatus.rawValue), alerts \(settings.alertSetting.rawValue) \(settings.alertStyle.rawValue), delivered \(shown)")
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    /// Times what happens between tapping the button and iOS having all of the app.
    @MainActor private static func bench() async {
        var lines: [String] = []
        do {
            let documents = URL.documentsDirectory
            func file(_ name: String) throws -> Data { try Data(contentsOf: documents.appendingPathComponent(name)) }
            guard let saved = Keychain.general.read("authority") else { throw SigningError("no authority") }
            let authority = try LocalAuthority(saved: saved)
            let clock = ContinuousClock()
            for name in try FileManager.default.contentsOfDirectory(atPath: documents.appendingPathComponent("bench").path).sorted() where name.hasSuffix(".ipa") {
                for _ in 0..<7 {
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Signing-\(UUID().uuidString)")
                    defer { try? FileManager.default.removeItem(at: folder) }
                    let start = clock.now
                    let signer = try AppSigner(identity: KeychainIdentity(p12: file("Certificate.p12"), password: "wings"), profile: ProvisioningProfile(data: file("Profile.mobileprovision")))
                    let app = try signer.sign(ipa: documents.appendingPathComponent("bench/\(name)"), in: folder)
                    let signed = clock.now
                    let server = try await InstallServer(app: app, identity: authority.makeServerIdentity(), encrypted: false) { _ in }
                    let link = URLComponents(url: server.installLink, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "url" }?.value
                    let (manifest, _) = try await URLSession.shared.data(from: URL(string: link ?? "")!)
                    let plist = try PropertyListSerialization.propertyList(from: manifest, format: nil) as? [String: Any]
                    let asset = ((plist?["items"] as? [[String: Any]])?.first?["assets"] as? [[String: Any]])?.first
                    let (package, _) = try await URLSession.shared.download(from: URL(string: asset?["url"] as? String ?? "")!)
                    let sent = clock.now
                    server.stop()
                    let size = try package.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    lines.append("\(name) sign \((signed - start).seconds) hand-over \((sent - signed).seconds) bytes \(size)")
                }
            }
            lines.append("done")
        } catch {
            lines.append("failed: \(error)")
        }
        try? Data(lines.joined(separator: "\n").utf8).write(to: URL.documentsDirectory.appendingPathComponent("bench.txt"))
        exit(0)
    }
}
#endif
