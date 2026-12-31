import Foundation

/// Installed apps that stop opening on the same day.
struct ExpiryGroup: Identifiable {
    let date: Date
    /// Missing if it isn't here any more.
    let certificate: String?
    let isRevoked: Bool
    var apps: [LibraryApp]
    var id: String { "\(date.timeIntervalSince1970) \(certificate ?? "")" }
}

extension AppModel {
    private func certificate(of install: LibraryApp.Install) -> SavedCertificate? {
        // Installs from before 0.12 don't say, but when they end gives it away.
        certificates[install.certificateID] ?? certificates.all.first { abs($0.expires(for: install.bundleID).timeIntervalSince(install.expires)) < 1 }
    }

    var expiries: [ExpiryGroup] {
        var groups: [ExpiryGroup] = []
        for app in library.apps.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
            guard let install = app.lastInstall else { continue }
            let used = certificate(of: install)
            let new = ExpiryGroup(date: install.expires, certificate: used?.profile(for: install.bundleID).name, isRevoked: used.map { certificates.revoked.contains($0.id) } ?? false, apps: [app])
            if let index = groups.firstIndex(where: { $0.id == new.id }) { groups[index].apps.append(app) } else { groups.append(new) }
        }
        return groups.sorted { $0.date < $1.date }
    }

    /// The ones that have ended, end within two weeks, or whose certificate Apple has revoked.
    var ending: [LibraryApp] {
        library.apps.filter { app in
            guard let install = app.lastInstall else { return false }
            return install.expires.timeIntervalSinceNow < 14 * 86400 || certificate(of: install).map { certificates.revoked.contains($0.id) } ?? false
        }
    }

    /// The one that lasts longest, if that's any use for apps that end on this day.
    func betterCertificate(than date: Date) -> SavedCertificate? {
        let good = certificates.all.filter { !certificates.revoked.contains($0.id) && $0.expires > .now }
        guard let best = good.max(by: { $0.expires < $1.expires }) else { return nil }
        // Apps on a revoked certificate are better off with any other, however long it lasts.
        let isRevoked = ending.contains { app in app.lastInstall.map { $0.expires == date && certificate(of: $0).map { certificates.revoked.contains($0.id) } ?? false } ?? false }
        return isRevoked || best.expires > max(date, .now) + 86400 ? best : nil
    }

    /// Sets the reminders for certificates, and for apps that are still on one that's gone.
    func remind() async {
        var counts: [Date: Int] = [:]
        for install in library.apps.compactMap(\.lastInstall) where certificate(of: install) == nil { counts[install.expires, default: 0] += 1 }
        await alerts.remind(about: certificates.all, leftovers: counts)
    }
}
