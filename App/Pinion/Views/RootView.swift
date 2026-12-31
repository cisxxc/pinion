import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.page) {
            Tab("Sources", systemImage: "globe", value: .sources) { SourcesView() }
            Tab("Library", systemImage: "square.grid.2x2", value: .library) { LibraryView() }
                .badge(model.updates.count + model.library.apps.count(where: \.awaitsInstall))
            Tab("Mods", systemImage: "puzzlepiece.extension", value: .mods) { ModsView() }
            Tab("Settings", systemImage: "gearshape", value: .settings) { SettingsView() }
                .badge(model.own.version == nil ? 0 : 1)
        }
        .tabViewStyle(.sidebarAdaptable)
        .tint(Color.pinion)
        .onAppear { Appearance.shared.apply() }
        .sheet(item: $model.sheet) { sheet in
            Group {
                switch sheet {
                case .signing(let app, let installs): SigningSheet(app: app, installs: installs)
                case .newSource: NewSourceView()
                case .sourceLibrary: SourceLibraryView()
                case .newCertificate: NewCertificateView()
                case .backup(let url): ImportView(url: url)
                case .queue: QueueView()
                case .certificate(let id): CertificateView(id: id)
                case .link(let link): LinkView(link: link)
                case .compare(let update): CompareView(update: update)
                case .export(let ids): AppExportView(ids: ids)
                case .resign(let certificate, let only): ResignView(certificateID: certificate, only: only)
                }
            }
            .tint(Color.pinion)
        }
        .alert("Couldn’t Do That", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.problem ?? "")
        }
        .onOpenURL { model.open($0) }
        .onChange(of: model.certificates.all.map(\.id)) { Task { await model.remind() } }
        .onChange(of: phase, initial: true) {
            switch phase {
            case .active: Task { await model.becameActive() }
            case .background:
                model.alerts.schedule()
                model.live.wentAway(model)
                model.tellWidget()
                PinionLock.shared.close()
            default: break
            }
        }
    }
}
