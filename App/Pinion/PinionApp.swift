import SwiftUI

@main
struct PinionApp: App {
    @State private var model = ProofModel()

    var body: some Scene {
        WindowGroup {
            ProofView(model: model)
                #if DEBUG
                .task { if SelfCheck.isWanted { await SelfCheck.run() } }
                #endif
        }
    }
}
