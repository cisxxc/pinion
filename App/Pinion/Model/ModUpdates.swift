import Foundation
import PinionSigner
import PinionSources
import UIKit
import WidgetKit

extension ModStore {
    @concurrent
    nonisolated static func files(owner: String, repository: String) async throws -> [ModFile] {
        let token = GitHubAccess.token
        let (data, response) = try await URLSession.shared.data(for: GitHub.releases(owner: owner, repository: repository, token: token))
        switch (response as? HTTPURLResponse)?.statusCode ?? 200 {
        case 200..<300: break
        case 404: throw SourceError(String(localized: "There’s nothing at this address, or it’s private."))
        case 403, 429: throw SourceError(String(localized: "GitHub doesn’t allow more checks right now. Try again later, or add a token in Settings."))
        case let status: throw SourceError(String(localized: "The server answered with error \(status)."))
        }
        return ModFile.read(data)
    }

    /// Asks GitHub about every mod that came from there.
    func check() async {
        lastCheck = .now
        var files: [String: [ModFile]] = [:]
        for mod in all {
            guard let origin = mod.origin else { continue }
            let project = "\(origin.owner)/\(origin.repository)"
            if files[project] == nil { files[project] = (try? await Self.files(owner: origin.owner, repository: origin.repository)) ?? [] }
            // What it said before still counts if there was no answer.
            if let found = files[project], !found.isEmpty { updates[mod.id] = origin.update(in: found, skipping: mod.skipped) }
        }
    }

    func checkIfOld() async {
        if lastCheck.timeIntervalSinceNow < -3600 { await check() }
    }

    func get(_ file: ModFile, owner: String, repository: String, replacing: UUID?) async throws -> SavedMod {
        let (download, response) = try await URLSession.shared.download(from: await GitHubAccess.direct(file.url))
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) { throw SourceError(String(localized: "The server answered with error \(status).")) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Mod-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let place = folder.appendingPathComponent((file.file as NSString).lastPathComponent)
        try FileManager.default.moveItem(at: download, to: place)
        let mod = try await add(place, replacing: replacing)
        follow(mod.id, ModOrigin(owner: owner, repository: repository, file))
        return self[mod.id] ?? mod
    }
}

extension AppModel {
    /// Gets the newer version, and has the apps with it wait to be installed again.
    func updateMod(_ id: UUID) async throws {
        guard let mod = mods[id], let origin = mod.origin, let file = mods.updates[id] else { return }
        _ = try await mods.get(file, owner: origin.owner, repository: origin.repository, replacing: id)
        markChanged(withMod: id)
    }

    func markChanged(withMod id: UUID) {
        for app in library.apps where app.mods?.contains(id) == true { library.update(app.id) { $0.added = .now } }
    }

    /// - Parameter isOld: Only if it has been a while.
    func checkMods(ifOld: Bool = false) async {
        if ifOld { await mods.checkIfOld() } else { await mods.check() }
        var changed = false
        for mod in mods.all where mod.updatesItself != false {
            guard let file = mods.updates[mod.id], mod.origin?.isChanged(by: file) == false else { continue }
            guard (try? await updateMod(mod.id)) != nil else { continue }
            changed = changed || library.apps.contains { $0.mods?.contains(mod.id) == true && $0.awaitsInstall }
        }
        guard changed, UIApplication.shared.applicationState != .active, UpdateAlerts.isEnabled else { return }
        await tellWaiting()
    }

    func tellWaiting() async {
        let waiting = library.apps.filter(\.awaitsInstall)
        guard !waiting.isEmpty else { return }
        await alerts.tellReady(waiting.map(\.name))
    }

    /// Leaves word for the widget, if anything's different.
    func tellWidget() {
        let certificate = certificates.preferred, accent = Appearance.shared.accent
        let facts = WidgetFacts(
            certificate: certificate?.title, expires: certificate?.expires,
            updates: updates.map(\.app.name) + (own.version == nil ? [] : ["Pinion"]), ready: library.apps.filter(\.awaitsInstall).map(\.name),
            red: accent.red, green: accent.green, blue: accent.blue
        )
        guard facts != WidgetFacts.read() else { return }
        facts.save()
        WidgetCenter.shared.reloadAllTimelines()
    }
}
