import Foundation
import Observation
import PinionArchive
import PinionBackup
import PinionSigner
import PinionSources
import UIKit

@MainActor @Observable
final class AppModel {
    /// The same one for the app and for Shortcuts.
    static let shared = AppModel()

    let library = Library()
    let certificates = CertificateStore()
    let localCertificate = LocalCertificate()
    let installer = Installer()
    let sources = SourceStore()
    let downloads = Downloads()
    let alerts = UpdateAlerts()
    let mods = ModStore()
    let own = OwnUpdate()
    let queue = InstallQueue()
    let backups = AutomaticBackups()
    let link = DeviceLink()
    let crashes = CrashReports()
    let renewals = Renewals()
    let saved = SavedDataStore()
    let moves = Moves()
    let setup = AccountSetup()
    let accounts = AccountStore()
    @ObservationIgnored let live = LiveProgress()

    /// One at a time, so a file shared from another app can replace whatever is open.
    enum Sheet: Identifiable {
        /// - Parameter installs: Whether to go ahead without waiting for the button, as with an update.
        case signing(LibraryApp, installs: Bool = false)
        case newCertificate
        case newSource
        case sourceLibrary
        case backup(URL)
        case queue
        case link(PinionLink)
        /// Signing installed apps again, with this certificate.
        case resign(UUID?, only: [UUID]? = nil)
        case certificate(UUID)
        case compare(AppUpdate)
        case export([UUID])

        var id: String {
            switch self {
            case .signing(let app, _): "\(app.id)|\(app.details.version)|\(app.added.timeIntervalSince1970)"
            case .newSource: "source"
            case .sourceLibrary: "source library"
            case .backup(let url): url.path
            case .queue: "queue"
            case .link(let link): "\(link)"
            case .resign: "resign"
            case .certificate(let id): "certificate \(id)"
            case .newCertificate: "certificate"
            case .compare(let update): "compare \(update.id) \(update.version.id)"
            case .export: "export"
            }
        }
    }

    enum Page { case sources, library, mods, settings }

    enum SettingsRoute: Hashable {
        case appearance, export, about, notifications, certificates, account, vpn, connection, installing, updates, shortcuts, help
        #if DEBUG
        case places, guide, container, report
        case picture(String)
        #endif
    }

    enum SourceRoute: Hashable {
        case all
        case source(URL)
        case app(URL, String)
        case health
    }

    var page = Page.library
    var sourcePath: [SourceRoute] = []
    var settingsPath: [SettingsRoute] = []
    var modPath: [UUID] = []
    /// Finished downloading while Pinion wasn't open, and waits for it to be.
    private var ready: UUID?
    /// Being downloaded to be installed together, once all of them are here.
    private var wanted: Set<UUID> = []
    /// Pinion is on its way, to be signed again after the rest.
    private(set) var wantsOwn = false
    var sheet: Sheet? {
        didSet {
            guard sheet == nil, !wanted.isEmpty else { return }
            // Once whatever was in the way has gone.
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                startWanted()
            }
        }
    }
    var newCertificate = NewCertificate()
    var problem: String?
    @ObservationIgnored private var hasToldUnreadable = false

    var needsSetup: Bool { certificates.all.isEmpty || !localCertificate.isTrusted && !usesLink(certificates.preferred) }

    init() {
        WiFi.watch()
        downloads.finish = { [weak self] in try await self?.finish($0, $1) }
        downloads.onOver = { [weak self] in
            guard let self else { return }
            startWanted()
            live.update(self)
        }
        downloads.onProgress = { [weak self] in if let self { live.update(self, isProgress: true) } }
        queue.onChange = { [weak self] in if let self { live.update(self) } }
        alerts.onOpen = { [weak self] identifier in
            if identifier == "pairing" { return }
            if identifier.hasPrefix("certificate") || identifier == "test" {
                self?.page = .settings
                self?.settingsPath = [identifier == "test" ? .notifications : .certificates]
                return
            }
            // An update of Pinion itself isn't in the library.
            if identifier == "updates", let self, updates.isEmpty, own.version != nil {
                page = .settings
                settingsPath = [.about]
                return
            }
            guard let self else { return }
            page = .library
            if let ready { showReady(ready) } else if identifier == "ready", wanted.isEmpty, sheet == nil {
                let ids = library.apps.filter(\.awaitsInstall).map(\.id)
                if !ids.isEmpty { installTogether(ids) }
            }
            ready = nil
        }
        // Whatever was being signed when the app last closed.
        let files = FileManager.default
        for name in (try? files.contentsOfDirectory(atPath: files.temporaryDirectory.path)) ?? [] where name.hasPrefix("Signing") || name.hasPrefix("details-") || name.hasPrefix("Mod-") || name.hasPrefix("Backup-") {
            try? files.removeItem(at: files.temporaryDirectory.appendingPathComponent(name))
        }
    }

    // MARK: Updates

    var updates: [AppUpdate] {
        library.apps.compactMap(update(of:)).sorted { $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending }
    }

    func update(of app: LibraryApp) -> AppUpdate? {
        // Copies are updated with the app they're of.
        guard !library.isCopy(app),
            let following = app.following, let feed = sources[following.source]?.feed,
            let version = following.update(in: feed, osVersion: UIDevice.current.systemVersion), version.id != app.skipped,
            let listing = following.find(in: feed)
        else { return nil }
        return AppUpdate(app: app, listing: listing, version: version)
    }

    /// The app in the library that came from this listing.
    func libraryApp(for listing: SourceApp, from source: URL) -> LibraryApp? {
        library.apps.first { !library.isCopy($0) && $0.following?.source == source && $0.following?.bundleID == listing.bundleID && $0.following?.name == listing.name }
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

    /// Gets an IPA that no source lists.
    func download(_ url: URL, name: String, size: Int64?) {
        downloads.start(DownloadRequest(name: name, url: url, size: size, following: Following(file: url, name: name), isLoose: true))
    }

    /// Where a file is listed, if one of the sources has it.
    func listing(of url: URL) -> (app: SourceApp, version: SourceVersion, source: URL)? {
        for source in sources.all {
            for app in source.feed?.apps ?? [] {
                if let version = app.versions.first(where: { $0.downloadURL == url }) { return (app, version, source.url) }
            }
        }
        return nil
    }

    /// Gets updates before anyone asks, once for each version.
    /// - Returns: The apps whose updates are on their way, which don't need telling about until they're here.
    @discardableResult
    func downloadAhead() async -> Set<UUID> {
        let mode = DownloadsAhead.current
        guard mode != .off else { return [] }
        await downloads.restored()
        let updates = updates
        let tried = Set(UserDefaults.standard.stringArray(forKey: DownloadsAhead.triedKey) ?? [])
        var now: Set<String> = []
        for update in updates {
            let key = "\(update.id)|\(update.version.id)"
            if tried.contains(key) { now.insert(key) }
            guard !tried.contains(key), update.app.lastInstall != nil, let source = update.app.following?.source,
                  downloads.item(replacing: update.id) == nil, DownloadsAhead.hasRoom(for: update.version.size) else { continue }
            now.insert(key)
            await downloads.start(DownloadRequest(
                name: update.listing.name, iconURL: update.listing.iconURL, url: update.version.downloadURL, size: update.version.size,
                following: Following(update.listing, update.version, from: source), isAhead: true, needsWiFi: mode == .wiFi, replaces: update.id
            ))?.value
        }
        UserDefaults.standard.set(Array(now), forKey: DownloadsAhead.triedKey)
        return Set(updates.map(\.id).filter { id in downloads.items.contains { $0.isActive && $0.request.isAhead == true && $0.request.replaces == id } })
    }

    func update(_ update: AppUpdate) {
        guard let source = update.app.following?.source else { return }
        if let item = downloads.item(replacing: update.id) {
            // Someone who asks for it now doesn't want to wait for Wi-Fi.
            if item.isWaiting { downloads.stop(item.id) } else if item.isActive { return }
        }
        download(update.listing, update.version, from: source, replacing: update.id)
    }

    // MARK: Several at once

    /// Downloads them all, and then installs them one after the other.
    func updateAll(_ updates: [AppUpdate]) {
        wanted.formUnion(updates.map(\.id))
        updates.forEach(update)
        startWanted()
    }

    private func startWanted() {
        if wantsOwn, ownDownload?.isActive != true { wantsOwn = false }
        guard !wanted.isEmpty, !wanted.contains(where: { downloads.item(replacing: $0)?.isActive == true }) else { return }
        let ids = library.apps.filter { wanted.contains($0.id) && ($0.awaitsInstall || $0.lastInstall == nil) }.map(\.id)
        guard !ids.isEmpty else { return wanted = [] }
        // It carries on when Pinion is opened again.
        guard UIApplication.shared.applicationState == .active else {
            let names = ids.compactMap { library[$0]?.name }
            Task { await alerts.tellReady(names) }
            return
        }
        // Not on top of something that's being done.
        guard sheet == nil || sheet?.id == Sheet.queue.id else { return }
        wanted = []
        installTogether(ids)
    }

    /// What's been downloaded and waits for Pinion to be opened.
    var readyCount: Int { (ready == nil ? 0 : 1) + library.apps.count { wanted.contains($0.id) && ($0.awaitsInstall || $0.lastInstall == nil) } }

    func duplicate(_ id: UUID) {
        do { sheet = .signing(try library.duplicate(id)) } catch { problem = error.said }
    }

    /// Whether installing it goes through the connection that a Mac uses.
    func needsWiFi(_ id: UUID) -> Bool { library[id].map { usesLink(certificates[$0.certificateID] ?? certificates.preferred) } == true || moves.wanted[id] != nil }

    func installTogether(_ ids: [UUID]) {
        // Installing Pinion closes it, so that goes last.
        let ordered = ids.filter { $0 != ownApp?.id } + ids.filter { $0 == ownApp?.id }
        Task {
            // They stay in the library as ready to install if it has to wait.
            if ids.contains(where: needsWiFi), await !WiFi.confirm() { return }
            queue.start(ordered, with: self)
            sheet = .queue
        }
    }

    /// iOS only replaces Pinion with one from the same team, so that's the certificate to update it with.
    private func ownCertificate(or wished: UUID?) -> UUID? {
        guard let team = OwnSignature.profile?.teamID, certificates[wished ?? certificates.preferred?.id]?.profile.teamID != team else { return wished }
        return certificates.all.first { $0.profile.teamID == team && $0.reach > .now && !certificates.revoked.contains($0.id) }?.id ?? wished
    }

    /// Signed like this, it wouldn't take this one's place. It would know nothing of what's in here.
    func isOtherPinion(_ app: LibraryApp, with certificate: SavedCertificate?) -> Bool {
        guard isOwn(app), let team = OwnSignature.profile?.teamID, let certificate else { return false }
        return certificate.profile.teamID != team
    }

    /// Pinion can sign itself again from its own source, if it isn't in the library already.
    var canReinstallOwn: Bool { ownApp?.isPinion != true && own.replacement != nil }

    func resign(_ ids: [UUID], with certificate: SavedCertificate, own includesOwn: Bool) {
        // One that isn't known to be from Pinion's source is downloaded again.
        let old = ownApp?.id, ids = includesOwn ? ids.filter { $0 != old } : ids
        certificates.prefer(certificate)
        for id in ids { library.update(id) { $0.certificateID = certificate.id } }
        if includesOwn, let listing = own.listing, let version = own.replacement {
            wantsOwn = true
            download(listing, version, from: OwnUpdate.address.url, replacing: old)
        }
        installTogether(ids)
    }

    func checks(_ app: LibraryApp, options: SigningOptions, with certificate: SavedCertificate?) -> [SigningCheck] {
        let fixes = app.fixesFilePicker ?? needsFilePickerFix(app, options: options, with: certificate)
        let bundleID = options.bundleID(for: app.details.bundleID)
        return SigningCheck.run(
            // An account gets the right one when it's needed, so the ones that are here don't say much.
            app.details, with: certificate.flatMap { accounts.owns($0) ? nil : $0.profile(for: bundleID) }, options: options, expires: certificate?.expires(for: bundleID),
            osVersion: UIDevice.current.systemVersion, isPad: UIDevice.current.userInterfaceIdiom == .pad
        ).filter { $0.kind != .otherBundleID || !fixes } + loginChecks(app, options: options) + sizeChecks(app, options: options, with: certificate)
    }

    /// iOS gets apps as a file that can't be bigger than this, unless it goes straight to the iPhone.
    private func sizeChecks(_ app: LibraryApp, options: SigningOptions, with certificate: SavedCertificate?) -> [SigningCheck] {
        guard certificate != nil, !usesLink(certificate), !options.removesExtensions, options.leavesOut?.isEmpty != false, let size = app.details.unpackedSize, size > 0xFFFF_FFFF else { return [] }
        return [.init(kind: .tooBig, stopsSigning: true, message: "Apps over 4 GB aren't supported yet.")]
    }

    private func loginChecks(_ app: LibraryApp, options: SigningOptions) -> [SigningCheck] {
        let (shared, kept) = library.sharers(of: app)
        var result: [SigningCheck] = []
        if !kept.isEmpty { result.append(.init(kind: .otherLogins, message: String(localized: "This app asks for the saved logins of \(kept.formatted(.list(type: .and))). Pinion doesn’t allow that. Only go on if you trust where it’s from."))) }
        if !shared.isEmpty, options.sharesLogins != true { result.append(.init(kind: .sharedLogins, message: String(localized: "This app asks for logins that it would share with \(shared.formatted(.list(type: .and))). It doesn’t get them unless you turn on Shared Logins under More Options."))) }
        return result
    }

    /// Everything that signing an app takes, or why it can't be signed.
    typealias Ready = (app: LibraryApp, options: SigningOptions, certificate: SavedCertificate, icon: CustomIcon?, mods: [Mod])
    func prepare(_ id: UUID) async throws -> Ready {
        // Or it wouldn't be known what to keep it away from.
        await library.readGroups()
        await library.readSize(id)
        guard let app = library[id] else { throw SigningError(String(localized: "The app was removed from the library.")) }
        // Before Apple is asked for anything, and before the app that's there now makes way for it.
        if let size = app.asksForSize { throw SigningError(tooLarge(size)) }
        try UnpackSize.checkSpace(for: app.details.unpackedSize ?? 0, in: FileManager.default.temporaryDirectory)
        guard var certificate = certificates[app.certificateID] ?? certificates.preferred else { throw SigningError(String(localized: "Add a certificate in Settings first.")) }
        if let problem = checks(app, options: app.options, with: certificate).first(where: \.stopsSigning) { throw SigningError(translated(problem.message)) }
        var icon: CustomIcon?
        if app.iconChosen != nil, let image = UIImage(contentsOfFile: library.chosenIcon(for: id).path) { icon = CustomIcon { image.icon($0) } }
        let options = used(app.options, with: certificate)
        // The signer looks at this as well, but by then Apple would have been asked for a profile.
        try AppSigner.check(options.bundleID(for: app.details.bundleID), keeping: app.keptFrom)
        if accounts.owns(certificate) {
            let ipa = library.ipa(for: id)
            var needs = try await Task.detached(priority: .userInitiated) { try BundleNeeds.all(in: ipa, options: options) }.value
            if certificate.isFree, AccountStore.sharesID { needs = BundleNeeds.shared(needs) }
            certificate = try await accounts.prepare(needs, link: link, certificates: certificates).limited(to: Set(needs.map(\.id)))
        }
        return (app, options, certificate, icon, try modsToSign(app, with: certificate))
    }

    func tooLarge(_ size: Int) -> String { String(localized: "This unpacks to \(UnpackSize.text(size)), which is a lot. Open it in the library to go on.") }

    /// Signs an app the way it's set up, and asks iOS to install it.
    func install(_ id: UUID) async throws {
        guard let wanted = library[id], !installer.isBusy else { return }
        let chosen = certificates[wanted.certificateID] ?? certificates.preferred
        let isDirect = usesLink(chosen)
        if isDirect, link.pairing == nil { throw SigningError(String(localized: "Pair this iPhone in Settings › Apple Account first.")) }
        guard isDirect || localCertificate.isTrusted && localCertificate.authority != nil else { throw SigningError(String(localized: "Allow Local Installs in Settings first.")) }
        // Both would ask Apple for things at once.
        while renewals.isBusy || moves.isBusy { try? await Task.sleep(for: .milliseconds(200)) }
        guard !installer.isBusy else { return }
        installer.prepare(wanted)
        // Only if it's still true, as the certificate can have been changed since.
        let move = moves.wanted[id].flatMap { startsOver(wanted, with: chosen) == $0.from ? $0 : nil }
        let ready: Ready
        do {
            if let move { try await beginMove(id, move) }
            ready = try await prepare(id)
            // iOS doesn't replace an app from one team with one from another.
            if let move, ready.options.bundleID(for: wanted.details.bundleID) == move.from {
                try await link.remove(move.from)
                library.update(id) { $0.lastInstall = nil }
            }
        } catch {
            if installer.step(for: id) == .preparing { installer.finish() }
            throw error
        }
        // Someone may have stopped it while Apple was thinking.
        guard installer.step(for: id) == .preparing else { return }
        await installer.install(
            ready.app, options: ready.options, ipa: library.ipa(for: id), icon: ready.icon, mods: ready.mods, with: ready.certificate, authority: localCertificate.authority, link: isDirect ? link : nil, library: library,
            // Before anyone can open it, or it would start from nothing. Not into one that was there all along, which has newer data.
            afterwards: !isDirect || saved.all[id] == nil ? nil : move.map { move in { [weak self] in try await self?.finishMove(id, move) ?? "" } }
                ?? (wanted.lastInstall == nil ? { [weak self] in try await self?.putBack(id) ?? "" } : nil)
        )
        let new = ready.options.bundleID(for: wanted.details.bundleID)
        // What was kept from before goes back in as well, if there's a way to do it.
        let kept = wanted.lastInstall == nil && saved.all[id] != nil && link.status == .ready ? Moves.Move(from: new, removesOld: false) : nil
        if !isDirect, let move = move ?? kept, installer.step(for: id)?.isFinished == false { followMove(id, move, as: new) }
        if isDirect { await remind() }
    }

    /// The app in the library that Pinion updates itself with, if it's done so before.
    private var ownApp: LibraryApp? { library.apps.first { OwnUpdate.isOwn($0.following?.source) && !library.isCopy($0) } }
    var ownDownload: Downloads.Item? { own.listing.flatMap { downloads.item(for: $0, from: OwnUpdate.address.url) } }

    /// Also back to an older one, after trying betas.
    func updateOwn() {
        guard let listing = own.listing, let version = own.version ?? own.older, ownDownload?.isActive != true else { return }
        // An older one may not understand all of it.
        if own.version == nil { SavedLists.take() }
        download(listing, version, from: OwnUpdate.address.url, replacing: ownApp?.id)
    }

    /// Gets an app that a backup knows about, or nil if no source has it.
    func listing(for recipe: Recipe) -> SourceApp? {
        recipe.following.flatMap { following in sources[following.source]?.feed.flatMap { following.find(in: $0) } }
    }

    private func finish(_ request: DownloadRequest, _ file: URL) async throws {
        var id = request.replaces
        let wasPinion = id.flatMap { library[$0] }?.isPinion == true
        if let id, library[id] != nil {
            try await library.replace(id, with: file)
        } else {
            let had = library.waiting.count
            let new = try await library.add(file, isDownload: true).id
            if !OwnUpdate.isOwn(request.following.source), library.waiting.count == had { setUp(new) }
            id = new
        }
        guard let id, let app = library[id] else { return }
        if request.isLoose == true {
            if UIApplication.shared.applicationState == .active { showReady(id) } else {
                ready = id
                await alerts.tellReady([app.name])
            }
            return
        }
        let isOwn = OwnUpdate.isOwn(request.following.source)
        library.update(id) {
            $0.following = request.following
            $0.skipped = request.skips
            // It has to take this app's place, whatever this one was signed as.
            if isOwn {
                // Mods can only have come from someone who chose them for Pinion, and not for something that said it was.
                if !wasPinion { $0.mods = nil }
                $0.isPinion = true
                ($0.options.ppqSuffix, $0.options.bundleID) = (nil, Bundle.main.bundleIdentifier)
                $0.certificateID = ownCertificate(or: $0.certificateID)
            }
        }
        for copy in library.copies(of: id) {
            do { try await library.replace(copy.id, with: library.ipa(for: id)) } catch { continue }
            library.update(copy.id) { ($0.following, $0.skipped) = (request.following, request.skips) }
            if copy.lastInstall != nil, request.isAhead != true { wanted.formUnion([id, copy.id]) }
        }
        // These are dealt with together.
        if wanted.contains(id) { return }
        if request.isAhead == true {
            guard UIApplication.shared.applicationState != .active, UpdateAlerts.isEnabled, app.isMuted != true else { return }
            await tellWaiting()
            return
        }
        if isOwn, wantsOwn {
            wantsOwn = false
            library.update(id) { $0.certificateID = ownCertificate(or: certificates.preferred?.id) }
            wanted.insert(id)
            return
        }
        if UIApplication.shared.applicationState == .active {
            showReady(id)
        } else {
            ready = id
            await alerts.tellReady([request.name])
        }
    }

    /// Opens the signing sheet, unless that would get in the way of something. The library shows it as ready in any case.
    private func showReady(_ id: UUID) {
        let others = downloads.items.contains { $0.isActive && $0.state != .adding }
        guard sheet == nil, !installer.isBusy, !others, let app = library[id] else { return }
        // Something that was installed before has been set up, so all that's left is to do it again.
        sheet = .signing(app, installs: !app.needsLook && !isOtherPinion(app, with: certificates[app.certificateID] ?? certificates.preferred) && (app.lastInstall != nil || app.id == ownApp?.id))
    }

    /// Says so once if what was saved couldn't be read, which can happen after going back to an older version.
    private func tellUnreadable() {
        guard !hasToldUnreadable else { return }
        hasToldUnreadable = true
        let outcomes = library.outcomes + [mods.outcome, saved.outcome]
        if outcomes.contains(.broken(isRecovered: false)) {
            problem = String(localized: "This version of Pinion can’t read some of what was saved, such as your library or mods. Nothing was deleted. Update Pinion to the version you had, or import a backup.")
        } else if outcomes.contains(.broken(isRecovered: true)) {
            problem = String(localized: "This version of Pinion can’t read some of what was saved, so it went back to an earlier copy. Your latest changes may be missing.")
        }
    }

    func becameActive() async {
        takeShared()
        Keychain.gather()
        certificates.loadIfMissing()
        accounts.load()
        link.load()
        localCertificate.check()
        tellInterrupted()
        tellUnreadable()
        // In time for the VPN, if it's turned on together with Pinion. It doesn't matter here if it isn't.
        if needsLink, !installer.isBusy {
            Task {
                await link.check()
                await renewIfDue()
            }
        }
        if let ready { showReady(ready) }
        ready = nil
        startWanted()
        live.update(self)
        await alerts.check()
        await remind()
        await sources.refreshIfOld()
        await own.checkIfOld()
        await alerts.tell(updates, own: own.version, isSeen: true)
        await downloadAhead()
        await checkMods(ifOld: true)
        tellWidget()
        await alerts.tellRevoked(await certificates.checkWithApple())
        await backups.runIfDue(self)
    }

    /// Pinion closed in the middle of an install. That's how it should be if it was installing itself, and otherwise worth saying.
    private func tellInterrupted() {
        guard let last = installer.takeInterrupted() else { return }
        var record = last.record
        if record.bundleID == Bundle.main.bundleIdentifier, let install = last.install, record.version == OwnUpdate.currentVersion {
            installer.history.add(record)
            library.update(last.appID) { $0.lastInstall = install }
            return
        }
        record.problem = String(localized: "Pinion closed before it was finished.")
        installer.history.add(record)
        problem = String(localized: "Pinion closed before \(record.name) was installed. Settings › Help › Last Install says how far it got, and why, once iOS has told Pinion.")
    }

    /// Something from the share sheet, if iOS didn't open Pinion with it.
    private func takeShared() {
        guard sheet == nil, !queue.isRunning, let link = Handoff.take()?.link else { return }
        open(link)
    }

    /// Follows a source to its new address, along with the apps that came from it.
    func moveSource(_ old: URL, to address: SourceAddress) async {
        do {
            let feed = try await SourceStore.fetch(address)
            sources.replace(old, with: address.url, feed)
            library.follow(old, to: address, in: feed)
        } catch {
            problem = error.said
        }
    }

    func refresh() async {
        await sources.refresh()
        await own.check()
        await alerts.tell(updates, own: own.version, isSeen: true)
        await downloadAhead()
        await checkMods()
        tellWidget()
    }

    func checkInBackground() async {
        alerts.schedule()
        let check = alerts.begin()
        // Together, as iOS only gives about half a minute, and one slow server could use all of it.
        async let apps: Void = sources.refresh()
        async let pinion: Void = own.check()
        async let revoked = certificates.checkWithApple()
        _ = await (apps, pinion)
        tellWidget()
        // Only if the VPN has been left on. Before the rest, as it matters more if time runs out.
        await renewIfDue(within: 3)
        let coming = await downloadAhead()
        let isTold = await alerts.tell(updates.filter { !coming.contains($0.id) }, own: own.version, isSeen: UIApplication.shared.applicationState == .active)
        await alerts.tellRevoked(await revoked)
        await checkMods()
        tellWidget()
        await backups.runIfDue(self)

        let failed = sources.all.count { $0.problem != nil }
        let found = isTold ? "Found an update and told you" : !coming.isEmpty ? "Downloading updates ahead" : updates.isEmpty && own.version == nil ? "Nothing new" : "Nothing you haven’t been told"
        alerts.end(check, failed == 0 ? found : "Some sources didn’t answer")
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
                markChanged(withMod: mod.id)
                page = .mods
                modPath = [mod.id]
            } catch {
                problem = error.said
            }
        }
    }

    /// iOS keeps chosen files from an app if its profile names a different one.
    func needsFilePickerFix(_ app: LibraryApp, options: SigningOptions, with certificate: SavedCertificate?) -> Bool {
        let bundleID = options.bundleID(for: app.details.bundleID)
        if let certificate, accounts.owns(certificate) { return false }
        guard let only = certificate?.profile(for: bundleID).onlyBundleID else { return false }
        return only != bundleID
    }

    /// Gives a new app the usual options, and a bundle ID that Apple doesn't know if it should have one.
    private func setUp(_ id: UUID) {
        guard let app = library[id], !isOwn(app),
              // Nothing that has been set up or installed before, as it could end up beside itself.
              app.lastInstall == nil, app.options == SigningOptions(),
              !library.apps.contains(where: { $0.id != id && $0.details.bundleID == app.details.bundleID })
        else { return }
        var options = withDefaults(app)
        let profile = certificates.preferred?.profile
        let isWanted = switch SigningDefaults.protection {
        case .off: false
        case .ifChecked: profile?.checksPPQ == true && profile?.onlyBundleID == nil
        case .always: true
        }
        if isWanted { options.ppqSuffix = SigningOptions.newSuffix() }
        library.update(id) { $0.options = options }
    }

    /// Pinion has to keep the bundle ID it has, or it couldn't update itself.
    func isOwn(_ app: LibraryApp) -> Bool { OwnUpdate.isOwn(app.following?.source) || app.details.bundleID == "io.github.cisxxc.pinion" }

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
        // It would take the place of what's being installed.
        guard !queue.isRunning else { return }
        if let scheme = url.scheme?.lowercased(), PinionLink.schemes.contains(scheme) {
            if url.host()?.lowercased() == "share" { Handoff.clear() }
            switch PinionLink(url) {
            case .certificate(let p12, let profile, let password):
                // It's only added once someone taps Add.
                do {
                    let name = try ProvisioningProfile(data: profile).name
                    newCertificate = NewCertificate(p12: p12, p12Name: String(localized: "From a link"), profile: profile, profileName: name, password: password)
                    sheet = .newCertificate
                } catch {
                    problem = error.said
                }
                return
            case .wantsCertificate:
                problem = String(localized: "Another app or website asked for your certificate and its password. Pinion never gives those out.")
                return
            case let link?:
                sheet = .link(link)
                return
            case nil: break
            }
            if url.host() == "renew" { renewFromLink() } else if url.host() == "account" { (page, settingsPath) = (.settings, [.account]) } else if url.host() == "open" { page = .library } else {
                problem = String(localized: "Pinion doesn’t understand this link.")
            }
            return
        }
        switch url.pathExtension.lowercased() {
        case "ipa", "tipa":
            Task {
                do {
                    let had = library.waiting.count
                    let app = try await library.add(url)
                    if library.waiting.count == had { setUp(app.id) }
                    sheet = .signing(library[app.id] ?? app)
                } catch { problem = error.said }
            }
        case "p12", "pfx", "mobileprovision":
            do {
                // A profile for a certificate that's here already belongs with that one.
                if url.pathExtension.lowercased() == "mobileprovision", newCertificate.p12 == nil {
                    var one = NewCertificate()
                    try one.take(url)
                    if let data = one.profile, let profile = try? ProvisioningProfile(data: data), let mine = certificates.all.first(where: { $0.matches(profile) }) {
                        try certificates.add(profile: data, to: mine.id)
                        sheet = .certificate(mine.id)
                        return
                    }
                }
                try newCertificate.take(url)
                sheet = .newCertificate
            } catch {
                problem = error.said
            }
        case "dylib", "deb", "zip": addMod(url)
        case "pinion":
            do {
                let isScoped = url.startAccessingSecurityScopedResource()
                defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Backup-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let copy = folder.appendingPathComponent(url.lastPathComponent)
                try FileManager.default.copyItem(at: url, to: copy)
                sheet = .backup(copy)
            } catch {
                problem = error.said
            }
        default:
            problem = String(localized: "\(url.lastPathComponent) isn’t a file Pinion can use. Choose an .ipa, .p12, .mobileprovision, .dylib, .deb, .zip or .pinion file.")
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
            throw SigningError(String(localized: "\(url.lastPathComponent) isn’t a .p12 or .mobileprovision file."))
        }
    }
}
