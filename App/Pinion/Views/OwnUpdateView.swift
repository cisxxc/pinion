import PinionSources
import SwiftUI

struct OwnUpdateView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let own = model.own
        List {
            Section {
                HStack(spacing: 14) {
                    Image("Preview\(Appearance.shared.icon.rawValue)").resizable().frame(width: 60, height: 60)
                        .clipShape(.rect(cornerRadius: 14, style: .continuous)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pinion").font(.title3.bold())
                        Text("Version \(OwnUpdate.currentVersion)").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let item = model.ownDownload, item.isActive {
                        DownloadProgress(item: item)
                    } else if own.version != nil {
                        Button("Update", action: model.updateOwn)
                            .font(.subheadline.weight(.semibold)).buttonStyle(.bordered).buttonBorderShape(.capsule)
                    }
                }
                if let item = model.ownDownload, !item.isActive { DownloadStatus(item: item) }
            }
            Section {
                if let version = own.version {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Version \(version.version)").font(.headline)
                        if let notes = version.notes { Text(notes).font(.subheadline) }
                    }
                } else if own.isChecking {
                    Label { Text("Checking") } icon: { ProgressView() }
                } else if own.listing != nil {
                    Label("Pinion is up to date", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                if let problem = own.problem {
                    Label("Couldn’t check: \(problem)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    if GitHubAccess.token == nil {
                        NavigationLink("GitHub Access") { GitHubAccessView() }
                    }
                }
                Button("Check Now") { Task { await own.check() } }.disabled(own.isChecking)
            } footer: {
                Text("Pinion signs its own update with your certificate, and iOS closes it to put the new version in place. Your library stays.")
            }
        }
        .navigationTitle("Pinion")
        .navigationBarTitleDisplayMode(.inline)
        .task { await own.checkIfOld() }
    }
}

struct GitHubAccessView: View {
    @Environment(AppModel.self) private var model
    @State private var token = ""
    @State private var hasToken = GitHubAccess.token != nil
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                if hasToken {
                    Label("A token is saved", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Button("Remove Token", role: .destructive) { save(nil) }
                } else {
                    SecureField("Token", text: $token)
                    Button("Save") { save(token.trimmingCharacters(in: .whitespacesAndNewlines)) }.disabled(token.isEmpty)
                }
            } footer: {
                if let problem { Text(problem).foregroundStyle(.red) } else {
                    Text("Only needed for private projects, or if GitHub says you’ve checked too often. It’s kept in this device’s keychain, and only sent to GitHub.")
                }
            }
            if !hasToken {
                Section("How to get one") {
                    Link("Open GitHub’s token page", destination: URL(string: "https://github.com/settings/personal-access-tokens/new")!)
                    Label("Under **Repository access**, choose only the projects Pinion should see.", systemImage: "1.circle")
                    Label("Under **Permissions**, add **Contents** as **Read-only**. It needs nothing else.", systemImage: "2.circle")
                    Label("Tap **Generate token**, copy it, and paste it here.", systemImage: "3.circle")
                }
            }
        }
        .navigationTitle("GitHub Access")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func save(_ new: String?) {
        do {
            try GitHubAccess.save(new)
            token = ""
            hasToken = GitHubAccess.token != nil
            Task { await model.refresh() }
        } catch {
            problem = error.localizedDescription
        }
    }
}
