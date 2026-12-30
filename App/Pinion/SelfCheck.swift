#if DEBUG
import Foundation
import PinionInstall
import PinionSigner
import PinionSources

/// Signs and serves an app without asking iOS to install it, which is as far as a simulator can go.
/// scripts/check-app.sh runs this, and puts the files it needs in the app's Documents folder.
enum SelfCheck {
    @MainActor
    static func runIfWanted(_ model: AppModel) async {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--self-check") { await run() }
        if arguments.contains("--sources-check") { await checkSources(model) }
        if arguments.contains("--demo") { await showDemo(model, arguments.last ?? "") }
    }

    /// Fills the app with something to look at, for taking pictures of it.
    @MainActor
    private static func showDemo(_ model: AppModel, _ screen: String) async {
        let documents = URL.documentsDirectory
        do {
            if model.certificates.all.isEmpty {
                let p12 = try Data(contentsOf: documents.appendingPathComponent("id.p12"))
                let profile = try Data(contentsOf: documents.appendingPathComponent("profile.plist"))
                try model.certificates.add(p12: p12, password: "test", profile: profile)
            }
            if model.library.apps.isEmpty {
                for (name, days) in [("Reader", 212), ("Podcasts", 21), ("Arcade", 3), ("Sketchpad", nil), ("Timer", nil)] as [(String, Int?)] {
                    let app = try await model.library.add(documents.appendingPathComponent("in.ipa"))
                    model.library.update(app.id) {
                        $0.options.name = name
                        $0.lastInstall = days.map {
                            .init(date: .now, version: "1.0", bundleID: "com.example.\(name.lowercased())", expires: .now.addingTimeInterval(Double($0) * 86400 + 3600))
                        }
                    }
                }
            }
            if screen.hasPrefix("source") || screen == "updates" {
                let address = URL(string: "http://127.0.0.1:8177/apps.json")!
                _ = await model.sources.add(address.absoluteString)
                _ = await model.sources.add("http://127.0.0.1:8177/more.json")
                await model.sources.refresh()
                guard let app = model.sources[address]?.feed?.apps.first else { return print("demo failed: no source") }
                model.page = screen == "updates" ? .library : .sources
                if screen == "source-apps" { model.sourcePath = [.source(address)] }
                if screen == "source-app" { model.sourcePath = [.source(address), .app(address, app.id)] }
                for name in ["Reader", "Podcasts"] where screen == "updates" {
                    guard let mine = model.library.apps.first(where: { $0.name == name }) else { continue }
                    model.library.update(mine.id) { $0.following = Following(app, app.versions[1], from: address) }
                }
            }
            if screen.hasPrefix("mod"), let app = model.library.apps.first(where: { $0.name == "Reader" }) {
                let mod = try await model.mods.add(documents.appendingPathComponent("mod.deb"))
                model.use(mod.id, in: app.id, true)
                model.page = .mods
                if screen == "mod" { model.modPath = [mod.id] }
                if screen == "mod-sign", let app = model.library[app.id] { model.sheet = .signing(app) }
            }
            // Remembered from one picture to the next otherwise.
            Appearance.shared.accent = screen == "custom" ? Accent(hex: "FFCC00")! : .lavender
            switch screen {
            case "sign": model.library.apps.last.map { model.sheet = .signing($0) }
            case "certificates": model.page = .settings
            case "appearance", "custom": (model.page, model.settingsPath) = (.settings, [.appearance])
            case "certificate": model.addCertificate()
            default: break
            }
            print("demo ready")
        } catch {
            print("demo failed: \(error)")
        }
    }

    /// Follows an app from a source that check-app.sh serves, through to its update being ready to install.
    @MainActor
    private static func checkSources(_ model: AppModel) async {
        func expect(_ isTrue: Bool, _ what: String) throws { if !isTrue { throw SourceError(what) } }
        func waitForDownload() async throws {
            for _ in 0..<150 where !model.downloads.items.isEmpty {
                if case .failed(let message)? = model.downloads.items.first?.state { throw SourceError(message) }
                try await Task.sleep(for: .milliseconds(200))
            }
            try expect(model.downloads.items.isEmpty, "the download never finished")
        }
        do {
            if model.certificates.all.isEmpty {
                try model.certificates.add(
                    p12: Data(contentsOf: URL.documentsDirectory.appendingPathComponent("id.p12")), password: "test",
                    profile: Data(contentsOf: URL.documentsDirectory.appendingPathComponent("profile.plist"))
                )
            }
            let address = URL(string: "http://127.0.0.1:8177/apps.json")!
            let problems = await model.sources.add(address.absoluteString)
            try expect(problems.isEmpty, "adding: \(problems)")
            guard let listing = model.sources[address]?.feed?.apps.first else { throw SourceError("nothing listed") }

            model.download(listing, listing.versions[1], from: address)
            try await waitForDownload()
            guard let app = model.library.apps.first(where: { $0.following?.version == "1.0" }) else { throw SourceError("not in the library") }
            try expect(model.updates.isEmpty, "offered a version that was passed over")
            model.library.update(app.id) {
                $0.skipped = nil
                $0.options.name = "Mine"
                $0.options.bundleID = "com.example.mine"
                $0.lastInstall = .init(date: .now, version: "1.0", bundleID: "com.example.mine", expires: .distantFuture)
            }

            let mod = try await model.mods.add(URL.documentsDirectory.appendingPathComponent("mod.deb"))
            let again = try await model.mods.add(URL.documentsDirectory.appendingPathComponent("mod.deb"))
            try expect(mod.id == again.id && model.mods.all.count == 1, "the same mod twice")
            model.use(mod.id, in: app.id, true)

            await model.sources.refresh()
            guard let update = model.updates.first, model.updates.count == 1 else { throw SourceError("no update") }
            try expect(update.version.version == "2.0", "the wrong update")
            // Pinion does the same check when it opens, and counts what it finds as seen.
            UserDefaults.standard.removeObject(forKey: UpdateAlerts.knownKey)
            let first = await model.alerts.tell(model.updates, isSeen: false)
            let second = await model.alerts.tell(model.updates, isSeen: false)
            try expect(first && !second, "told \(first), then \(second)")

            model.sheet = nil
            model.update(update)
            try await waitForDownload()
            guard let updated = model.library[app.id] else { throw SourceError("the app is gone") }
            try expect(updated.options.name == "Mine" && updated.options.bundleID == "com.example.mine", "the options are gone")
            try expect(updated.following?.version == "2.0" && updated.awaitsInstall && model.updates.isEmpty, "not updated")
            if case .signing(let shown, let installs)? = model.sheet, shown.id == app.id, installs {} else { throw SourceError("the install didn't start") }

            try expect(updated.mods == [mod.id], "the mod is gone")
            guard let certificate = model.certificates.preferred else { throw SourceError("no certificate") }
            let mods = try [.filePickerFix()] + model.modsToSign(updated, with: certificate)
            let signed = try certificate.signer().sign(
                ipa: model.library.ipa(for: app.id), in: FileManager.default.temporaryDirectory.appendingPathComponent("Signing-check"),
                options: updated.options, mods: mods, hooks: Bundle.main.url(forResource: "ElleKit", withExtension: "zip")
            )
            for name in ["Tweak.dylib", "FilePickerFix.dylib", "CydiaSubstrate.framework/CydiaSubstrate"] {
                try expect(FileManager.default.fileExists(atPath: signed.app.appendingPathComponent("Frameworks/\(name)").path), "\(name) isn't in the app")
            }

            model.removeMod(mod.id)
            model.library.remove(app.id)
            model.sources.remove(address)
            finish("SOURCES PASSED")
        } catch {
            finish("SOURCES FAILED: \(error.localizedDescription)")
        }
    }

    private static func run() async {
        do {
            let documents = URL.documentsDirectory
            func file(_ name: String) throws -> Data { try Data(contentsOf: documents.appendingPathComponent(name)) }

            guard let saved = Keychain.general.read("authority") else { throw SigningError("The keychain didn't keep the authority.") }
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
