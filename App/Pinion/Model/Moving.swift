import Foundation
import Observation
import PinionSigner

/// Apps that go over to another certificate and take what they've saved along. To iOS they're another app afterwards.
@MainActor @Observable
final class Moves {
    struct Move {
        /// What it's installed as at the moment.
        var from: String
        var removesOld = true
    }

    /// The ones to do so the next time they're installed.
    var wanted: [UUID: Move] = [:]
    /// What's being done once iOS has the app.
    fileprivate(set) var status: [UUID: String] = [:]
    fileprivate(set) var isBusy = false
}

extension AppModel {
    /// What an app is installed as, if signing it with this certificate would make it a new one that knows nothing of the old.
    func startsOver(_ app: LibraryApp, options: SigningOptions? = nil, with certificate: SavedCertificate?) -> String? {
        guard let install = app.lastInstall, install.expires > .now, let certificate, !isOwn(app) else { return nil }
        let id = used(options ?? app.options, with: certificate).bundleID(for: app.details.bundleID)
        let team = install.team ?? certificates[install.certificateID]?.profile.teamID
        return id != install.bundleID || team != nil && team != certificate.profile.teamID ? install.bundleID : nil
    }

    /// The data can only be had through the connection that a Mac uses, whatever the certificate.
    var canMoveData: Bool { link.pairing != nil }

    /// Copies the data before anything else happens, so that nothing is lost if the rest fails.
    func beginMove(_ id: UUID, _ move: Moves.Move) async throws {
        let missing = try await saveData(from: move.from, for: id)
        guard missing == 0 else {
            saved.remove(id)
            throw SigningError(String(localized: "Some of its data couldn’t be copied, so nothing was changed. Files: \(missing)"))
        }
    }

    /// - Returns: What to write in the log.
    func finishMove(_ id: UUID, _ move: Moves.Move) async throws -> String {
        var said = try await putBack(id)
        if move.removesOld, let new = library[id]?.lastInstall?.bundleID, new != move.from {
            try await link.remove(move.from)
            said += ", and removed \(move.from)"
        }
        moves.wanted[id] = nil
        return said
    }

    /// iOS doesn't say when it's done with an app that it was asked to install, so this looks until it's there.
    func followMove(_ id: UUID, _ move: Moves.Move, as new: String) {
        moves.isBusy = true
        moves.status[id] = String(localized: "Waiting for iOS to install it. Don’t open it yet.")
        Task {
            defer { moves.isBusy = false }
            let end = Date.now + 300
            while Date.now < end {
                try? await Task.sleep(for: .seconds(3))
                if case .failed? = installer.step(for: id) { break }
                await link.check(tries: 1)
                guard link.status == .ready, link.seen?.contains(where: { $0.id == new }) == true else { continue }
                moves.status[id] = String(localized: "Putting its data back")
                do {
                    _ = try await finishMove(id, move)
                    moves.status[id] = String(localized: "Its data is there. You can open it now.")
                } catch { moves.status[id] = error.said }
                return
            }
            moves.status[id] = String(localized: "It didn’t get installed. Its data is still in Pinion.")
        }
    }
}
