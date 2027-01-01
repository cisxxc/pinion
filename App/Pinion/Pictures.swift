#if DEBUG
import PinionInstall
import PinionSources
import SwiftUI

/// Fills Pinion with sample apps and opens one screen, for the pictures on the website. scripts/pictures.sh takes them.
/// The screens are the real ones. Only what's in them is made up, as a simulator has no account, VPN or iPhone to install on.
enum Pictures {
    private static let environment = ProcessInfo.processInfo.environment
    static let screen = environment["PINION_PICTURE"]
    /// What to search for on GitHub, so that the picture has something in it.
    static var search: String? { screen == "github" ? "LiveContainer" : nil }
    static var guideStep: Int? { environment["PINION_STEP"].flatMap(Int.init) }

    private static let address = URL(string: "http://127.0.0.1:8177/apps.json")!
    private static let email = "robin@example.com"
    private static let team = "TESTTEAM01"

    @MainActor static func runIfWanted(_ model: AppModel) async {
        // The way it is the first time.
        guard let screen, screen != "start" else { return }
        do {
            // Or the update would be there before there's a picture of it.
            UserDefaults.standard.set(DownloadsAhead.off.rawValue, forKey: DownloadsAhead.key)
            if environment["PINION_ACCOUNT"] == "1" { try fillAccount(model) }
            if model.library.apps.isEmpty { try await fill(model) }
            // Sources are read from disk again each time.
            for _ in 0..<40 where model.sources[address]?.feed == nil || model.updates.isEmpty { try await Task.sleep(for: .milliseconds(200)) }
            await show(screen, model)
            if let y = environment["PINION_SCROLL"].flatMap(Double.init) {
                for _ in 0..<3 {
                    try await Task.sleep(for: .seconds(1.2))
                    scroll(to: y)
                }
            }
        } catch {
            model.problem = "No picture: \(error)"
        }
    }

    private static func file(_ name: String) -> URL { URL.documentsDirectory.appendingPathComponent(name) }

    @MainActor private static func fill(_ model: AppModel) async throws {
        model.localCertificate.check()
        if let saved = Keychain.general.read("authority") { try LocalAuthority(saved: saved).certificate.write(to: file("authority.cer")) }
        if model.certificates.all.isEmpty {
            try model.certificates.add(p12: Data(contentsOf: file("Certificate.p12")), password: "wings", profile: Data(contentsOf: file("Profile.mobileprovision")))
        }
        _ = await model.sources.add("\(address.absoluteString) http://127.0.0.1:8177/more.json")
        let certificate = model.certificates.preferred
        for (name, days) in [("Reader", 329), ("Podcasts", 329), ("Arcade", 21), ("Sketchpad", nil), ("Timer", nil)] as [(String, Int?)] {
            let app = try await model.library.add(file("\(name).ipa"))
            let listing = model.sources[address]?.feed?.apps.first { $0.name == name }
            model.library.update(app.id) {
                $0.lastInstall = days.map {
                    .init(date: .now, version: app.details.version, bundleID: app.details.bundleID, expires: .now + Double($0) * 86400 + 3600, certificateID: certificate?.id)
                }
                if let listing { $0.following = Following(listing, version: app.details.version, from: address) }
            }
        }
        let mod = try await model.mods.add(file("Night Reader.zip"))
        if let reader = reader(model) {
            model.use(mod.id, in: reader.id, true)
            model.library.update(reader.id) { $0.lastInstall?.date = .now }
        }
    }

    /// As if someone had gone through the guide, with three apps on their iPhone.
    @MainActor private static func fillAccount(_ model: AppModel) throws {
        let account = AccountStore.Account(
            email: email, session: .init(token: "", duration: 0, expiry: 0, adsid: ""), teams: [.init(id: team, name: "Robin Finch", isFree: true)], teamID: team,
            idsLeft: 7, idsMax: 10, ids: ["Reader", "Podcasts", "LiveContainer"].enumerated().map { .init(id: "com.example.\($1.lowercased()).\(team.lowercased())", name: $1, ends: (Date.now + Double($0 + 3) * 86400).timeIntervalSince1970) }
        )
        try Keychain.general.write(JSONEncoder().encode(account), "account")
        model.accounts.load()
        let certificate = try model.certificates.take(p12: Data(contentsOf: file("Free.p12")), password: "wings", profiles: [Data(contentsOf: file("Free.mobileprovision"))], account: "\(email)|\(team)")
        model.certificates.prefer(certificate)
        for (name, days) in [("Reader", 5.3), ("Podcasts", 2.2)] {
            guard let app = model.library.apps.first(where: { $0.name == name }) else { continue }
            model.library.update(app.id) {
                $0.certificateID = certificate.id
                $0.lastInstall = .init(date: .now, version: app.details.version, bundleID: app.details.bundleID, expires: .now + days * 86400, certificateID: certificate.id, isFree: true, signer: certificate.name, team: team)
            }
        }
        func seen(_ id: String, _ name: String) -> DeviceLink.SeenApp { .init(id: id, name: name, version: "1.0", container: "/", signer: certificate.name) }
        model.link.pretend(
            pairing: .init(pairing: "", key: "", udid: "", name: "Robin’s iPhone", model: AppModel.machine), status: .ready,
            seen: [seen("com.example.reader", "Reader"), seen("com.example.podcasts", "Podcasts"), seen("com.kdt.livecontainer", "LiveContainer")]
        )
    }

    @MainActor private static func reader(_ model: AppModel) -> LibraryApp? { model.library.apps.first { $0.name == "Reader" } }

    @MainActor private static func show(_ screen: String, _ model: AppModel) async {
        func settings(_ path: AppModel.SettingsRoute...) { (model.page, model.settingsPath) = (.settings, path) }
        switch screen {
        case "sources": model.page = .sources
        case "source": (model.page, model.sourcePath) = (.sources, [.source(address)])
        case "source-app":
            guard let app = model.sources[address]?.feed?.apps.first else { return }
            (model.page, model.sourcePath) = (.sources, [.source(address), .app(address, app.id)])
        case "source-library": (model.page, model.sheet) = (.sources, .sourceLibrary)
        case "new-source", "github": (model.page, model.sheet) = (.sources, .newSource)
        case "sign": model.sheet = reader(model).map { .signing($0) }
        case "sign-go": model.sheet = reader(model).map { .signing($0, installs: true) }
        case "sign-new": model.sheet = model.library.apps.first { $0.name == "Sketchpad" }.map { .signing($0) }
        case "compare": model.sheet = model.updates.first.map { .compare($0) }
        case "resign": (model.page, model.settingsPath, model.sheet) = (.settings, [.certificates], .resign(nil))
        case "mods": model.page = .mods
        case "mod": (model.page, model.modPath) = (.mods, model.mods.all.first.map { [$0.id] } ?? [])
        case "certificates": settings(.certificates)
        case "certificate": (model.page, model.settingsPath, model.sheet) = (.settings, [.certificates], model.certificates.preferred.map { .certificate($0.id) })
        case "new-certificate": (model.page, model.settingsPath, model.sheet) = (.settings, [.certificates], .newCertificate)
        case "settings": settings()
        case "about": settings(.about)
        case "installing": settings(.installing)
        case "local": settings(.installing, .picture("local"))
        case "updates": settings(.updates)
        case "storage": settings(.updates, .picture("storage"))
        case "appearance": settings(.appearance)
        case "notifications": settings(.notifications)
        case "shortcuts": settings(.shortcuts)
        case "automatic-vpn": settings(.shortcuts, .vpn)
        case "connection": settings(.connection)
        case "export": settings(.picture("backup"), .export)
        case "help": settings(.help)
        case "account": settings(.account)
        case "sign-in": settings(.account); try? await Task.sleep(for: .seconds(1)); model.setup.isSigningIn = true
        case "code": model.link.pretend(pairing: nil, status: .unknown, seen: nil, step: .code("482 915")); settings(.account, .guide)
        case "guide": settings(.account, .guide)
        case "wifi": model.sheet = reader(model).map { .signing($0) }; try? await Task.sleep(for: .seconds(2)); Task { _ = await WiFi.ask() }
        case "backup", "automatic-backups", "defaults", "expiry", "container", "ids", "privacy", "history": settings(.picture(screen))
        default: model.page = .library
        }
    }

    /// Pages that only have a link to them, and no route of their own.
    @MainActor @ViewBuilder static func page(_ name: String) -> some View {
        switch name {
        case "local": LocalCertificateView()
        case "storage": StorageView()
        case "backup": BackupSettingsView()
        case "automatic-backups": AutomaticBackupsView()
        case "defaults": SigningDefaultsView()
        case "expiry": ExpiryView()
        case "container": LiveContainerView()
        case "ids": AppIDsView()
        case "privacy": PrivacyView()
        default: HistoryView()
        }
    }

    /// Further down the list that's in front.
    @MainActor private static func scroll(to y: Double) {
        func lists(_ view: UIView) -> [UIScrollView] { (view as? UICollectionView).map { [$0] } ?? view.subviews.flatMap(lists) }
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        var top = window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        guard let view = top?.view, let list = lists(view).last(where: { $0.window != nil && $0.bounds.height > 300 }) else { return }
        let most = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
        list.setContentOffset(.init(x: 0, y: min(y - list.adjustedContentInset.top, most)), animated: false)
    }
}
#endif
