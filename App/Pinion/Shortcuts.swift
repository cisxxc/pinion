import AppIntents

struct CheckForUpdates: AppIntent {
    static let title: LocalizedStringResource = "Check for App Updates"
    static let description = IntentDescription("Checks your sources, and gives how many of your apps have an update.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let model = AppModel.shared
        await model.refresh()
        let names = model.updates.map(\.app.name) + (model.own.version == nil ? [] : ["Pinion"])
        let said = switch names.count {
        case 0: String(localized: "Everything’s up to date.")
        case 1: String(localized: "\(names[0]) has an update.")
        default: String(localized: "\(names.count) apps have updates: \(names.formatted(.list(type: .and))).")
        }
        return .result(value: names.count, dialog: "\(said)")
    }
}

struct UpdateAllApps: AppIntent {
    static let title: LocalizedStringResource = "Update All Apps"
    static let description = IntentDescription("Opens Pinion, downloads every update, and installs them one after the other. iOS asks you about each one.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = AppModel.shared
        await model.refresh()
        let updates = model.updates
        guard !updates.isEmpty else { return .result(dialog: "Everything’s up to date.") }
        model.page = .library
        model.updateAll(updates)
        return .result(dialog: "Updating \(updates.map(\.app.name).formatted(.list(type: .and))).")
    }
}

struct PinionShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CheckForUpdates(), phrases: ["Check for updates in \(.applicationName)"], shortTitle: "Check for Updates", systemImageName: "arrow.clockwise")
        AppShortcut(intent: UpdateAllApps(), phrases: ["Update all apps in \(.applicationName)"], shortTitle: "Update All", systemImageName: "square.and.arrow.down.on.square")
    }
}
