import Foundation
import PinionSigner
import UIKit

extension AppModel {
    /// Everything that helps to find out what's wrong, without anything about who it's from.
    func problemReport() -> String {
        var secret: [String: String] = [UIDevice.current.name: "<iPhone>"]
        if let account = accounts.account {
            secret[account.email] = "<account>"
            secret[account.session.adsid] = "<account>"
            for (number, team) in account.teams.enumerated() { (secret[team.id], secret[team.name]) = ("<team \(number + 1)>", "<team \(number + 1)>") }
        }
        if let pairing = link.pairing { (secret[pairing.udid], secret[pairing.name]) = ("<device>", "<iPhone>") }
        for (number, certificate) in certificates.all.enumerated() {
            let name = "<certificate \(number + 1)>"
            secret[certificate.name] = name
            if secret[certificate.profile.teamID] == nil { secret[certificate.profile.teamID] = "<team of certificate \(number + 1)>" }
            for profile in certificate.profiles where profile.onlyBundleID == nil || !profile.name.contains("iOS Team") { secret[profile.name] = "<profile of certificate \(number + 1)>" }
        }

        var lines: [String] = []
        func section(_ title: String, _ content: [String]) { lines += ["", "## \(title)"] + (content.isEmpty ? ["nothing"] : content) }
        func date(_ date: Date) -> String { date.formatted(.iso8601.year().month().day()) }

        lines.append("# Pinion \(OwnUpdate.currentVersion)")
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        lines.append("\(machine), iOS \(UIDevice.current.systemVersion), \(Locale.current.language.languageCode?.identifier ?? "?"), \(ProcessInfo.processInfo.isLowPowerModeEnabled ? "Low Power Mode" : "normal power")")
        if let own = OwnSignature.profile { lines.append("Signed with a \(own.isFree ? "free" : own.kind.rawValue) profile until \(date(ownExpires ?? own.expires)), as \(Bundle.main.bundleIdentifier ?? "?")") }
        let free = (try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? nil
        if let free { lines.append("Free space: \(free.formatted(.byteCount(style: .file)))") }

        section("Certificates", certificates.all.enumerated().map { number, certificate in
            "\(number + 1): \(certificate.isFree ? "free" : certificate.profile.kind.rawValue), \(certificate.files.account == nil ? "from a file" : "from an account"), \(certificate.profiles.count) profiles, ends \(date(certificate.expires))"
                + (certificates.revoked.contains(certificate.id) ? ", REVOKED" : "") + (certificate.id == certificates.preferred?.id ? ", preferred" : "")
        })
        var status: [String] = ["Local installs: \(localCertificate.isTrusted ? "allowed" : "not set up")"]
        if let account = accounts.account { status.append("Signed in, \(account.isFree ? "free" : "paid"), app IDs left: \(account.idsLeft.map(String.init) ?? "?") of \(account.idsMax.map(String.init) ?? "?"), one for each app: \(AccountStore.sharesID)") } else { status.append("Not signed in") }
        status.append("Paired: \(link.pairing != nil), VPN heard from: \(link.isVPNOn)")
        switch link.status {
        case .ready: status.append("This iPhone can be reached")
        case .failed(let message): status.append("Can’t be reached: \(message)")
        default: status.append("Not tried")
        }
        section("Account and connection", status)
        section("Installed", library.apps.compactMap { app in
            app.lastInstall.map { "\(app.details.bundleID) \($0.version), \($0.isShort ? "free" : "certificate"), until \(date($0.expires)), can be renewed: \(canRenew(app))" }
        })
        if let last = renewals.last { section("Last renewal", ["\(last.date.formatted(.iso8601)): \(last.renewed.count) renewed", last.problem].compactMap(\.self)) }
        section("Last install", installer.log)
        section("Problems before that", installer.history.all.filter { $0.problem != nil }.prefix(8).map { "\(date($0.date)) \($0.bundleID) \($0.version): \($0.problem ?? "")" })
        section("Closed by itself", crashes.last)
        section("Background checks", alerts.history.prefix(5).map { "\($0.date.formatted(.iso8601)): \($0.result)" })
        return Redaction(secret)(lines.joined(separator: "\n"))
    }
}
