import ActivityKit
import Foundation
import UIKit

/// Keeps the Lock Screen and Dynamic Island up to date with downloads and installs.
@MainActor
final class LiveProgress {
    typealias State = PinionActivity.ContentState

    /// The extension that draws it may have been left out when Pinion was signed.
    private static let isPossible: Bool = {
        let plugIns = Bundle.main.builtInPlugInsURL.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? []
        return plugIns.contains("PinionLive.appex")
    }()

    /// One may still be there from before Pinion was closed.
    private var activity = Activity<PinionActivity>.activities.first?.id
    /// Everything that's been downloading since it began, so that it can say how many are done.
    private var seen: Set<UUID> = []
    private var began: (date: Date, fraction: Double)?
    private var lastSent = Date.distantPast

    private var next: State?
    private var ends = false
    private var isSending = false

    /// - Parameter isProgress: Nothing has happened but a bar moving on, which doesn't have to be shown every time.
    func update(_ model: AppModel, isProgress: Bool = false) {
        guard Self.isPossible else { return }
        if isProgress, lastSent.timeIntervalSinceNow > -1.5 { return }
        lastSent = .now
        guard let state = state(model) else {
            seen = []
            began = nil
            if activity != nil { send(nil) }
            return
        }
        if activity == nil {
            // iOS only allows this while Pinion is open.
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            let accent = Appearance.shared.accent
            activity = try? Activity.request(
                attributes: PinionActivity(red: accent.red, green: accent.green, blue: accent.blue),
                content: ActivityContent(state: state, staleDate: nil)
            ).id
        } else {
            send(state)
        }
    }

    /// Says how things stand as Pinion goes to the background, which is the last chance to for a while.
    func wentAway(_ model: AppModel) {
        guard Self.isPossible else { return }
        let task = UIApplication.shared.beginBackgroundTask()
        update(model)
        Task {
            while isSending { try? await Task.sleep(for: .milliseconds(100)) }
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    private func state(_ model: AppModel) -> State? {
        let isAway = UIApplication.shared.applicationState == .background
        let queue = model.queue
        if queue.isRunning, let index = queue.items.lastIndex(where: { $0.state == .active }) {
            let name = model.library[queue.items[index].id]?.name ?? String(localized: "an app")
            return State(
                kind: .installing, title: String(localized: "Installing \(name)"), detail: isAway ? String(localized: "Open Pinion to carry on") : model.installer.isDirect ? String(localized: "There’s nothing to tap") : String(localized: "Tap Install when iOS asks"),
                number: index + 1, total: queue.items.count, fraction: Double(index) / Double(queue.items.count)
            )
        }

        let active = model.downloads.items.filter { $0.isActive && $0.request.isAhead != true }
        if !active.isEmpty {
            seen.formUnion(active.map(\.id))
            let done = seen.count - active.count
            let parts = active.reduce(0.0) { sum, item in
                switch item.state {
                case .downloading(let fraction): sum + (fraction ?? 0)
                default: sum + 1
                }
            }
            let fraction = (Double(done) + parts) / Double(seen.count)
            // More was added, so what it went by before doesn't count any more.
            if began.map({ fraction < $0.fraction }) ?? true { began = (.now, fraction) }
            var state = State(
                kind: .downloading, title: active.count == 1 ? String(localized: "Downloading \(active[0].request.name)") : String(localized: "Downloading \(active.count) Apps"),
                detail: active.count == 1 ? String(localized: "From \(active[0].request.url.host() ?? "")") : active.map(\.request.name).formatted(.list(type: .and)),
                number: min(done + 1, seen.count), total: seen.count, fraction: fraction
            )
            if let began, case let elapsed = -began.date.timeIntervalSinceNow, elapsed > 2, fraction - began.fraction > 0.01, fraction < 1 {
                let speed = (fraction - began.fraction) / elapsed
                state.ends = .now + min((1 - fraction) / speed, 7200)
                state.began = .now - fraction / speed
            }
            return state
        }

        let ready = model.readyCount
        guard ready > 0, isAway else { return nil }
        return State(kind: .ready, title: ready == 1 ? String(localized: "Ready to Install") : String(localized: "\(ready) Apps Are Ready"), detail: String(localized: "Tap to install"), number: ready, total: ready, fraction: 1)
    }

    /// One after the other, as they'd overtake each other otherwise. Only the newest matters.
    private func send(_ state: State?) {
        next = state
        ends = state == nil
        guard !isSending, let id = activity else { return }
        isSending = true
        Task {
            while next != nil || ends {
                if let state = next {
                    next = nil
                    await Self.show(state, in: id)
                } else {
                    ends = false
                    activity = nil
                    await Self.end(id)
                }
            }
            isSending = false
        }
    }

    @concurrent
    private nonisolated static func show(_ state: State, in id: String) async {
        for activity in Activity<PinionActivity>.activities where activity.id == id {
            await activity.update(ActivityContent(state: state, staleDate: state.ends.map { $0 + 60 }))
        }
    }

    @concurrent
    private nonisolated static func end(_ id: String) async {
        for activity in Activity<PinionActivity>.activities where activity.id == id { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}
