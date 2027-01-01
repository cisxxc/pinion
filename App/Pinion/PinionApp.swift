import SwiftUI

@main
struct PinionApp: App {
    @State private var model = AppModel.shared

    init() {
        // Room for the icons of a few big sources. iOS gives much less by itself, so they'd load again on each scroll.
        URLCache.shared = URLCache(memoryCapacity: 32 << 20, diskCapacity: 200 << 20)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                #if DEBUG
                .task { await SelfCheck.runIfWanted(model); await Pictures.runIfWanted(model) }
                #endif
        }
        .backgroundTask(.appRefresh(UpdateAlerts.taskID)) { await model.checkInBackground() }
        .backgroundTask(.urlSession(Downloads.sessionID)) { await model.downloads.settle() }
    }
}
