import Foundation
import Observation
import PinionSources
import UIKit

/// Pinion's own source, which is followed without being added.
@MainActor @Observable
final class OwnUpdate {
    nonisolated static let address = SourceAddress("https://raw.githubusercontent.com/cisxxc/pinion/main/source.json")!
    nonisolated static let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    private(set) var listing: SourceApp?
    private(set) var problem: String?
    private(set) var isChecking = false
    private var lastCheck = Date.distantPast

    /// The newest version, if it's newer than this one.
    var version: SourceVersion? {
        guard let latest = listing?.latest(for: UIDevice.current.systemVersion), VersionOrder.isNewer(latest.version, than: Self.currentVersion) else { return nil }
        return latest
    }

    func checkIfOld() async {
        if lastCheck.timeIntervalSinceNow < -3600 { await check() }
    }

    func check() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        lastCheck = .now
        do {
            listing = try await SourceStore.fetch(Self.address).apps.first
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}
