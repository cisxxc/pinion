import Foundation
import Observation
import PinionCore
import PinionSigner
import UIKit

/// An Apple Account that Pinion gets certificates and profiles from. The password isn't kept.
@MainActor @Observable
final class AccountStore {
    struct Session: Codable, Sendable {
        var token: String
        var duration: UInt64
        var expiry: UInt64
        var adsid: String
    }

    struct Team: Codable, Sendable, Identifiable, Hashable {
        var id: String
        var name: String
        var isFree: Bool
    }

    struct Account: Codable, Sendable {
        var email: String
        var session: Session
        var teams: [Team]
        var teamID: String
        /// How many app IDs can still be made this week, and out of how many. Missing if there's no limit.
        var idsLeft: Int?
        var idsMax: Int?
        /// The ones it has, as of the last time that Apple said so.
        var ids: [AppID]?

        var team: Team? { teams.first { $0.id == teamID } }
        var isFree: Bool { team?.isFree ?? true }
    }

    /// Something that Apple knows an app by. They go away after a week with a free account.
    struct AppID: Codable, Sendable, Identifiable {
        var id: String
        var name: String
        var ends: TimeInterval?

        var date: Date? { ends.map(Date.init(timeIntervalSince1970:)) }
    }

    static let sharesKey = "oneAppID"
    /// Extensions use the ID of the app that they're in.
    static var sharesID: Bool { UserDefaults.standard.object(forKey: sharesKey) as? Bool ?? true }

    /// What Apple wants to know before it lets someone in.
    struct Question: Decodable, Sendable {
        struct Number: Decodable, Sendable, Identifiable {
            var id: Int
            var number: String
        }
        var problem: String?
        var isSMS: Bool
        var numbers: [Number]
    }

    private struct Reply: Encodable {
        var code: String?
        var sms: Int?
        var devices: Bool?
        var again: Bool?
    }

    /// Holds up the sign-in until there's an answer.
    private final class Waiting: @unchecked Sendable {
        private let semaphore = DispatchSemaphore(value: 0)
        private var text: String?

        func wait() -> String? {
            semaphore.wait()
            return text
        }

        /// Only ever called once, before the other side reads it.
        func answer(_ text: String?) {
            self.text = text
            semaphore.signal()
        }
    }

    private(set) var account: Account?
    private(set) var isBusy = false
    private(set) var question: Question?
    @ObservationIgnored private var waiting: Waiting?
    @ObservationIgnored private var hasGivenUp = false

    static let serverKey = "signInServer"
    /// Somewhere else to get what Apple expects of a Mac that signs in.
    private var server: String? {
        UserDefaults.standard.string(forKey: Self.serverKey).flatMap { $0.hasPrefix("https://") ? $0.trimmingCharacters(in: .init(charactersIn: "/ ")) : nil }
    }

    init() { load() }

    func load() {
        guard account == nil else { return }
        account = Keychain.general.read("account").flatMap { try? JSONDecoder().decode(Account.self, from: $0) }
    }

    private func save(_ new: Account?) throws {
        if let new { try Keychain.general.write(JSONEncoder().encode(new), "account") } else { Keychain.general.delete("account") }
        account = new
    }

    /// Who Pinion pretends to be, and the private key. It stays after signing out, or Apple would see a new Mac each time.
    private var state: [String: String] {
        get { Keychain.general.read("accountState").flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:] }
        set { try? Keychain.general.write(JSONEncoder().encode(newValue), "accountState") }
    }

    // MARK: Signing in

    private struct SignInRequest: Encodable {
        var email: String
        var password: String
        var state: [String: String]
        var server: String?
    }

    private struct SignedIn: Decodable, Sendable {
        var session: Session
        var state: [String: String]
        var teams: [Team]
    }

    func signIn(_ email: String, _ password: String) async throws {
        guard !isBusy else { return }
        (isBusy, hasGivenUp) = (true, false)
        defer { (isBusy, question, waiting) = (false, nil, nil) }
        let request = SignInRequest(email: email, password: password, state: state, server: server)
        let result: SignedIn = try await Core.run(request, hear: { [weak self] data in
            guard let question = try? JSONDecoder().decode(Question.self, from: data) else { return nil }
            let waiting = Waiting()
            Task { @MainActor in
                guard let self, !self.hasGivenUp else { return waiting.answer(nil) }
                (self.waiting, self.question) = (waiting, question)
            }
            return waiting.wait()
        }) { pinion_sign_in($0, Core.ask, $1) }
        state = result.state
        // The same team as before, or else a free one, as that's who this is for.
        let team = result.teams.first { $0.id == account?.teamID } ?? result.teams.first(where: \.isFree) ?? result.teams[0]
        try save(Account(email: email.trimmingCharacters(in: .whitespaces).lowercased(), session: result.session, teams: result.teams, teamID: team.id))
    }

    func send(code: String) { reply(Reply(code: code)) }
    func sendText(to number: Int) { reply(Reply(sms: number)) }
    func askDevices() { reply(Reply(devices: true)) }
    func sendAgain() { reply(Reply(again: true)) }
    /// Whatever Apple still asks after this goes unanswered, which ends it.
    func giveUp() {
        hasGivenUp = true
        answer(nil)
    }

    private func reply(_ reply: Reply) { answer((try? JSONEncoder().encode(reply)).map { String(decoding: $0, as: UTF8.self) }) }

    private func answer(_ text: String?) {
        let waiting = self.waiting
        (self.waiting, question) = (nil, nil)
        waiting?.answer(text)
    }

    func signOut() { try? save(nil) }

    func use(_ team: Team) {
        guard var new = account else { return }
        (new.teamID, new.idsLeft, new.idsMax, new.ids) = (team.id, nil, nil, nil)
        try? save(new)
    }

    // MARK: Certificates

    private struct PrepareRequest: Encodable {
        struct Bundle: Encodable {
            var id: String
            var name: String
            var permissions: [String]
        }
        var email: String
        var session: Session
        var state: [String: String]
        var server: String?
        var team: String
        var udid: String
        var deviceName: String
        var bundles: [Bundle]
        var replacesCertificate: Bool
    }

    private struct AppIDs: Decodable, Sendable {
        var left: Int?
        var max: Int?
        var known: [AppID]
    }

    private struct ListRequest: Encodable {
        var session: Session
        var state: [String: String]
        var server: String?
        var team: String
    }

    /// Asks Apple which app IDs there are.
    func listIDs() async throws {
        guard let account else { return }
        let request = ListRequest(session: account.session, state: state, server: server, team: account.teamID)
        note(try await Core.run(request) { request, _ in pinion_app_ids(request) }, for: account)
    }

    private func note(_ ids: AppIDs, for old: Account) {
        guard var new = account, new.email == old.email, new.teamID == old.teamID else { return }
        (new.idsLeft, new.idsMax, new.ids) = (ids.left, ids.max, ids.known)
        try? save(new)
    }

    private struct Prepared: Decodable, Sendable {
        var p12: Data
        var password: String
        var profiles: [Data]
        var appIDs: AppIDs
        var without: [String]
        var problems: [String]
        var state: [String: String]
    }

    /// Gets a certificate, and a new profile for each of these. They last a week with a free account, starting now.
    func prepare(_ needs: [BundleNeeds], link: DeviceLink, certificates: CertificateStore, replacesCertificate: Bool = false) async throws -> SavedCertificate {
        guard let account else { throw SigningError(String(localized: "Sign in to your Apple Account in Settings first.")) }
        guard let pairing = link.pairing else { throw SigningError(String(localized: "Pair this iPhone in Settings › Apple Account first.")) }
        let request = PrepareRequest(
            email: account.email, session: account.session, state: state, server: server, team: account.teamID, udid: pairing.udid, deviceName: UIDevice.current.name,
            bundles: needs.map { .init(id: $0.id, name: $0.name, permissions: $0.permissions) }, replacesCertificate: replacesCertificate
        )
        let result: Prepared = try await Core.run(request) { request, _ in pinion_prepare(request) }
        state = result.state
        note(result.appIDs, for: account)
        return try certificates.take(p12: result.p12, password: result.password, profiles: result.profiles, account: "\(account.email)|\(account.teamID)")
    }

    func owns(_ certificate: SavedCertificate) -> Bool {
        account.map { certificate.files.account == "\($0.email)|\($0.teamID)" } ?? false
    }
}

// MARK: - In the app

/// What Pinion itself was signed with. It may well be the same free account.
enum OwnSignature {
    static let profile: ProvisioningProfile? = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
        .flatMap { try? Data(contentsOf: $0) }.flatMap { try? ProvisioningProfile(data: $0) }
}

extension AppModel {
    /// iOS doesn't take apps from a free account in the usual way, so they go through the services that a Mac uses.
    func usesLink(_ certificate: SavedCertificate?) -> Bool { certificate?.isFree == true }

    /// How an app is really signed. Bundle IDs belong to whoever had them first, so an account's own ones need something added.
    func used(_ options: SigningOptions, with certificate: SavedCertificate?) -> SigningOptions {
        guard let certificate, certificate.files.account != nil, options.bundleID == nil, options.ppqSuffix == nil else { return options }
        var options = options
        options.ppqSuffix = certificate.profile.teamID.lowercased()
        return options
    }

    /// Makes the certificate, by asking for a profile for Pinion itself. It needs one in any case, to sign itself again.
    func makeCertificate(replacing: Bool = false) async throws {
        guard let account = accounts.account else { return }
        let own = Bundle.main.bundleIdentifier ?? "io.github.cisxxc.pinion"
        let id = OwnSignature.profile?.teamID == account.teamID ? own : "io.github.cisxxc.pinion.\(account.teamID.lowercased())"
        let certificate = try await accounts.prepare([.init(id: id, name: "Pinion", permissions: [])], link: link, certificates: certificates, replacesCertificate: replacing)
        if certificates.preferred == nil || certificates.preferred.map({ $0.expires < .now }) == true { certificates.prefer(certificate) }
        await alerts.ask()
        await remind()
    }

    // MARK: Three at a time

    static let freeLimit = 3

    /// One of the three places.
    struct FreeApp: Identifiable {
        /// What it's installed as.
        var id: String
        var name: String
        /// If Pinion has it as well, so that it can be put back.
        var app: LibraryApp?
        var expires: Date?
        var isPinion: Bool
    }

    /// The apps that count towards the three. Only right about ones from elsewhere once Pinion has looked.
    func freeApps(of certificate: SavedCertificate) -> [FreeApp] {
        let own = Bundle.main.bundleIdentifier ?? ""
        let ownExpires = ownExpires
        func known(_ id: String) -> LibraryApp? { library.apps.first { $0.lastInstall?.bundleID == id } }
        var result: [FreeApp]
        if let seen = link.seen {
            result = seen.filter { $0.signer == certificate.name }.map { seen in
                let app = known(seen.id)
                return FreeApp(id: seen.id, name: app?.name ?? seen.name, app: app, expires: seen.id == own ? ownExpires : app?.lastInstall?.expires, isPinion: seen.id == own)
            }
        } else {
            result = library.apps.compactMap { app in
                guard let install = app.lastInstall, install.certificateID == certificate.id, install.expires > .now else { return nil }
                return FreeApp(id: install.bundleID, name: app.name, app: app, expires: install.expires, isPinion: install.bundleID == own)
            }
            if ownExpires != nil, OwnSignature.profile?.teamID == certificate.profile.teamID, !result.contains(where: \.isPinion) {
                result.append(FreeApp(id: own, name: "Pinion", app: nil, expires: ownExpires, isPinion: true))
            }
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Makes room for another. The app stays in the library, but what it had saved is gone.
    func remove(_ free: FreeApp) async throws {
        try await link.remove(free.id)
        for app in library.apps where app.lastInstall?.bundleID == free.id { library.update(app.id) { $0.lastInstall = nil } }
        await remind()
        tellWidget()
    }

    /// Whether anything goes through the VPN, so that it's worth getting it ready.
    var needsLink: Bool { link.pairing != nil && (accounts.account?.isFree == true || certificates.all.contains(where: \.isFree)) }

    /// How many new app IDs signing an app takes, going by what Apple said last.
    func newIDs(for app: LibraryApp, options: SigningOptions, with certificate: SavedCertificate) -> Int? {
        guard certificate.isFree, accounts.owns(certificate), let account = accounts.account else { return nil }
        let id = used(options, with: certificate).bundleID(for: app.details.bundleID)
        let known = Set((account.ids ?? []).filter { $0.date.map { $0 > .now } ?? true }.map { $0.id.lowercased() })
        let own = known.contains(id.lowercased()) ? 0 : 1
        if AccountStore.sharesID || options.removesExtensions { return own }
        let extensions = app.details.extensionCount - (options.leavesOut ?? []).count { $0.hasSuffix(".appex") }
        let had = known.count { $0.hasPrefix(id.lowercased() + ".") }
        return own + max(0, extensions - had)
    }

    /// Whether an app would be one too many.
    func isFull(for app: LibraryApp, with certificate: SavedCertificate) -> Bool {
        guard certificate.isFree, freeApps(of: certificate).count >= Self.freeLimit else { return false }
        let id = used(app.options, with: certificate).bundleID(for: app.details.bundleID)
        if let seen = link.seen { return !seen.contains { $0.id == id } }
        return app.lastInstall?.bundleID != id
    }
}
