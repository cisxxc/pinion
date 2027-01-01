import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.settingsPath) {
            Form {
                Section {
                    NavigationLink(value: AppModel.SettingsRoute.about) { PinionCard() }
                }
                Section("Signing") {
                    NavigationLink(value: AppModel.SettingsRoute.certificates) {
                        LabeledContent { Text(model.certificates.all.count, format: .number) } label: {
                            Label("Certificates", systemImage: "person.text.rectangle")
                        }
                    }
                    NavigationLink(value: AppModel.SettingsRoute.account) {
                        LabeledContent { if let account = model.accounts.account { Text(account.isFree ? "Free" : "On") } } label: { Label("Apple Account", systemImage: "person.crop.circle") }
                    }
                    NavigationLink(value: AppModel.SettingsRoute.connection) { Label("VPN Connection", systemImage: "network") }
                    NavigationLink { SigningDefaultsView() } label: { Label("Signing Defaults", systemImage: "slider.horizontal.3") }
                    NavigationLink { LiveContainerView() } label: { Label("LiveContainer", systemImage: "square.stack.3d.up") }
                }
                Section("Apps") {
                    NavigationLink(value: AppModel.SettingsRoute.installing) { Label("Installing", systemImage: "square.and.arrow.down.on.square") }
                    NavigationLink(value: AppModel.SettingsRoute.updates) { Label("Updates and Storage", systemImage: "arrow.down.circle.dotted") }
                }
                Section("On This iPhone") {
                    NavigationLink(value: AppModel.SettingsRoute.appearance) { Label("Appearance and Language", systemImage: "paintpalette") }
                    NavigationLink(value: AppModel.SettingsRoute.notifications) {
                        LabeledContent { Text(model.alerts.isAllowed ? "On" : "Off") } label: { Label("Notifications", systemImage: "bell.badge") }
                    }
                    NavigationLink(value: AppModel.SettingsRoute.shortcuts) { Label("Shortcuts", systemImage: "square.2.layers.3d") }
                    NavigationLink { PrivacyView() } label: { Label("Privacy and Access", systemImage: "lock") }
                }
                Section {
                    NavigationLink { BackupSettingsView() } label: { Label("Backup", systemImage: "clock.arrow.2.circlepath") }
                    NavigationLink(value: AppModel.SettingsRoute.help) { Label("Help", systemImage: "questionmark.circle") }
                }
            }
            .navigationTitle("Settings")
            .navigationDestination(for: AppModel.SettingsRoute.self) { route in
                switch route {
                case .appearance: AppearanceView()
                case .export: Locked { ExportView() }
                case .about: AboutView()
                case .notifications: NotificationsView()
                case .certificates: Locked { CertificatesView() }
                case .account: Locked { AccountView() }
                case .vpn: AutomaticVPNView()
                case .connection: VPNView()
                case .installing: InstallingView()
                case .updates: UpdatesAndStorageView()
                case .shortcuts: ShortcutsView()
                case .help: HelpView()
                #if DEBUG
                case .guide: AccountGuideView()
                case .container: LiveContainerView()
                case .report: ProblemReportView()
                case .picture(let name): Pictures.page(name)
                case .places: SamplePlaces()
                #endif
                }
            }
        }
    }
}

#if DEBUG
private struct SamplePlaces: View {
    private let apps: [AppModel.FreeApp] = [
        .init(id: "a", name: "LiveContainer", app: nil, expires: .now.addingTimeInterval(450_000), isPinion: false),
        .init(id: "b", name: "Pinion", app: nil, expires: .now.addingTimeInterval(190_000), isPinion: true),
        .init(id: "c", name: "YouTube", app: nil, expires: .now.addingTimeInterval(43_000), isPinion: false),
    ]

    var body: some View {
        List {
            FreeAppsSection(apps: apps)
            Section { RenewButton() }
        }
    }
}
#endif

/// Leads to everything about Pinion itself, and says so when there's a new version.
private struct PinionCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 14) {
            Image("Preview\(Appearance.shared.icon.rawValue)")
                .resizable()
                .frame(width: 56, height: 56)
                .clipShape(.rect(cornerRadius: 13, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Pinion").font(.title3.bold())
                if let version = model.own.version {
                    Text("\(version.shown) is available").font(.subheadline.weight(.semibold)).foregroundStyle(Color.pinion)
                } else {
                    Text("Version \(OwnUpdate.currentName)").font(.subheadline).foregroundStyle(.secondary)
                }
                Text("Updates and about").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct LogView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let log = model.installer.log + (model.crashes.last.isEmpty ? [] : [""] + model.crashes.last)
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
