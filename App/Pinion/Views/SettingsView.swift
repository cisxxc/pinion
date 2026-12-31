import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Installer.compatibleKey) private var isCompatible = false
    @State private var isImporting = false

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.settingsPath) {
            Form {
                Section {
                    NavigationLink(value: AppModel.SettingsRoute.appearance) { Label("Appearance", systemImage: "paintpalette") }
                    NavigationLink(value: AppModel.SettingsRoute.own) {
                        LabeledContent { Text(model.own.version.map { "\($0.version) is available" } ?? OwnUpdate.currentVersion) } label: {
                            Label("Pinion", systemImage: "arrow.down.app")
                        }
                    }
                }
                Section("Signing") {
                    NavigationLink(value: AppModel.SettingsRoute.certificates) {
                        LabeledContent { Text(model.certificates.all.count, format: .number) } label: {
                            Label("Certificates", systemImage: "person.text.rectangle")
                        }
                    }
                }
                Section {
                    NavigationLink { LocalCertificateView() } label: {
                        LabeledContent { Text(model.localCertificate.isTrusted ? "Allowed" : "Not set up") } label: {
                            Label("Local Installs", systemImage: "checkmark.shield")
                        }
                    }
                    Toggle(isOn: $isCompatible) { Label("Compatible Installs", systemImage: "tortoise") }
                } header: {
                    Text("Installing")
                } footer: {
                    Text("Compatible Installs is slower. Turn it on if iOS asks to install an app, but the app never appears.")
                }
                Section {
                    NavigationLink(value: AppModel.SettingsRoute.notifications) {
                        LabeledContent { Text(model.alerts.isAllowed ? "On" : "Off") } label: { Label("Notifications", systemImage: "bell.badge") }
                    }
                }
                Section {
                    NavigationLink(value: AppModel.SettingsRoute.export) { Label("Export", systemImage: "square.and.arrow.up") }
                    Button { isImporting = true } label: { Label("Import", systemImage: "square.and.arrow.down") }.tint(.primary)
                } header: {
                    Text("Backup")
                } footer: {
                    Text("Moves everything to another device, or brings it back after reinstalling Pinion.")
                }
                Section("GitHub") {
                    NavigationLink { GitHubAccessView() } label: { Label("GitHub Access", systemImage: "key") }
                }
                Section("Help") {
                    NavigationLink { LogView() } label: { Label("Last Install", systemImage: "text.alignleft") }
                }
                Section {
                    NavigationLink(value: AppModel.SettingsRoute.about) { Label("About", systemImage: "info.circle") }
                }
            }
            .navigationTitle("Settings")
            .filePicker(isPresented: $isImporting) { model.open($0) }
            .navigationDestination(for: AppModel.SettingsRoute.self) { route in
                switch route {
                case .appearance: AppearanceView()
                case .own: OwnUpdateView()
                case .export: ExportView()
                case .about: AboutView()
                case .notifications: NotificationsView()
                case .certificates: CertificatesView()
                }
            }
        }
    }
}

struct LogView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let log = model.installer.log
        List(Array(log.enumerated()), id: \.offset) { _, line in
            Text(line).font(.footnote.monospaced()).textSelection(.enabled)
        }
        .overlay {
            if log.isEmpty { ContentUnavailableView("Nothing Yet", systemImage: "text.alignleft", description: Text("What happens during an install shows up here.")) }
        }
        .navigationTitle("Last Install")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if !log.isEmpty { ShareLink(item: log.joined(separator: "\n")) } }
    }
}

/// The terms of the code by others that comes with Pinion, which ask to be passed on with it.
struct AcknowledgementsView: View {
    var body: some View {
        ScrollView {
            Text(Bundle.main.url(forResource: "Acknowledgements", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")
                .font(.footnote).textSelection(.enabled).padding()
        }
        .navigationTitle("Acknowledgements")
        .navigationBarTitleDisplayMode(.inline)
    }
}
