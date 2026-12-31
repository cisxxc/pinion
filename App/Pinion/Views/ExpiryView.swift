import PinionSigner
import SwiftUI

/// When the apps that are installed stop opening, soonest first.
struct ExpiryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let groups = model.expiries
        List {
            ForEach(groups) { group in
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.certificate ?? String(localized: "A certificate you’ve removed")).font(.headline)
                            Text(group.date, format: .dateTime.day().month(.wide).year()).font(.subheadline).foregroundStyle(.secondary)
                            if group.isRevoked { Text("Revoked by Apple").font(.footnote).foregroundStyle(.red) }
                        }
                        Spacer(minLength: 8)
                        DaysLeft(until: group.date, isShort: group.apps.contains { $0.lastInstall?.isShort == true })
                    }
                    .accessibilityElement(children: .combine)
                    ForEach(group.apps) { app in
                        HStack(spacing: 12) {
                            AppIcon(app: app, size: 32)
                            Text(app.name).lineLimit(1)
                        }
                    }
                    if let better = model.betterCertificate(than: group.date) {
                        Button("Sign These Again", systemImage: "arrow.trianglehead.2.clockwise.rotate.90") { model.sheet = .resign(better.id, only: group.apps.map(\.id)) }
                    }
                }
            }
        }
        .overlay {
            if groups.isEmpty { ContentUnavailableView("Nothing Yet", systemImage: "calendar", description: Text("Every app you install from now on shows up here.")) }
        }
        .navigationTitle("When Apps Expire")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Another week for apps from a free account.
struct RenewButton: View {
    @Environment(AppModel.self) private var model
    /// Or all of them.
    var only: Set<UUID>?
    @State private var result: Renewals.Result?

    var body: some View {
        Button { Task { if await WiFi.confirm() { result = await model.renew(only: only) } } } label: {
            if model.renewals.isBusy { Label { Text("Renewing") } icon: { ProgressView() } } else {
                Label("Renew for Another Week", systemImage: "arrow.trianglehead.2.clockwise.rotate.90")
            }
        }
        .disabled(model.renewals.isBusy || model.installer.isBusy)
        if let result, !model.renewals.isBusy {
            if !result.renewed.isEmpty { Label("Renewed \(result.renewed.formatted(.list(type: .and)))", systemImage: "checkmark.circle.fill").font(.subheadline).foregroundStyle(.green) }
            if let problem = result.problem { Text(problem).font(.subheadline).foregroundStyle(.red) }
        }
    }
}

/// Shown in the library when something is about to stop opening.
struct EndingSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let ending = model.ending
        if let first = ending.compactMap(\.lastInstall?.expires).min() {
            Section {
                NavigationLink { ExpiryView() } label: {
                    Label { Text("Apps to sign again: \(ending.count)") } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                }
                let free = Set(ending.filter(model.canRenew).map(\.id))
                if !free.isEmpty { RenewButton(only: free) }
                if free.count == ending.count {} else if let better = model.betterCertificate(than: first) {
                    Button("Sign These Again", systemImage: "arrow.trianglehead.2.clockwise.rotate.90") { model.sheet = .resign(better.id, only: ending.map(\.id)) }
                } else {
                    Button("Add a Newer Certificate", systemImage: "plus") { model.addCertificate() }
                }
            } footer: {
                ending.allSatisfy { $0.lastInstall?.isShort == true }
                    ? Text("Apps from a free account open for a week, and theirs is nearly over.")
                    : Text("These have stopped opening or soon will, because their certificate has ended, is about to, or was revoked.")
            }
        }
    }
}
