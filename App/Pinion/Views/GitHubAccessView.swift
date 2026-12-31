import SwiftUI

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
