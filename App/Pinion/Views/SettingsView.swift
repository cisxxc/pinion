import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Installer.compatibleKey) private var isCompatible = false
    @AppStorage(Library.keepsPreviousKey) private var keepsPrevious = true
    @AppStorage(DownloadsAhead.key) private var ahead = DownloadsAhead.wiFi
    @State private var isImporting = false

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.settingsPath) {
            Form {
                Section {
                    NavigationLink(value: AppModel.SettingsRoute.about) { PinionCard() }
                }
                Section {
                    NavigationLink(value: AppModel.SettingsRoute.appearance) { Label("Appearance", systemImage: "paintpalette") }
                }
                Section {
                    NavigationLink(value: AppModel.SettingsRoute.certificates) {
                        LabeledContent { Text(model.certificates.all.count, format: .number) } label: {
                            Label("Certificates", systemImage: "person.text.rectangle")
                        }
                    }
                    NavigationLink(value: AppModel.SettingsRoute.account) {
                        LabeledContent { if let account = model.accounts.account { Text(account.isFree ? "Free" : "On") } } label: { Label("Apple Account", systemImage: "person.crop.circle") }
                    }
                    NavigationLink { LiveContainerView() } label: { Label("LiveContainer", systemImage: "square.stack.3d.up") }
                    NavigationLink { SigningDefaultsView() } label: { Label("Signing Defaults", systemImage: "slider.horizontal.3") }
                } header: {
                    Text("Signing")
                } footer: {
                    Text("Signing Defaults are the options that new apps start with, PPQ Protection included.")
                }
                Section {
                    Picker(selection: $ahead) {
                        Text("Off").tag(DownloadsAhead.off)
                        Text("On Wi-Fi").tag(DownloadsAhead.wiFi)
                        Text("Always").tag(DownloadsAhead.always)
                    } label: {
                        Label("Download Updates Ahead", systemImage: "arrow.down.circle.dotted")
                    }
                } footer: {
                    Text("Updates for apps you’ve installed download in the background, so all that’s left is to tap Install. iOS decides when.")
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
                    Toggle(isOn: $keepsPrevious) { Label("Keep Previous Versions", systemImage: "clock.arrow.circlepath") }
                        .onChange(of: keepsPrevious) {
                            if !keepsPrevious { model.library.apps.filter { $0.previous != nil }.forEach { model.library.forgetPrevious($0.id) } }
                        }
                    NavigationLink { StorageView() } label: { Label("Storage", systemImage: "internaldrive") }
                } footer: {
                    Text("When an app is updated, the version before stays, so you can go back to it.")
                }
                Section {
                    NavigationLink(value: AppModel.SettingsRoute.notifications) {
                        LabeledContent { Text(model.alerts.isAllowed ? "On" : "Off") } label: { Label("Notifications", systemImage: "bell.badge") }
                    }
                }
                Section {
                    NavigationLink(value: AppModel.SettingsRoute.export) { Label("Export", systemImage: "square.and.arrow.up") }
                    NavigationLink { Locked { AutomaticBackupsView() } } label: {
                        LabeledContent { Text(model.backups.isOn ? "On" : "Off") } label: { Label("Automatic Backups", systemImage: "clock.arrow.2.circlepath") }
                    }
                    Button { isImporting = true } label: { Label("Import", systemImage: "square.and.arrow.down") }.tint(.primary)
                } header: {
                    Text("Backup")
                } footer: {
                    Text("Moves everything to another device, or brings it back after reinstalling Pinion.")
                }
                Section {
                    let lock = PinionLock.shared
                    Toggle(isOn: Binding(get: { lock.isOn }, set: { isOn in Task { await lock.turn(on: isOn) } })) { Label("Lock With \(lock.name)", systemImage: "lock") }
                    Button { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } } label: { Label("Language", systemImage: "character.bubble") }.tint(.primary)
                } footer: {
                    Text("The lock keeps certificates, exports and your GitHub token out of sight. Signing still works without it.")
                }
                Section("GitHub") {
                    NavigationLink { Locked { GitHubAccessView() } } label: { Label("GitHub Access", systemImage: "key") }
                }
                Section("Help") {
                    NavigationLink { LogView() } label: { Label("Last Install", systemImage: "text.alignleft") }
                    NavigationLink { HistoryView() } label: { Label("Install History", systemImage: "clock") }
                    NavigationLink { ProblemReportView() } label: { Label("Report a Problem", systemImage: "ladybug") }
                }
            }
            .navigationTitle("Settings")
            .filePicker(isPresented: $isImporting, for: .backup) { model.open($0) }
            .navigationDestination(for: AppModel.SettingsRoute.self) { route in
                switch route {
                case .appearance: AppearanceView()
                case .export: Locked { ExportView() }
                case .about: AboutView()
                case .notifications: NotificationsView()
                case .certificates: Locked { CertificatesView() }
                case .account: Locked { AccountView() }
                case .vpn: AutomaticVPNView()
                #if DEBUG
                case .guide: AccountGuideView()
                case .container: LiveContainerView()
                case .report: ProblemReportView()
                case .places:
                    List {
                        FreeAppsSection(apps: [
                            .init(id: "a", name: "LiveContainer", app: nil, expires: .now + 5.2 * 86400, isPinion: false),
                            .init(id: "b", name: "Pinion", app: nil, expires: .now + 2.2 * 86400, isPinion: true),
                            .init(id: "c", name: "YouTube", app: nil, expires: .now + 0.5 * 86400, isPinion: false),
                        ])
                        Section { RenewButton() }
                    }
                #endif
                }
            }
        }
    }
}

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
                    Text("\(version.version) is available").font(.subheadline.weight(.semibold)).foregroundStyle(Color.pinion)
                } else {
                    Text("Version \(OwnUpdate.currentVersion)").font(.subheadline).foregroundStyle(.secondary)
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
