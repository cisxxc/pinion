import BackgroundTasks
import Foundation
import Observation
import PinionSources
import UserNotifications

struct AppUpdate: Identifiable {
    let app: LibraryApp
    let listing: SourceApp
    let version: SourceVersion
    var id: UUID { app.id }
}

/// Tells people about updates, once for each, in a single notification.
@MainActor @Observable
final class UpdateAlerts: NSObject, UNUserNotificationCenterDelegate {
    static let taskID = "io.github.cisxxc.pinion.updates"
    static let enabledKey = "notifiesAboutUpdates"
    static let knownKey = "knownUpdates"

    private(set) var isAllowed = false
    @ObservationIgnored var onOpen: () -> Void = {}

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func check() async {
        isAllowed = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized
    }

    /// iOS only shows the question once.
    func ask() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        await check()
    }

    /// iOS decides when this really happens, going by how often Pinion is opened.
    func schedule() {
        guard Self.isEnabled else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskID) }
        let request = BGAppRefreshTaskRequest(identifier: Self.taskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 3 * 3600)
        BGTaskScheduler.shared.submitTaskRequest(request) { @Sendable _ in }
    }

    /// - Parameter isSeen: They're on screen already, so there's no need for a notification.
    /// - Returns: Whether there was anything new to tell.
    @discardableResult
    func tell(_ updates: [AppUpdate], own: SourceVersion? = nil, isSeen: Bool) async -> Bool {
        var items = updates.filter { $0.app.isMuted != true }.map { (key: "\($0.app.id)", name: $0.app.name, version: $0.version) }
        if let own { items.append((key: "pinion", name: "Pinion", version: own)) }
        let now = Set(items.map { "\($0.key)|\($0.version.id)" })
        let known = Set(UserDefaults.standard.stringArray(forKey: Self.knownKey) ?? [])
        UserDefaults.standard.set(Array(now), forKey: Self.knownKey)
        guard !isSeen, Self.isEnabled, !now.isSubset(of: known), let first = items.first else { return false }

        let content = UNMutableNotificationContent()
        if items.count == 1 {
            content.title = "\(first.name) \(first.version.version) is available"
            content.body = first.version.notes.map { String($0.prefix(300)) } ?? "Tap to update."
        } else {
            content.title = "\(items.count) updates are available"
            content.body = items.map(\.name).formatted(.list(type: .and))
        }
        content.sound = .default
        // The same identifier each time, so there's never more than one.
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "updates", content: content, trigger: nil))
        return true
    }

    func tellReady(_ name: String) async {
        let content = UNMutableNotificationContent()
        content.title = "\(name) is ready to install"
        content.body = "Tap to sign and install it."
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "ready", content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in onOpen() }
        completionHandler()
    }
}
