import SwiftUI

@main
struct PinionApp: App {
    @State private var model = AppModel.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                #if DEBUG
                .task { await SelfCheck.runIfWanted(model) }
                #endif
        }
        .backgroundTask(.appRefresh(UpdateAlerts.taskID)) { await model.checkInBackground() }
        .backgroundTask(.urlSession(Downloads.sessionID)) { await model.downloads.settle() }
    }
}
