#if DEBUG
import Foundation
import PinionBackup
import PinionInstall
import PinionSigner
import PinionSources
import UniformTypeIdentifiers
import UserNotifications

/// Signs and serves an app without asking iOS to install it, which is as far as a simulator can go.
/// scripts/check-app.sh runs this, and puts the files it needs in the app's Documents folder.
enum SelfCheck {
    @MainActor
    static func runIfWanted(_ model: AppModel) async {
        if ProcessInfo.processInfo.environment["PINION_PAGE"] != nil { checkPickers() }
        // Opens a page to look at, as links ask first in a simulator.
        if let page = ProcessInfo.processInfo.environment["PINION_PAGE"] {
            let paths: [String: [AppModel.SettingsRoute]] = [
                "settings": [], "about": [.about], "vpn": [.account, .vpn], "connection": [.connection], "shortcuts": [.shortcuts], "installing": [.installing], "updates": [.updates], "help": [.help],
                "appearance": [.appearance], "places": [.places], "guide": [.guide], "container": [.container], "report": [.report],
            ]
            (model.page, model.settingsPath) = (.settings, paths[page] ?? [.account])
        }
        // On top of a sheet, which is where most installs start.
        if ProcessInfo.processInfo.environment["PINION_PAGE"] == "wifi" {
            model.sheet = .newSource
            Task {
                try? await Task.sleep(for: .seconds(2))
                _ = await WiFi.ask()
            }
        }
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--self-check") { await run() }
        if arguments.contains("--sources-check") { await checkSources(model) }
        if arguments.contains("--saved-write") { await writeSaved(model) }
        if arguments.contains("--saved-read") { finish(saved(model)) }
        if arguments.contains("--demo") { await showDemo(model, arguments.last ?? "") }
    }

    /// Whether the files that each picker is for can be chosen in it, going by what iOS makes of real ones, and others can't.
    private static func checkPickers() {
        let folder = URL.documentsDirectory
        func type(_ name: String) -> UTType? {
            let file = folder.appendingPathComponent("picker check.\(name)")
            try? Data("x".utf8).write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            return try? file.resourceValues(forKeys: [.contentTypeKey]).contentType
        }
        var lines: [String] = []
        // Something that's written has to be there again, and gathering mustn't lose it.
        let secret = Data("secret".utf8)
        do { try Keychain.general.write(secret, "check") } catch { lines.append("error: \(error.localizedDescription)") }
        let moved = Keychain.gather()
        lines.append(Keychain.general.read("check") == secret ? "keychain: kept, \(moved) moved" : "error: the keychain lost something")
        Keychain.general.delete("check")
        lines.append("Wi-Fi: \(WiFi.isMissing ? "missing" : "there, or not known yet")")
        for files in PickableFiles.allCases where files != .folder {
            let allowed = files.types
            func isAllowed(_ name: String) -> Bool { type(name).map { type in allowed.contains { type.conforms(to: $0) } } ?? false }
            let right = files == .picture ? ["png", "jpg", "heic"] : files.extensions + files.extensions.map { $0.uppercased() }
            for name in right where !isAllowed(name) { lines.append("error: \(files) can't take .\(name), which is \(type(name)?.identifier ?? "nothing")") }
            let others = Set(PickableFiles.allCases.flatMap(\.extensions) + ["txt", "pdf", "png", "mov", "docx", "json", "swift", "abcxyz"]).subtracting(right)
            let wrong = others.filter(isAllowed).sorted()
            lines.append("\(files): \(allowed.map(\.identifier).sorted()) also takes \(wrong)")
        }
        try? lines.joined(separator: "\n").write(to: folder.appendingPathComponent("pickers.txt"), atomically: true, encoding: .utf8)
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
            case "export": (model.page, model.settingsPath) = (.settings, [.export])
            case "own": (model.page, model.settingsPath) = (.settings, [.about])
            case "new-source": model.sheet = .newSource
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
            // A new simulator doesn't allow any, and nobody is there to tap Allow. These don't ask.
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .provisional])
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            let isAllowed = status == .authorized || status == .provisional
            if !isAllowed { print("self-check notifications: not allowed here, so not checked") }
            let first = await model.alerts.tell(model.updates, isSeen: false)
            let second = await model.alerts.tell(model.updates, isSeen: false)
            try expect(first == isAllowed && !second, "told \(first), then \(second), with notifications at \(status.rawValue)")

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

            // Everything out, all of it gone, and back in again.
            let shared = try await model.export(BackupParts(), password: nil)
            let text = try String(contentsOf: shared, encoding: .utf8)
            try expect(!text.contains("certificates") && !text.contains("password") && text.contains("com.example.mine"), "the shared settings hold too much or too little")
            // One that someone added things to that only belong in a file with a password.
            guard var forged = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { throw SourceError("the shared settings aren't readable") }
            (forged["gitHubToken"], forged["account"]) = ("token", ["account": Data("x".utf8).base64EncodedString()])
            try JSONSerialization.data(withJSONObject: forged).write(to: shared)
            let plain = try await AppModel.openBackup(shared, password: nil).backup
            try expect(plain.gitHubToken == nil && plain.account == nil && plain.apps?.isEmpty == false, "a file without a password got to add access")
            for withFiles in [true, false] {
                let file = try await model.export(BackupParts(files: withFiles), password: "correct horse")
                model.removeMod(mod.id)
                model.library.apps.forEach { model.library.remove($0.id) }
                model.sources.remove(address)
                model.certificates.all.forEach(model.certificates.remove)
                try expect(model.library.apps.isEmpty && model.certificates.all.isEmpty, "not empty")
                try expect((try? await AppModel.openBackup(file, password: "wrong horse")) == nil, "opened with the wrong password")
                let opened = try await AppModel.openBackup(file, password: "correct horse")
                try expect(model.access(in: opened.backup).certificates.count == 1, "the backup doesn't say that it adds a certificate")
                let failed = await model.restore(opened, BackupParts(files: true, follows: true))
                try expect(failed.isEmpty, "restoring: \(failed)")
                await model.sources.refresh()
                if !withFiles {
                    guard let recipe = model.library.waiting.first, model.library.apps.isEmpty, let listing = model.listing(for: recipe) else { throw SourceError("the app isn't waited for") }
                    model.sheet = nil
                    model.download(listing, listing.versions[0], from: address)
                    try await waitForDownload()
                    try expect(model.library.waiting.isEmpty, "still waiting")
                }
                guard let back = model.library.apps.first, let certificate = model.certificates.preferred else { throw SourceError("not everything is back") }
                try expect(back.options == updated.options && back.mods == [mod.id] && back.following?.version == "2.0", "the app isn't set up as it was")
                let mods = try model.modsToSign(back, with: certificate)
                let place = FileManager.default.temporaryDirectory.appendingPathComponent("Signing-\(withFiles)")
                let again = try certificate.signer().sign(
                    ipa: model.library.ipa(for: back.id), in: place, options: back.options, mods: mods, hooks: Bundle.main.url(forResource: "ElleKit", withExtension: "zip")
                )
                try expect(again.name == "Mine" && FileManager.default.fileExists(atPath: again.app.appendingPathComponent("Frameworks/Tweak.dylib").path), "signed differently")
                if withFiles { continue }
                model.library.remove(back.id)
            }
            model.removeMod(mod.id)
            model.sources.remove(address)
            // GitHub limits how often it answers, so this only says how it went.
            do {
                try await model.sources.addProject("khcrysalis/Feather", early: false)
                let project = model.sources.all.first
                print("self-check github: \(project?.name ?? "") has \(project?.feed?.apps.map { "\($0.name) \($0.versions[0].version)" } ?? [])")
                if let project { model.sources.remove(project.url) }
                print("self-check github search: \(try await GitHubAccess.search("ios signer").prefix(2).map(\.id))")
            } catch {
                print("self-check github: \(error.localizedDescription)")
            }
            finish("SOURCES PASSED")
        } catch {
            finish("SOURCES FAILED: \(error.localizedDescription)")
        }
    }

    // MARK: Going from one version to another

    /// What scripts/check-switching.sh compares.
    @MainActor
    private static func saved(_ model: AppModel) -> String {
        let isFine = (model.library.outcomes + [model.mods.outcome]).allSatisfy { $0 == .fine }
        let apps = model.library.apps.map { "\($0.options.name ?? "?") from \($0.following?.name ?? "?") with \($0.mods?.count ?? 0)" }
        return "SAVED \(isFine ? "fine" : "BROKEN") apps: \(apps) mods: \(model.mods.all.map(\.name)) waiting: \(model.library.waiting.count)"
    }

    /// Saves one of everything. Whatever a version adds to these has to be set here as well, or nothing shows that older ones can do without it.
    @MainActor
    private static func writeSaved(_ model: AppModel) async {
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            model.library.apps.forEach { model.library.remove($0.id) }
            model.mods.all.forEach { model.mods.remove($0.id) }
            model.library.waiting.forEach(model.library.forget)

            let place = folder.appendingPathComponent("mod")
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: place.appendingPathComponent("A.dylib"))
            let mod = SavedMod(id: UUID(), contents: .init(name: "Mod", items: [.init(name: "A.dylib", kind: .library)]), fileName: "A.dylib", fingerprint: "1", added: .now, updatesItself: false)
            let modID = try model.mods.restore(mod, from: place)

            let json = #"{"name":"A","bundleID":"com.example.saved","version":"1.0","families":[1],"platforms":[],"isEncrypted":false,"extensionCount":0,"permissions":[],"keychainGroups":["com.example.shared"]}"#
            let app = LibraryApp(id: UUID(), details: try JSONDecoder().decode(AppDetails.self, from: Data(json.utf8)), size: 1, added: .now)
            try Data("x".utf8).write(to: folder.appendingPathComponent("\(app.id).ipa"))
            try model.library.restore(app, from: folder)
            model.library.update(app.id) {
                $0.options.name = "Kept"
                ($0.options.sharesLogins, $0.options.ppqSuffix, $0.options.usesGlass, $0.options.leavesOut) = (true, "abc", false, ["A.framework"])
                $0.following = Following(file: URL(filePath: "/a"), name: "Source")
                ($0.mods, $0.isMuted, $0.isPinned, $0.group, $0.isPinion) = ([modID], true, true, "Group", false)
                $0.previous = .init(details: app.details, size: 1, following: nil, isPinion: false)
            }
            guard var recipe = model.library[app.id]?.recipe else { throw SourceError("the app wasn't kept") }
            (recipe.id, recipe.bundleID) = (UUID(), "com.example.waiting")
            model.library.use(recipe)
            finish(saved(model))
        } catch {
            finish("SAVED FAILED: \(error.localizedDescription)")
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
        // What's printed just before leaving can get lost on its way to the script, so that reads this.
        try? Data("self-check \(result)\n".utf8).write(to: URL.documentsDirectory.appendingPathComponent("result.txt"))
        exit(0)
    }
}
#endif
