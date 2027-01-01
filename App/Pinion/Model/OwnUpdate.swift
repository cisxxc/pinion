import Foundation
import Observation
import PinionSources
import UIKit

/// Pinion's own source, which is followed without being added.
@MainActor @Observable
final class OwnUpdate {
    /// Which versions to get. Each has a source of its own, and betas also has the stable ones, for when they're newer.
    enum Channel: String, CaseIterable {
        case stable, beta

        var address: SourceAddress { address(on: "stable") }
        /// Versions up to 0.19.1, and the first beta, used the branch that was there before.
        var oldAddress: SourceAddress { address(on: "main") }

        private func address(on branch: String) -> SourceAddress { SourceAddress("https://raw.githubusercontent.com/cisxxc/pinion/\(branch)/\(self == .beta ? "beta" : "source").json")! }
    }

    nonisolated private static let key = "channel"
    /// Someone who installed a beta wants the next one, unless they said otherwise.
    nonisolated static var chosen: Channel { UserDefaults.standard.string(forKey: key).flatMap(Channel.init) ?? (currentBeta == nil ? .stable : .beta) }
    nonisolated static var address: SourceAddress { chosen.address }
    /// Whether something comes from Pinion's own source, also from the one that was chosen before.
    nonisolated static func isOwn(_ url: URL?) -> Bool { url.map { url in Channel.allCases.contains { $0.address.url == url || $0.oldAddress.url == url } } ?? false }

    nonisolated static let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    nonisolated static let currentBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    /// The number of this beta, if it's one.
    nonisolated static let currentBeta = (Bundle.main.object(forInfoDictionaryKey: "PinionBeta") as? String).flatMap(Int.init)
    /// Such as `0.20.0 beta 2`. All betas of a version have the same number as the final one, as iOS doesn't take anything else.
    nonisolated static let currentName = currentVersion + (currentBeta.map { " beta \($0)" } ?? "")

    private(set) var channel = OwnUpdate.chosen
    private(set) var listing: SourceApp?
    private(set) var problem: String?
    private(set) var isChecking = false
    private var lastCheck = Date.distantPast

    private var latest: SourceVersion? { listing?.latest(for: UIDevice.current.systemVersion) }

    /// The newest version, if it's newer than this one.
    var version: SourceVersion? { latest.flatMap { $0.isNewer(than: Self.currentVersion, build: Self.currentBuild) ? $0 : nil } }

    /// The stable version, for someone who has a beta that's newer and doesn't want betas any more.
    var older: SourceVersion? { Self.currentBeta != nil && channel == .stable ? latest.flatMap { $0.isOlder(than: Self.currentVersion, build: Self.currentBuild) ? $0 : nil } : nil }

    /// What to sign this one again with, which is never something older.
    var replacement: SourceVersion? { latest.flatMap { $0.isOlder(than: Self.currentVersion, build: Self.currentBuild) ? nil : $0 } }

    func choose(_ new: Channel) async {
        guard new != channel else { return }
        UserDefaults.standard.set(new.rawValue, forKey: Self.key)
        (channel, listing, problem) = (new, nil, nil)
        await check()
    }

    func checkIfOld() async {
        if lastCheck.timeIntervalSinceNow < -3600 { await check() }
    }

    func check() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        // Once more if the other kind was chosen in the meantime.
        var asked: Channel
        repeat {
            asked = channel
            lastCheck = .now
            do {
                let found = try await SourceStore.fetch(asked.address).apps.first
                if asked == channel { (listing, problem) = (found, nil) }
            } catch {
                if asked == channel { problem = error.said }
            }
        } while asked != channel
    }
}
