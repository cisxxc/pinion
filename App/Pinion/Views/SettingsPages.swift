import AppIntents
import SwiftUI

// The pages that Settings leads to and that are only made of a few settings each.

struct InstallingView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Installer.compatibleKey) private var isCompatible = false

    var body: some View {
        Form {
            Section {
                NavigationLink { LocalCertificateView() } label: {
                    LabeledContent { Text(model.localCertificate.isTrusted ? "Allowed" : "Not set up") } label: {
                        Label("Local Installs", systemImage: "checkmark.shield")
                    }
                }
            }
            Section {
                Toggle(isOn: $isCompatible) { Label("Compatible Installs", systemImage: "tortoise") }
            } footer: {
                Text("Compatible Installs is slower. Turn it on if iOS asks to install an app, but the app never appears.")
            }
        }
        .navigationTitle("Installing")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct UpdatesAndStorageView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Library.keepsPreviousKey) private var keepsPrevious = true
    @AppStorage(DownloadsAhead.key) private var ahead = DownloadsAhead.wiFi

    var body: some View {
        Form {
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
                Toggle(isOn: $keepsPrevious) { Label("Keep Previous Versions", systemImage: "clock.arrow.circlepath") }
                    .onChange(of: keepsPrevious) {
                        if !keepsPrevious { model.library.apps.filter { $0.previous != nil }.forEach { model.library.forgetPrevious($0.id) } }
                    }
            } footer: {
                Text("When an app is updated, the version before stays, so you can go back to it.")
            }
            Section {
                NavigationLink { StorageView() } label: { Label("Storage", systemImage: "internaldrive") }
            }
        }
        .navigationTitle("Updates and Storage")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct PrivacyView: View {
    var body: some View {
        Form {
            Section {
                let lock = PinionLock.shared
                Toggle(isOn: Binding(get: { lock.isOn }, set: { isOn in Task { await lock.turn(on: isOn) } })) { Label("Lock With \(lock.name)", systemImage: "lock") }
            } footer: {
                Text("The lock keeps certificates, exports and your GitHub token out of sight. Signing still works without it.")
            }
            Section {
                NavigationLink { Locked { GitHubAccessView() } } label: { Label("GitHub Access", systemImage: "key") }
            }
        }
        .navigationTitle("Privacy and Access")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct BackupSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var isImporting = false

    var body: some View {
        Form {
            Section {
                NavigationLink(value: AppModel.SettingsRoute.export) { Label("Export", systemImage: "square.and.arrow.up") }
                Button { isImporting = true } label: { Label("Import", systemImage: "square.and.arrow.down") }.tint(.primary)
            } footer: {
                Text("Moves everything to another device, or brings it back after reinstalling Pinion.")
            }
            Section {
                NavigationLink { Locked { AutomaticBackupsView() } } label: {
                    LabeledContent { Text(model.backups.isOn ? "On" : "Off") } label: { Label("Automatic Backups", systemImage: "clock.arrow.2.circlepath") }
                }
            }
        }
        .navigationTitle("Backup")
        .navigationBarTitleDisplayMode(.inline)
        .filePicker(isPresented: $isImporting, for: .backup) { model.open($0) }
    }
}

struct HelpView: View {
    var body: some View {
        Form {
            Section {
                WebLink(title: "Guides with Pictures", image: "book", url: AboutView.website.appending(path: "guides/"))
                WebLink(title: "Something Isn’t Working", image: "questionmark.bubble", url: AboutView.website.appending(path: "help.html"))
            } footer: {
                Text("These are on Pinion’s website, in English.")
            }
            Section {
                NavigationLink { LogView() } label: { Label("Last Install", systemImage: "text.alignleft") }
                NavigationLink { HistoryView() } label: { Label("Install History", systemImage: "clock") }
            }
            Section {
                NavigationLink { ProblemReportView() } label: { Label("Report a Problem", systemImage: "ladybug") }
            }
        }
        .navigationTitle("Help")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What the Shortcuts app gets from Pinion by itself, as people don't tend to look for it there.
struct ShortcutsView: View {
    var body: some View {
        List {
            Section {
                ShortcutsLink().frame(maxWidth: .infinity)
            } footer: {
                Text("These are in the Shortcuts app already, so there’s nothing to import. You can also use them with Siri, on the Home Screen and in automations.")
            }
            .listRowBackground(Color.clear)
            Section {
                row("Check for Updates", "arrow.clockwise", "Checks your sources, and gives how many of your apps have an update.")
                row("Update All", "square.and.arrow.down.on.square", "Opens Pinion, downloads every update, and installs them one after the other. iOS asks you about each one.")
                row("Renew Apps", "calendar.badge.clock", "Gives apps from a free account another week if they have less than five days left. The VPN has to be on, and the iPhone unlocked.")
            }
            Section {
                AddShortcutLink()
                NavigationLink { AutomaticVPNView() } label: { Label("Show Me How", systemImage: "list.number") }
            } header: {
                Text("Turn the VPN On by Itself")
            } footer: {
                Text("Connects the VPN whenever you open Pinion. You choose the VPN once, and turn the automation on.")
            }
        }
        .navigationTitle("Shortcuts")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: LocalizedStringKey, _ image: String, _ text: LocalizedStringKey) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(text).font(.footnote).foregroundStyle(.secondary)
            }
        } icon: { Image(systemName: image) }
    }
}

/// How to connect, whether or not that's been done before.
struct VPNView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section {
                Text("Only needed for a free Apple Account. You can set it up again here at any time, such as after deleting it from WireGuard.")
                if model.link.pairing == nil {
                    NavigationLink(value: AppModel.SettingsRoute.account) {
                        Label("Pair this iPhone in Settings › Apple Account first.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
            }
            VPNSection(showsSteps: true, header: nil)
        }
        .navigationTitle("VPN Connection")
        .navigationBarTitleDisplayMode(.inline)
        .accountSetup()
    }
}
