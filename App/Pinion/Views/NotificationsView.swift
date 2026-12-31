import SwiftUI

struct NotificationsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @AppStorage(UpdateAlerts.enabledKey) private var updates = true
    @AppStorage(UpdateAlerts.remindersKey) private var certificates = true
    @State private var testFailed = false

    var body: some View {
        Form {
            if !model.alerts.isAllowed {
                Section {
                    Button("Allow Notifications", action: allow)
                } footer: {
                    Text("iOS doesn’t let Pinion send any at the moment.")
                }
            }
            Section("Tell Me About") {
                Toggle("Updates", isOn: $updates)
                Toggle("Certificates That End Soon", isOn: $certificates)
            }
            Section {
                Button("Send a Test") {
                    Task { testFailed = await !model.alerts.sendTest() }
                }
                .disabled(!model.alerts.isAllowed)
            } footer: {
                if testFailed { Text("iOS didn’t accept it.").foregroundStyle(.red) } else {
                    Text("It should show up straight away. If it doesn’t, check that no Focus is on, and that banners are on for Pinion in Settings.")
                }
            }
            Section {
                if UIApplication.shared.backgroundRefreshStatus != .available {
                    Label("Background App Refresh is off for Pinion, so it can only check while it’s open.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Button("Open Settings") { open(UIApplication.openSettingsURLString) }
                }
                ForEach(model.alerts.history) { check in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(check.date.formatted(date: .abbreviated, time: .shortened))
                        Text(translated(check.result)).font(.footnote).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                if model.alerts.history.isEmpty { Text("None yet").foregroundStyle(.secondary) }
            } header: {
                Text("Background Checks")
            } footer: {
                Text("iOS decides when these happen, often at the times you usually open Pinion, and not in Low Power Mode. It stops them altogether if you swipe Pinion away in the app switcher.")
            }
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.alerts.check() }
        .onChange(of: certificates) { Task { await model.alerts.remind(about: model.certificates.all) } }
    }

    private func allow() {
        Task {
            await model.alerts.ask()
            // Once it's been turned down, only Settings can change it.
            if model.alerts.isAllowed { await model.alerts.remind(about: model.certificates.all) } else { open(UIApplication.openNotificationSettingsURLString) }
        }
    }

    private func open(_ address: String) {
        if let url = URL(string: address) { openURL(url) }
    }
}
