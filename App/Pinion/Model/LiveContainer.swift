import Foundation
import PinionSigner
import PinionSources
import UIKit

/// One app that runs others inside itself, so that they don't need places or app IDs of their own.
extension AppModel {
    private static let containerID = "com.kdt.livecontainer"
    private static let givenKey = "gaveLiveContainer"

    /// As it's installed, once Pinion has looked.
    var liveContainer: DeviceLink.SeenApp? { link.seen?.first { $0.id == Self.containerID || $0.id.hasPrefix(Self.containerID + ".") } }
    var liveContainerApp: LibraryApp? { library.apps.first { $0.details.bundleID == Self.containerID } }
    var hasLiveContainer: Bool { liveContainer != nil || link.seen == nil && liveContainerApp?.lastInstall != nil }

    /// The certificate that it has to sign with, and whether it's been given that one.
    var liveContainerCertificate: SavedCertificate? { certificates[liveContainerApp?.lastInstall?.certificateID] ?? certificates.preferred }
    var hasGivenCertificate: Bool { liveContainerCertificate.map { UserDefaults.standard.string(forKey: Self.givenKey) == $0.fingerprint } ?? false }

    /// Adds its source, and downloads it. The signing sheet opens once it's here.
    func getLiveContainer() async {
        if let app = liveContainerApp { return sheet = .signing(app) }
        guard let suggested = SuggestedSource.groups.first?.sources.first else { return }
        if sources[suggested.url] == nil, let first = await sources.add(suggested.address).first { return problem = first }
        guard let listing = sources[suggested.url]?.feed?.apps.first(where: { $0.bundleID == Self.containerID }) ?? sources[suggested.url]?.feed?.apps.first,
              let version = listing.latest(for: UIDevice.current.systemVersion)
        else { return problem = String(localized: "LiveContainer’s source doesn’t have a version for this iPhone.") }
        download(listing, version, from: suggested.url)
    }

    var liveContainerDownload: Downloads.Item? {
        guard let url = SuggestedSource.groups.first?.sources.first?.url, let listing = sources[url]?.feed?.apps.first(where: { $0.bundleID == Self.containerID }) else { return nil }
        return downloads.item(for: listing, from: url)
    }

    private func address(_ action: String, _ items: [String: String]) -> URL? {
        var parts = URLComponents()
        (parts.scheme, parts.host) = ("livecontainer", action)
        parts.queryItems = items.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        // Plus signs would be read as spaces by some.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }

    private func openLiveContainer(_ url: URL?) async throws {
        guard let url, await UIApplication.shared.open(url) else {
            throw SigningError(String(localized: "LiveContainer isn’t installed. Add its source from the Source Library, and install it first."))
        }
    }

    /// It signs what's in it by itself, and needs the certificate that it was signed with for that.
    func giveToLiveContainer(_ certificate: SavedCertificate) async throws {
        if PinionLock.shared.isOn { guard await PinionLock.shared.unlock() else { return } }
        // iOS doesn't say which app a link goes to if several want it.
        if let other = library.apps.first(where: { app in
            app.lastInstall != nil && app.details.bundleID != Self.containerID && app.details.contents?.schemes.contains { $0.lowercased() == "livecontainer" } == true
        }) { throw SigningError(String(localized: "\(other.name) opens LiveContainer’s links too, so your certificate could go there instead. Delete it from this iPhone and from Pinion first.")) }
        try await openLiveContainer(address("certificate", ["cert": certificate.files.p12.base64EncodedString(), "password": certificate.files.password]))
        UserDefaults.standard.set(certificate.fingerprint, forKey: Self.givenKey)
    }

    /// Where a source still has this version of an app.
    private func download(of app: LibraryApp) -> URL? {
        guard let following = app.following, let listing = sources[following.source]?.feed.flatMap({ following.find(in: $0) }) else { return nil }
        return listing.versions.first { $0.version == following.version && $0.build == following.build }?.downloadURL
    }

    /// Whether an app can be handed over without the share sheet.
    func canSend(_ app: LibraryApp) -> Bool { liveContainer?.container != nil && link.status == .ready || download(of: app) != nil }

    /// Copies the file into LiveContainer and tells it to install that. Without the connection, it gets the address to download it from.
    func sendToLiveContainer(_ app: LibraryApp) async throws {
        if link.status == .ready, let there = liveContainer, let container = there.container {
            let file = try named(app)
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            try await link.send(file, to: there.id)
            let place = URL(fileURLWithPath: container).appendingPathComponent("Documents/Pinion").appendingPathComponent(file.lastPathComponent)
            return try await openLiveContainer(address("install", ["url": place.absoluteString]))
        }
        guard let url = download(of: app) else { throw SigningError(String(localized: "This app isn’t from a source, so Pinion has to be able to reach this iPhone. Turn on the VPN first.")) }
        try await openLiveContainer(address("install", ["url": url.absoluteString]))
    }

    /// The library's own file has no name that means anything. This is the same data under another one, so it takes up no room.
    func named(_ app: LibraryApp) throws -> URL {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("Signing-\(UUID().uuidString)")
        let copy = folder.appendingPathComponent(app.name.map { "/:\\?*\"<>|#%".contains($0) ? "-" : String($0) }.joined() + ".ipa")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        if (try? files.linkItem(at: library.ipa(for: app.id), to: copy)) == nil { try files.copyItem(at: library.ipa(for: app.id), to: copy) }
        return copy
    }
}
