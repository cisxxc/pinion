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
    }

    let id: UUID
    let files: Files
    let name: String
    let profile: ProvisioningProfile
    /// Whichever ends first, the certificate or the profile.
    let expires: Date

    init(id: UUID, files: Files) throws {
        let identity = try KeychainIdentity(p12: files.p12, password: files.password)
        profile = try ProvisioningProfile(data: files.profile)
        name = identity.certificate.commonName
        expires = min(profile.expires, identity.certificate.expires)
        self.id = id
        self.files = files
    }

    func signer() throws -> AppSigner {
        try AppSigner(identity: KeychainIdentity(p12: files.p12, password: files.password), profile: ProvisioningProfile(data: files.profile))
    }
}

@MainActor @Observable
final class CertificateStore {
    private(set) var all: [SavedCertificate] = []
    /// The one new apps are signed with.
    private(set) var preferredID: UUID?

    private static let preferredKey = "preferredCertificate"

    init() {
        load()
        moveFromPhaseZero()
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

    /// From a backup. Expired ones come back too, as they say so themselves.
    func restore(_ files: SavedCertificate.Files, id: UUID, isPreferred: Bool) throws {
        guard !all.contains(where: { $0.id == id || $0.files.p12 == files.p12 && $0.files.profile == files.profile }) else { return }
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
