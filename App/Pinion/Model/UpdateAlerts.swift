import BackgroundTasks
import Foundation
import Observation
import PinionSigner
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
    /// Gets the identifier of the notification that was tapped.
    @ObservationIgnored var onOpen: (String) -> Void = { _ in }

    /// What came of each time iOS let Pinion check in the background, the newest first.
    struct BackgroundCheck: Codable, Identifiable {
        var id = UUID()
        var date = Date.now
        // Stays like this if iOS stops it halfway.
        var result = "iOS stopped it early"
    }

    private(set) var history: [BackgroundCheck] = UserDefaults.standard.data(forKey: "backgroundChecks")
        .flatMap { try? JSONDecoder().decode([BackgroundCheck].self, from: $0) } ?? []

    func begin() -> UUID {
        let check = BackgroundCheck()
        history = Array(([check] + history).prefix(10))
        keepHistory()
        return check.id
    }

    func end(_ id: UUID, _ result: String) {
        guard let index = history.firstIndex(where: { $0.id == id }) else { return }
        history[index].result = result
        keepHistory()
    }

    private func keepHistory() { UserDefaults.standard.set(try? JSONEncoder().encode(history), forKey: "backgroundChecks") }

    static let remindersKey = "remindsAboutCertificates"
    static var remindsAboutCertificates: Bool { UserDefaults.standard.object(forKey: remindersKey) as? Bool ?? true }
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
        guard Self.isEnabled || Self.remindsAboutCertificates || DownloadsAhead.current != .off else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskID) }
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
        guard !isSeen, Self.isEnabled, !now.isSubset(of: known), let first = items.first else {
            UserDefaults.standard.set(Array(now), forKey: Self.knownKey)
            return false
        }

        let content = UNMutableNotificationContent()
        if items.count == 1 {
            content.title = String(localized: "\(first.name) \(first.version.version) is available")
            content.body = first.version.notes.map { String($0.prefix(300)) } ?? String(localized: "Tap to update.")
        } else {
            content.title = String(localized: "\(items.count) updates are available")
            content.body = items.map(\.name).formatted(.list(type: .and))
        }
        // The same identifier each time, so there's never more than one.
        guard await send("updates", content) else { return false }
        // Only now, so that one that couldn't be sent is tried again.
        UserDefaults.standard.set(Array(now), forKey: Self.knownKey)
        return true
    }

    private func send(_ identifier: String, _ content: UNMutableNotificationContent, at trigger: UNNotificationTrigger? = nil) async -> Bool {
        content.sound = .default
        do {
            try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
            return true
        } catch {
            return false
        }
    }

    func sendTest() async -> Bool {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Notifications work")
        content.body = String(localized: "This is how Pinion will tell you about updates.")
        return await send("test", content)
    }

    // MARK: Certificates

    /// Sets the reminders for when certificates end. iOS shows them by itself, whether Pinion runs or not.
    /// - Parameters:
    ///   - leftovers: How many installed apps end on a day, for ones whose certificate isn't here any more.
    ///   - weekly: The apps from a free account that end on a day.
    func remind(about certificates: [SavedCertificate], leftovers: [Date: Int] = [:], weekly: [Date: [String]] = [:]) async {
        let center = UNUserNotificationCenter.current()
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("certificate-") }
        center.removePendingNotificationRequests(withIdentifiers: old)
        guard Self.remindsAboutCertificates else { return }
        for (date, count) in leftovers {
            for reminder in ExpiryReminder.all(before: date) {
                let content = UNMutableNotificationContent()
                content.title = reminder.days == 1 ? String(localized: "Some apps stop opening tomorrow") : String(localized: "Some apps stop opening in \(reminder.days) days")
                content.body = String(localized: "They use a certificate that isn’t in Pinion any more. Apps to sign again: \(count)")
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.date)
                _ = await send("certificate-left-\(Int(date.timeIntervalSince1970))-\(reminder.days)", content, at: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
            }
        }
        for (date, names) in weekly {
            for reminder in ExpiryReminder.all(before: date, isShort: true) {
                let content = UNMutableNotificationContent()
                content.title = reminder.days == 1 ? String(localized: "Sign your apps again by tomorrow") : String(localized: "Sign your apps again in the next two days")
                content.body = String(localized: "Their week is nearly over: \(names.formatted(.list(type: .and)))")
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.date)
                _ = await send("certificate-week-\(Int(date.timeIntervalSince1970))-\(reminder.days)", content, at: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
            }
        }
        for certificate in certificates {
            for reminder in ExpiryReminder.all(before: certificate.expires) {
                let content = UNMutableNotificationContent()
                content.title = reminder.days == 1 ? String(localized: "Your certificate ends tomorrow") : String(localized: "Your certificate ends in \(reminder.days) days")
                content.body = String(localized: "Apps signed with \(certificate.profile.name) stop opening on \(certificate.expires.formatted(date: .long, time: .omitted)). Add a new one, and sign them again.")
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.date)
                _ = await send("certificate-\(certificate.id)-\(reminder.days)", content, at: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
            }
        }
    }

    func tellRevoked(_ certificates: [SavedCertificate]) async {
        guard Self.remindsAboutCertificates else { return }
        for certificate in certificates {
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Apple has revoked a certificate")
            content.body = String(localized: "Apps signed with \(certificate.profile.name) may stop opening. Sign them again with another one.")
            _ = await send("certificate-revoked-\(certificate.id)", content)
        }
    }

    func tellReady(_ names: [String]) async {
        let content = UNMutableNotificationContent()
        if names.count == 1 {
            content.title = String(localized: "\(names[0]) is ready to install")
            content.body = String(localized: "Tap to sign and install it.")
        } else {
            content.title = String(localized: "\(names.count) apps are ready to install")
            content.body = names.formatted(.list(type: .and))
        }
        _ = await send("ready", content)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let identifier = response.notification.request.identifier
        Task { @MainActor in onOpen(identifier) }
        completionHandler()
    }

    /// While Pinion is open, everything's on screen already. The test is the one to be seen anyway.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(["test", "certificate-"].contains { notification.request.identifier.hasPrefix($0) } ? [.banner, .list, .sound] : [])
    }
}
