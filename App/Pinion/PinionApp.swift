import SwiftUI

@main
struct PinionApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                #if DEBUG
                .task { await SelfCheck.runIfWanted(model) }
                #endif
        }
    }
}
