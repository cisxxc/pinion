import Foundation
import Observation
import PinionSigner
import UIKit

/// Gives apps from a free account another week, without installing them again.
@MainActor @Observable
final class Renewals {
    struct Result: Codable {
        var date = Date.now
        var renewed: [String] = []
        /// Why some of them weren't.
        var problem: String?
    }

    static let key = "renewsByItself"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    fileprivate(set) var isBusy = false
    fileprivate(set) var last: Result? = UserDefaults.standard.data(forKey: "lastRenewal").flatMap { try? JSONDecoder().decode(Result.self, from: $0) }
    /// Pinion's own week, if it's been renewed since it was installed.
    fileprivate(set) var ownExpires = UserDefaults.standard.object(forKey: "ownExpires") as? Date
    /// Not over and over again, if it doesn't work.
    @ObservationIgnored fileprivate var tried = Date.distantPast

    fileprivate func finish(_ result: Result) {
        (last, isBusy) = (result, false)
        UserDefaults.standard.set(try? JSONEncoder().encode(result), forKey: "lastRenewal")
    }

    fileprivate func setOwn(_ expires: Date) {
        ownExpires = expires
        UserDefaults.standard.set(expires, forKey: "ownExpires")
    }
}

extension AppModel {
    /// Something that's installed, with the profiles that it opens with.
    private struct Installed {
        var id: UUID?
        var name: String
        var profiles: [ProvisioningProfile]
        var expires: Date
        /// The certificates that the new ones have to be for.
        var signers: [Data]
    }

    var ownExpires: Date? {
        guard let own = OwnSignature.profile, own.isFree else { return nil }
        return max(own.expires, renewals.ownExpires ?? .distantPast)
    }

    private var accountCertificate: SavedCertificate? { certificates.all.first(where: accounts.owns) }

    /// Whether an app can have another week without being installed again. It takes the certificate that it was signed with.
    func canRenew(_ app: LibraryApp) -> Bool { installed(app) != nil }

    private func installed(_ app: LibraryApp) -> Installed? {
        guard let install = app.lastInstall, install.isShort, let certificate = certificates[install.certificateID], accounts.owns(certificate) else { return nil }
        // Installs from before 0.17 don't say which one it was, but it can't have been one that wasn't made yet.
        guard install.signer.map({ $0 == certificate.fingerprint }) ?? (certificate.starts < install.date) else { return nil }
        let profiles = certificate.profiles.filter { profile in
            guard let id = profile.onlyBundleID else { return false }
            return install.profiles?.contains(id) ?? (id == install.bundleID || id.hasPrefix(install.bundleID + "."))
        }
        guard profiles.contains(where: { $0.onlyBundleID == install.bundleID }) else { return nil }
        return Installed(id: app.id, name: app.name, profiles: profiles, expires: install.expires, signers: [certificate.der])
    }

    /// Pinion itself, if it's from the same account and not in the library.
    private var ownInstalled: Installed? {
        guard let own = OwnSignature.profile, own.isFree, let expires = ownExpires, accounts.account?.teamID == own.teamID,
              !library.apps.contains(where: { $0.lastInstall?.bundleID == Bundle.main.bundleIdentifier && canRenew($0) }) else { return nil }
        let folders = Bundle.main.builtInPlugInsURL.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []
        let inner = folders.compactMap { try? ProvisioningProfile(data: Data(contentsOf: $0.appendingPathComponent("embedded.mobileprovision"))) }
        var profiles: [ProvisioningProfile] = []
        for profile in [own] + inner where profile.onlyBundleID != nil && !profiles.contains(where: { $0.onlyBundleID == profile.onlyBundleID }) { profiles.append(profile) }
        guard !profiles.isEmpty else { return nil }
        return Installed(id: nil, name: "Pinion", profiles: profiles, expires: expires, signers: own.certificates)
    }

    var canRenewAny: Bool { ownInstalled != nil || library.apps.contains(where: canRenew) }

    /// - Parameters:
    ///   - days: Only the ones that have less than this left.
    ///   - only: Only these, whatever they have left.
    @discardableResult
    func renew(within days: Double = 8, only: Set<UUID>? = nil) async -> Renewals.Result {
        guard !renewals.isBusy, !installer.isBusy, !queue.isRunning else { return Renewals.Result(problem: String(localized: "Another app is being installed.")) }
        let all = library.apps.compactMap(installed) + (only == nil ? [ownInstalled].compactMap(\.self) : [])
        let wanted = all.filter { one in only.map { ids in one.id.map(ids.contains) ?? false } ?? (one.expires.timeIntervalSinceNow < days * 86400) }.sorted { $0.expires < $1.expires }
        renewals.isBusy = true
        var result = Renewals.Result()
        for one in wanted {
            do {
                let expires = try await renew(one)
                if let id = one.id { library.update(id) { $0.lastInstall?.expires = expires } } else { renewals.setOwn(expires) }
                result.renewed.append(one.name)
            } catch {
                result.problem = String(localized: "\(one.name): \(error.said)")
                // None of the others would do any better.
                if let kind = (error as? Core.Problem)?.kind, ["unreachable", "refused", "notPaired", "signedOut", "tooManyCertificates"].contains(kind) {
                    result.problem = error.said
                    break
                }
            }
        }
        renewals.finish(result)
        if !result.renewed.isEmpty {
            await remind()
            tellWidget()
        }
        return result
    }

    private func renew(_ one: Installed) async throws -> Date {
        // Apple forgets the app IDs of free accounts after a week, so this says again what they're for.
        let needs = one.profiles.compactMap { profile in profile.onlyBundleID.map { BundleNeeds(id: $0, name: one.name, permissions: profile.entitlements.keys.sorted()) } }
        let ordered = needs.sorted { $0.id.count < $1.id.count }
        let certificate = try await accounts.prepare(ordered, link: link, certificates: certificates)
        var new: [ProvisioningProfile] = []
        for old in one.profiles {
            guard let profile = certificate.profiles.first(where: { $0.onlyBundleID == old.onlyBundleID }), profile.expires > old.expires || profile.expires.timeIntervalSinceNow > 6 * 86400,
                  // With less than it was signed with, iOS wouldn't open it any more.
                  Set(profile.entitlements.keys).isSuperset(of: old.entitlements.keys), one.signers.allSatisfy(profile.certificates.contains)
            else { throw SigningError(String(localized: "It has to be installed again this time, as Apple’s new profile doesn’t fit it.")) }
            new.append(profile)
        }
        try await link.renew(new.map(\.data))
        return new.map(\.expires).min() ?? .now
    }

    /// For a shortcut that turns on the VPN first and then opens `pinion://renew`. A link works whatever Pinion was signed as,
    /// unlike its action in Shortcuts, which belongs to one bundle ID.
    func renewFromLink() {
        (page, settingsPath) = (.settings, [.account])
        Task {
            guard canRenewAny else { return problem = String(localized: "None of your apps can be renewed.") }
            guard await WiFi.confirm() else { return }
            // The VPN takes a moment, and Pinion looks for it by itself when it's opened.
            try? await Task.sleep(for: .seconds(1))
            while link.status == .checking || renewals.isBusy { try? await Task.sleep(for: .milliseconds(200)) }
            if link.status != .ready { await link.check() }
            if let said = await renew(within: 5).problem { problem = said }
        }
    }

    /// Whenever Pinion can reach the iPhone, so that nobody has to think of it.
    func renewIfDue(within days: Double = 4) async {
        guard Renewals.isOn, needsLink, !WiFi.isMissing, renewals.tried.timeIntervalSinceNow < -1800 else { return }
        let dates = library.apps.compactMap { installed($0)?.expires } + [ownInstalled?.expires].compactMap(\.self)
        guard let first = dates.min(), first.timeIntervalSinceNow < days * 86400 else { return }
        if link.status != .ready { await link.check(tries: 1) }
        guard link.status == .ready else { return }
        renewals.tried = .now
        await renew(within: days)
    }
}
