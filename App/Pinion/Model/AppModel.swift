import Foundation
import Observation
import PinionSigner
import PinionSources
import UIKit

@MainActor @Observable
final class AppModel {
    let library = Library()
    let certificates = CertificateStore()
    let localCertificate = LocalCertificate()
    let installer = Installer()
    let sources = SourceStore()
    let downloads = Downloads()
    let alerts = UpdateAlerts()
    let mods = ModStore()

    /// One at a time, so a file shared from another app can replace whatever is open.
    enum Sheet: Identifiable {
        /// - Parameter installs: Whether to go ahead without waiting for the button, as with an update.
        case signing(LibraryApp, installs: Bool = false)
        case newCertificate
        case newSource

        var id: String {
            switch self {
            case .signing(let app, _): "\(app.id)|\(app.details.version)"
            case .newSource: "source"
            case .newCertificate: "certificate"
            }
        }
    }

    enum Page { case sources, library, mods, settings }

    enum SettingsRoute { case appearance }

    enum SourceRoute: Hashable {
        case all
        case source(URL)
        case app(URL, String)
    }


    var page = Page.library
    var sourcePath: [SourceRoute] = []
    var settingsPath: [SettingsRoute] = []
    var modPath: [UUID] = []
    /// Finished downloading while Pinion wasn't open, and waits for it to be.
    private var ready: UUID?
    var sheet: Sheet?
    var newCertificate = NewCertificate()
    var problem: String?

    var needsSetup: Bool { certificates.all.isEmpty || !localCertificate.isTrusted }

    init() {
        downloads.finish = { [weak self] in try await self?.finish($0, $1) }
        alerts.onOpen = { [weak self] in
            self?.page = .library
            if let self, let ready { showReady(ready) }
            self?.ready = nil
        }
        // Whatever was being signed when the app last closed.
        let files = FileManager.default
        for name in (try? files.contentsOfDirectory(atPath: files.temporaryDirectory.path)) ?? [] where name.hasPrefix("Signing") || name.hasPrefix("details-") || name.hasPrefix("Mod-") {
            try? files.removeItem(at: files.temporaryDirectory.appendingPathComponent(name))
        }
    }

    // MARK: Updates

    var updates: [AppUpdate] {
        let os = UIDevice.current.systemVersion
        return library.apps.compactMap { app in
            guard
                let following = app.following, let feed = sources[following.source]?.feed,
                let version = following.update(in: feed, osVersion: os), version.id != app.skipped,
                let listing = following.find(in: feed)
            else { return nil }
            return AppUpdate(app: app, listing: listing, version: version)
        }.sorted { $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending }
    }

    /// The app in the library that came from this listing.
    func libraryApp(for listing: SourceApp, from source: URL) -> LibraryApp? {
        library.apps.first { $0.following?.source == source && $0.following?.bundleID == listing.bundleID && $0.following?.name == listing.name }
    }

    func download(_ listing: SourceApp, _ version: SourceVersion, from source: URL, replacing: UUID? = nil) {
        let latest = listing.latest(for: UIDevice.current.systemVersion)
        downloads.start(DownloadRequest(
            name: listing.name, iconURL: listing.iconURL, url: version.downloadURL, size: version.size,
            following: Following(listing, version, from: source),
            replaces: replacing ?? libraryApp(for: listing, from: source)?.id,
            skips: latest.flatMap { $0.id == version.id ? nil : $0.id }
        ))
    }

    func update(_ update: AppUpdate) {
        guard let source = update.app.following?.source, downloads.item(replacing: update.id)?.isActive != true else { return }
        download(update.listing, update.version, from: source, replacing: update.id)
    }

    private func finish(_ request: DownloadRequest, _ file: URL) async throws {
        var id = request.replaces
        if let id, library[id] != nil {
            try await library.replace(id, with: file)
        } else {
            id = try await library.add(file, isDownload: true).id
        }
        guard let id else { return }
        library.update(id) {
            $0.following = request.following
            $0.skipped = request.skips
        }
        if UIApplication.shared.applicationState == .active {
            showReady(id)
        } else {
            ready = id
            await alerts.tellReady(request.name)
        }
    }

    /// Opens the signing sheet, unless that would get in the way of something. The library shows it as ready in any case.
    private func showReady(_ id: UUID) {
        let others = downloads.items.contains { $0.isActive && $0.state != .adding }
        guard sheet == nil, !installer.isBusy, !others, let app = library[id] else { return }
        // Something that was installed before has been set up, so all that's left is to do it again.
        sheet = .signing(app, installs: app.lastInstall != nil)
    }

    func becameActive() async {
        localCertificate.check()
        if let ready { showReady(ready) }
        ready = nil
        await alerts.check()
        await sources.refreshIfOld()
        await alerts.tell(updates, isSeen: true)
    }

    func refresh() async {
        await sources.refresh()
        await alerts.tell(updates, isSeen: true)
    }

    func checkInBackground() async {
        alerts.schedule()
        await sources.refresh()
        await alerts.tell(updates, isSeen: UIApplication.shared.applicationState == .active)
    }

    // MARK: Mods

    func mods(of app: LibraryApp) -> [SavedMod] { (app.mods ?? []).compactMap { mods[$0] } }

    func use(_ mod: UUID, in app: UUID, _ isUsed: Bool) {
        library.update(app) {
            var chosen = $0.mods ?? []
            chosen.removeAll { $0 == mod }
            if isUsed { chosen.append(mod) }
            $0.mods = chosen.isEmpty ? nil : chosen
            // What's installed isn't what's here any more.
            $0.added = .now
        }
    }

    func removeMod(_ id: UUID) {
        for app in library.apps where app.mods?.contains(id) == true { use(id, in: app.id, false) }
        modPath.removeAll { $0 == id }
        mods.remove(id)
    }

    func addMod(_ url: URL, replacing: UUID? = nil) {
        Task {
            do {
                let mod = try await mods.add(url, replacing: replacing)
                for app in library.apps where app.mods?.contains(mod.id) == true { library.update(app.id) { $0.added = .now } }
                page = .mods
                modPath = [mod.id]
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    /// iOS keeps chosen files from an app if its profile names a different one.
    func needsFilePickerFix(_ app: LibraryApp, options: SigningOptions, with certificate: SavedCertificate?) -> Bool {
        guard let only = certificate?.profile.onlyBundleID else { return false }
        return only != options.bundleID ?? app.details.bundleID
    }

    /// Everything to put into an app when it's signed.
    func modsToSign(_ app: LibraryApp, with certificate: SavedCertificate) throws -> [Mod] {
        let fixes = app.fixesFilePicker ?? needsFilePickerFix(app, options: app.options, with: certificate)
        return try (fixes ? [.filePickerFix()] : []) + mods(of: app).map(mods.mod)
    }

    // MARK: Files

    func addCertificate() {
        newCertificate = NewCertificate()
        sheet = .newCertificate
    }

    /// Takes any file Pinion understands, from the file picker or another app.
    func open(_ url: URL) {
        switch url.pathExtension.lowercased() {
        case "ipa":
            Task {
                do { sheet = .signing(try await library.add(url)) } catch { problem = error.localizedDescription }
            }
        case "p12", "pfx", "mobileprovision":
            do {
                try newCertificate.take(url)
                sheet = .newCertificate
            } catch {
                problem = error.localizedDescription
            }
        case "dylib", "deb", "zip": addMod(url)
        default:
            problem = "\(url.lastPathComponent) isn't a file Pinion can use. Choose an .ipa, .p12, .mobileprovision, .dylib, .deb or .zip file."
        }
    }
}

/// The pieces of a certificate, as they're being put together.
struct NewCertificate {
    var p12: Data?
    var p12Name: String?
    var profile: Data?
    var profileName: String?
    var password = ""

    mutating func take(_ url: URL) throws {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        switch url.pathExtension.lowercased() {
        case "p12", "pfx":
            p12 = try Data(contentsOf: url)
            p12Name = url.lastPathComponent
        case "mobileprovision":
            let data = try Data(contentsOf: url)
            profileName = try ProvisioningProfile(data: data).name
            profile = data
        default:
            throw SigningError("\(url.lastPathComponent) isn't a .p12 or .mobileprovision file.")
        }
    }
}
