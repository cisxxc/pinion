import CryptoKit
import Foundation
import Observation
import PinionSigner

/// A certificate with the profile it's used with.
struct SavedCertificate: Identifiable, Sendable {
    /// What's kept in the keychain.
    struct Files: Codable, Sendable {
        var p12: Data
        var password: String
        var profile: Data
        var added: Date
        /// More profiles for the same certificate.
        var others: [Data]?
        /// The Apple Account and team it came from, if Pinion asked for it. More profiles come from there when they're needed.
        var account: String?
    }

    let id: UUID
    let files: Files
    let name: String
    /// The first one that hasn't expired, for when it doesn't matter which app it's for.
    let profile: ProvisioningProfile
    /// All of them, the one it was added with first.
    let profiles: [ProvisioningProfile]
    /// Whichever ends first, the certificate or the profile.
    let expires: Date
    private let ends: Date
    let starts: Date
    let der: Data
    /// Tells it apart from others for the same account.
    var fingerprint: String { SHA256.hash(data: der).prefix(8).map { String(format: "%02x", $0) }.joined() }

    init(id: UUID, files: Files) throws {
        let identity = try KeychainIdentity(p12: files.p12, password: files.password)
        profiles = try [ProvisioningProfile(data: files.profile)] + (files.others ?? []).compactMap { try? ProvisioningProfile(data: $0) }
        profile = profiles.first { $0.expires > .now } ?? profiles[0]
        name = identity.certificate.commonName
        ends = identity.certificate.expires
        starts = identity.certificate.starts
        der = identity.certificate.der
        expires = min(profile.expires, identity.certificate.expires)
        self.id = id
        self.files = files
    }

    /// - Parameter own: Pinion's own bundle ID, unless it's Pinion that's being signed.
    ///   Keychain groups that other apps have are in `apart`.
    func signer(keeping own: String? = nil, apart: Set<String> = []) throws -> AppSigner {
        try AppSigner(identity: KeychainIdentity(p12: files.p12, password: files.password), profile: profile, others: profiles.filter { $0.data != profile.data }, keeping: own, apart: apart)
    }

    /// The one that an app with this bundle ID is signed with.
    func profile(for bundleID: String) -> ProvisioningProfile { ProvisioningProfile.best(of: profiles, for: bundleID) ?? profile }
    func expires(for bundleID: String) -> Date { min(ends, profile(for: bundleID).expires) }
    /// What it's called in lists. Profiles from an account are named after whichever app they're for.
    var title: String { files.account.map { String($0.prefix { $0 != "|" }) } ?? profile.name }
    /// Without the paid developer programme.
    var isFree: Bool { profile.isFree }
    /// When an app would stop opening if it were signed today.
    var reach: Date { files.account == nil ? expires : isFree ? min(ends, .now + 7 * 86400) : ends }
    /// With only the profiles for these IDs, so that nothing is signed with one that's left from another time.
    func limited(to ids: Set<String>) -> SavedCertificate {
        let fitting = profiles.filter { profile in profile.onlyBundleID.map { id in ids.contains { $0.caseInsensitiveCompare(id) == .orderedSame } } ?? false }
        guard let first = fitting.first else { return self }
        var files = files
        (files.profile, files.others) = (first.data, fitting.count > 1 ? fitting.dropFirst().map(\.data) : nil)
        return (try? SavedCertificate(id: id, files: files)) ?? self
    }
    func matches(_ profile: ProvisioningProfile) -> Bool { profile.certificates.contains(der) }
}

@MainActor @Observable
final class CertificateStore {
    private(set) var all: [SavedCertificate] = []
    /// The one new apps are signed with.
    private(set) var preferredID: UUID?

    private static let preferredKey = "preferredCertificate"

    /// The ones that Apple has ended.
    private(set) var revoked = Set((UserDefaults.standard.stringArray(forKey: "revokedCertificates") ?? []).compactMap(UUID.init))
    private var lastCheck = Date.distantPast

    init() {
        load()
        moveFromPhaseZero()
    }

    /// iOS can start Pinion while the device is locked, when the keychain can't be read.
    func loadIfMissing() {
        guard all.isEmpty else { return }
        load()
        moveFromPhaseZero()
    }

    /// Asks Apple about each certificate, at most twice a day.
    /// - Returns: The ones that turned out to be revoked and weren't before.
    func checkWithApple() async -> [SavedCertificate] {
        guard lastCheck.timeIntervalSinceNow < -12 * 3600, !all.isEmpty else { return [] }
        lastCheck = .now
        let certificates = all.filter { $0.expires > .now }
        let answers = await Task.detached {
            certificates.map { (try? KeychainIdentity(p12: $0.files.p12, password: $0.files.password))?.revocation() ?? .unknown }
        }.value
        var new: [SavedCertificate] = []
        for (certificate, answer) in zip(certificates, answers) {
            switch answer {
            case .valid: revoked.remove(certificate.id)
            case .revoked: if revoked.insert(certificate.id).inserted { new.append(certificate) }
            case .unknown: break
            }
        }
        UserDefaults.standard.set(revoked.map(\.uuidString), forKey: "revokedCertificates")
        return new
    }

    var preferred: SavedCertificate? { all.first { $0.id == preferredID } ?? all.first }
    subscript(id: UUID?) -> SavedCertificate? { all.first { $0.id == id } }

    func prefer(_ certificate: SavedCertificate) {
        preferredID = certificate.id
        UserDefaults.standard.set(certificate.id.uuidString, forKey: Self.preferredKey)
    }

    /// Checks that the three belong together before keeping them.
    @discardableResult
    func add(p12: Data, password: String, profile: Data) throws -> SavedCertificate {
        let files = SavedCertificate.Files(p12: p12, password: password, profile: profile, added: .now)
        let certificate = try SavedCertificate(id: UUID(), files: files)
        _ = try certificate.signer()
        try Keychain.certificates.write(PropertyListEncoder().encode(files), certificate.id.uuidString)
        all.append(certificate)
        if all.count == 1 { prefer(certificate) }
        return certificate
    }

    /// Takes what Apple has just made for an account, in place of what was there from before.
    func take(p12: Data, password: String, profiles: [Data], account: String) throws -> SavedCertificate {
        guard let first = profiles.first else { throw SigningError(String(localized: "Apple didn’t send a profile.")) }
        guard let old = all.first(where: { $0.files.account == account }) else {
            let certificate = try add(p12: p12, password: password, profile: first)
            var files = certificate.files
            (files.others, files.account) = (profiles.count > 1 ? Array(profiles.dropFirst()) : nil, account)
            try change(certificate.id, files)
            return self[certificate.id] ?? certificate
        }
        let der = try KeychainIdentity(p12: p12, password: password).certificate.der
        let new = try profiles.map(ProvisioningProfile.init)
        // The ones for other apps stay, and for a month after they end, as they say what to ask for when an app is renewed. Ones for a
        // certificate that's gone don't.
        let rest = old.profiles.filter { profile in
            profile.expires.timeIntervalSinceNow > -30 * 86400 && profile.certificates.contains(der) && !new.contains { $0.onlyBundleID == profile.onlyBundleID }
        }
        var files = old.files
        (files.p12, files.password, files.profile, files.others) = (p12, password, first, Array(profiles.dropFirst()) + rest.map(\.data))
        try change(old.id, files)
        if revoked.remove(old.id) != nil { UserDefaults.standard.set(revoked.map(\.uuidString), forKey: "revokedCertificates") }
        return self[old.id] ?? old
    }

    /// Adds a profile to a certificate that's here already.
    func add(profile data: Data, to id: UUID) throws {
        guard let old = self[id] else { return }
        let profile = try ProvisioningProfile(data: data)
        guard old.matches(profile) else { throw SigningError(String(localized: "This profile is for a different certificate.")) }
        guard !old.profiles.contains(where: { $0.data == data }) else { return }
        var files = old.files
        files.others = (files.others ?? []) + [data]
        try change(id, files)
    }

    func remove(profile data: Data, from id: UUID) throws {
        guard let old = self[id], old.profiles.count > 1 else { return }
        var files = old.files
        var rest = old.profiles.map(\.data).filter { $0 != data }
        files.profile = rest.removeFirst()
        files.others = rest.isEmpty ? nil : rest
        try change(id, files)
    }

    private func change(_ id: UUID, _ files: SavedCertificate.Files) throws {
        let new = try SavedCertificate(id: id, files: files)
        try Keychain.certificates.write(PropertyListEncoder().encode(files), id.uuidString)
        if let index = all.firstIndex(where: { $0.id == id }) { all[index] = new }
    }

    func has(_ files: SavedCertificate.Files, id: UUID) -> Bool { all.contains { $0.id == id || $0.files.p12 == files.p12 && $0.files.profile == files.profile } }

    /// From a backup. Expired ones come back too, as they say so themselves.
    func restore(_ files: SavedCertificate.Files, id: UUID, isPreferred: Bool) throws {
        guard !has(files, id: id) else { return }
        let certificate = try SavedCertificate(id: id, files: files)
        try Keychain.certificates.write(PropertyListEncoder().encode(files), id.uuidString)
        all.append(certificate)
        if isPreferred || all.count == 1 { prefer(certificate) }
    }

    func remove(_ certificate: SavedCertificate) {
        Keychain.certificates.delete(certificate.id.uuidString)
        all.removeAll { $0.id == certificate.id }
    }

    private func load() {
        all = Keychain.certificates.accounts().compactMap { account in
            guard
                let id = UUID(uuidString: account), let data = Keychain.certificates.read(account),
                let files = try? PropertyListDecoder().decode(SavedCertificate.Files.self, from: data)
            else { return nil }
            return try? SavedCertificate(id: id, files: files)
        }.sorted { $0.files.added < $1.files.added }
        preferredID = UserDefaults.standard.string(forKey: Self.preferredKey).flatMap(UUID.init)
    }

    /// The first test version kept a single certificate, in three pieces.
    private func moveFromPhaseZero() {
        let old = Keychain.general
        guard let p12 = old.read("certificate"), let profile = old.read("profile"), let password = old.read("password") else { return }
        guard (try? add(p12: p12, password: String(decoding: password, as: UTF8.self), profile: profile)) != nil else { return }
        for account in ["certificate", "profile", "password"] { old.delete(account) }
    }
}
