import SwiftUI

@main
struct PinionApp: App {
    @State private var model = ProofModel()

    var body: some Scene {
        WindowGroup { ProofView(model: model) }
    }
}
