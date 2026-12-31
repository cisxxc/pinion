import Foundation
import Observation
import PinionSources
import os

/// Travels with the download itself, so that one that finishes after Pinion was closed still ends up in the right place.
struct DownloadRequest: Codable, Sendable, Identifiable {
    var id = UUID()
    var name: String
    var iconURL: URL?
    var url: URL
    var size: Int64?
    var following: Following
    /// It came from a link and not from a source, so there's nothing to follow.
    var isLoose: Bool?
    /// Pinion started it by itself.
    var isAhead: Bool?
    var needsWiFi: Bool?
    /// The app this is another version of, if it's in the library already.
    var replaces: UUID?
    /// A version not to offer afterwards, for when an older one was picked on purpose.
    var skips: String?
}

/// Downloads apps. iOS does the work, so it goes on while Pinion isn't open.
@MainActor @Observable
final class Downloads {
    struct Item: Identifiable {
        enum State: Equatable {
            /// The fraction is missing if the server doesn't say how big the app is.
            case downloading(Double?)
            case adding
            case failed(String)
        }

        let request: DownloadRequest
        var state: State
        var id: UUID { request.id }
        /// Nothing has arrived yet, most likely because there's no Wi-Fi.
        var isWaiting: Bool { request.isAhead == true && (state == .downloading(nil) || state == .downloading(0)) }
        var isActive: Bool { if case .failed = state { false } else { true } }
    }

    static let sessionID = "io.github.cisxxc.pinion.downloads"

    private(set) var items: [Item] = []
    /// Takes the finished file. Set before anything can finish.
    @ObservationIgnored var finish: (DownloadRequest, URL) async throws -> Void = { _, _ in }
    /// Runs when a download is over, one way or another.
    @ObservationIgnored var onOver: () -> Void = {}
    /// Runs when anything about them changes, which is often.
    @ObservationIgnored var onProgress: () -> Void = {}
    @ObservationIgnored private var session: URLSession!
    @ObservationIgnored private var isSettled = false
    @ObservationIgnored private var restoring: Task<Void, Never>?

    init() {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = true
        let delegate = DownloadDelegate { [weak self] event in Task { @MainActor in await self?.handle(event) } }
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        // Whatever was still going when Pinion last closed.
        restoring = Task {
            for task in await session.allTasks {
                if let request = DownloadRequest(task), item(request.id) == nil { items.append(Item(request: request, state: .downloading(nil))) }
            }
        }
    }

    func item(_ id: UUID) -> Item? { items.first { $0.id == id } }
    /// The download of an app from a source, whichever version it is.
    func item(for app: SourceApp, from source: URL) -> Item? {
        items.last { $0.request.following.source == source && $0.request.following.bundleID == app.bundleID && $0.request.following.name == app.name }
    }
    func item(replacing id: UUID) -> Item? { items.last { $0.request.replaces == id } }

    /// Waits until downloads from before Pinion was closed are known.
    func restored() async { await restoring?.value }

    @discardableResult
    func start(_ request: DownloadRequest) -> Task<Void, Never>? {
        items.removeAll { !$0.isActive && $0.request.following.source == request.following.source && $0.request.name == request.name }
        items.append(Item(request: request, state: .downloading(0)))
        onProgress()
        guard GitHubAccess.token != nil, request.url.host() == "github.com" else {
            resume(request, from: request.url)
            return nil
        }
        return Task {
            let place = await GitHubAccess.direct(request.url)
            if item(request.id) != nil { resume(request, from: place) }
        }
    }

    private func resume(_ request: DownloadRequest, from url: URL) {
        var address = URLRequest(url: url)
        if request.needsWiFi == true {
            address.allowsCellularAccess = false
            address.allowsExpensiveNetworkAccess = false
            address.allowsConstrainedNetworkAccess = false
        }
        let task = session.downloadTask(with: address)
        task.taskDescription = (try? JSONEncoder().encode(request)).map { String(decoding: $0, as: UTF8.self) }
        if let size = request.size { task.countOfBytesClientExpectsToReceive = size }
        task.resume()
    }

    func stop(_ id: UUID) {
        items.removeAll { $0.id == id }
        onOver()
        Task {
            for task in await session.allTasks where DownloadRequest(task)?.id == id { task.cancel() }
        }
    }

    /// Waits for downloads that finished in the background to be put away, within the time iOS gives.
    func settle() async {
        for _ in 0..<100 {
            if isSettled, !items.contains(where: { $0.state == .adding }) { break }
            try? await Task.sleep(for: .milliseconds(200))
        }
        isSettled = false
    }

    private func handle(_ event: DownloadDelegate.Event) async {
        switch event {
        case .progress(let request, let received, let expected):
            let total = expected > 0 ? expected : request.size ?? 0
            // Late news about one that was stopped mustn't bring it back.
            set(request, .downloading(total > 0 ? min(1, Double(received) / Double(total)) : nil), addsIt: false)
        case .finished(let request, let file):
            set(request, .adding, addsIt: true)
            do {
                try await finish(request, file)
                items.removeAll { $0.id == request.id }
            } catch {
                set(request, .failed(error.said), addsIt: true)
            }
            try? FileManager.default.removeItem(at: file)
            onOver()
        case .failed(let request, let message):
            set(request, .failed(message), addsIt: true)
            onOver()
        case .settled:
            isSettled = true
        }
    }

    private func set(_ request: DownloadRequest, _ state: Item.State, addsIt: Bool) {
        if let index = items.firstIndex(where: { $0.id == request.id }) {
            // Progress can be reported a little late.
            if items[index].state == .adding, case .downloading = state { return }
            items[index].state = state
        } else if addsIt {
            items.append(Item(request: request, state: state))
        }
        onProgress()
    }
}

extension DownloadRequest {
    init?(_ task: URLSessionTask) {
        guard let text = task.taskDescription, let request = try? JSONDecoder().decode(Self.self, from: Data(text.utf8)) else { return nil }
        self = request
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate {
    enum Event: Sendable {
        case progress(DownloadRequest, received: Int64, expected: Int64)
        case finished(DownloadRequest, URL)
        case failed(DownloadRequest, String)
        case settled
    }

    private let send: @Sendable (Event) -> Void
    /// When progress was last passed on, by task. iOS reports it far more often than anyone can see.
    private let told = OSAllocatedUnfairLock<[Int: Date]>(initialState: [:])
    init(send: @escaping @Sendable (Event) -> Void) { self.send = send }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let id = downloadTask.taskIdentifier, now = Date.now
        let isDue = told.withLock { told in
            if let last = told[id], now.timeIntervalSince(last) < 0.15 { return false }
            told[id] = now
            return true
        }
        guard isDue, let request = DownloadRequest(downloadTask) else { return }
        send(.progress(request, received: totalBytesWritten, expected: totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let request = DownloadRequest(downloadTask) else { return }
        if let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            send(.failed(request, status == 404 ? String(localized: "The app isn’t at the address the source gives, or it’s private.") : String(localized: "The server answered with error \(status).")))
            return
        }
        // iOS deletes its own copy as soon as this returns.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Download-\(request.id).ipa")
        do {
            try? FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: location, to: file)
            send(.finished(request, file))
        } catch {
            send(.failed(request, error.said))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        told.withLock { $0[task.taskIdentifier] = nil }
        guard let error, (error as? URLError)?.code != .cancelled, let request = DownloadRequest(task) else { return }
        send(.failed(request, error.said))
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) { send(.settled) }
}
