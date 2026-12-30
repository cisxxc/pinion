import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var selection = Page.library

    enum Page { case library, settings }

    var body: some View {
        @Bindable var model = model
        TabView(selection: $selection) {
            Tab("Library", systemImage: "square.grid.2x2", value: .library) { LibraryView() }
            Tab("Settings", systemImage: "gearshape", value: .settings) { SettingsView() }
        }
        .tabViewStyle(.sidebarAdaptable)
        .sheet(item: $model.signing) { SigningSheet(app: $0) }
        .sheet(item: $model.newCertificate) { NewCertificateView(certificate: $0) }
        .alert("Couldn’t Do That", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.problem ?? "")
        }
        .onOpenURL { model.open($0) }
        // Coming back from Settings, where the certificate is trusted.
        .onChange(of: phase) { if phase == .active { model.localCertificate.check() } }
    }
}
