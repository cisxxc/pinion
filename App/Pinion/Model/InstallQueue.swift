import Foundation
import Observation
import UIKit

/// Installs several apps one after the other. iOS asks about each of them, and that can't be avoided.
@MainActor @Observable
final class InstallQueue {
    enum State: Equatable {
        case waiting, active, sent, skipped
        case failed(String)
        /// Left for someone to look at first.
        case held(String)
    }

    struct Item: Identifiable {
        let id: UUID
        var state = State.waiting
    }

    private(set) var items: [Item] = []
    private(set) var isRunning = false
    @ObservationIgnored private var isStopped = false
    @ObservationIgnored var onChange: () -> Void = {}

    var current: Item? { items.first { $0.state == .active } }

    /// Starts over with these apps, or adds them if it's busy with others.
    func start(_ ids: [UUID], with model: AppModel) {
        if !isRunning { items = [] }
        items += ids.filter { id in !items.contains { $0.id == id && ($0.state == .waiting || $0.state == .active) } }.map { Item(id: $0) }
        guard !isRunning, !items.isEmpty else { return }
        isRunning = true
        isStopped = false
        Task { await run(model) }
    }

    /// iOS doesn't say when someone taps Cancel, so this is how to get on with the next one.
    func skip(with model: AppModel) {
        if current != nil { model.installer.finish() }
    }

    func stop(with model: AppModel) {
        isStopped = true
        skip(with: model)
    }

    private func run(_ model: AppModel) async {
        // Without the screen going dark in the middle of it.
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            UIApplication.shared.isIdleTimerDisabled = false
            isRunning = false
            onChange()
        }
        while !isStopped, let id = items.first(where: { $0.state == .waiting })?.id {
            set(id, .active)
            await model.library.readSize(id)
            if let size = model.library[id]?.asksForSize {
                set(id, .held(model.tooLarge(size)))
                continue
            }
            if let app = model.library[id], app.needsLook {
                let privacy = app.changes?.privacy ?? [], trackers = app.changes?.trackers ?? []
                set(id, .held(privacy.isEmpty
                    ? String(localized: "Has new trackers from \(trackers.formatted(.list(type: .and))). Open it in the library to go on.")
                    : String(localized: "Can now ask for \(privacy.map(translated).formatted(.list(type: .and))). Open it in the library to go on.")))
                continue
            }
            // iOS only takes requests to install from the app that's open, and one at a time.
            while !isStopped, UIApplication.shared.applicationState != .active || model.installer.isBusy { try? await Task.sleep(for: .milliseconds(300)) }
            if isStopped { set(id, .skipped); break }
            do {
                try await model.install(id)
                set(id, await outcome(of: id, model))
            } catch {
                set(id, .failed(error.said))
            }
            // A moment for iOS to put its own things away.
            try? await Task.sleep(for: .seconds(1))
            if model.installer.step(for: id)?.isFinished == true { model.installer.finish() }
        }
        for item in items where item.state == .waiting { set(item.id, .skipped) }
    }

    private func outcome(of id: UUID, _ model: AppModel) async -> State {
        while true {
            switch model.installer.step(for: id) {
            case .sent, .installed: return .sent
            case .failed(let message): return .failed(message)
            case nil: return .skipped
            default: try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    private func set(_ id: UUID, _ state: State) {
        guard let index = items.lastIndex(where: { $0.id == id }) else { return }
        items[index].state = state
        onChange()
    }
}
