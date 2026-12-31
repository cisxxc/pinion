import PinionSigner
import PinionSources
import SwiftUI

/// What an update does differently, before it's even downloaded.
struct CompareView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let update: AppUpdate
    @State private var found: (details: AppDetails, size: Int)?
    @State private var problem: String?

    private var app: LibraryApp { model.library[update.id] ?? update.app }

    var body: some View {
        // What's on the Home Screen, if that's not what's in the library.
        let old = app.awaitsInstall ? app.installed ?? app.details : app.details
        let oldSize = app.awaitsInstall ? app.installedSize ?? app.size : app.size
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        AppIcon(app: app, size: 60)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name).font(.title3.bold())
                            Text("\(app.following?.version ?? app.details.version) → \(update.version.version)").foregroundStyle(.secondary)
                        }
                    }
                }
                .listRowBackground(Color.clear)
                if let found {
                    ChangesSection(changes: AppChanges(from: old, to: found.details), from: old, to: found.details, sizes: (oldSize, found.size))
                    Section {} footer: {
                        Text("Pinion read this from a small part of the file. It checks the rest once the app is downloaded, and tells you before installing if it asks for something new.")
                    }
                } else if let problem {
                    Section { Label { Text(problem) } icon: { Image(systemName: "info.circle") } }
                } else {
                    Section { HStack(spacing: 12) { ProgressView(); Text("Looking inside the new version") } }
                }
                if let notes = update.version.notes {
                    Section("What’s New in \(update.version.version)") { LongText(text: notes, isNotes: true, lines: 20) }
                }
            }
            .navigationTitle("Compare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Update") {
                        model.update(update)
                        dismiss()
                    }
                }
            }
        }
        .task {
            // Apps from before 0.10 haven't been looked at closely enough yet.
            await model.library.readTraits(update.id)
            do { found = try await RemoteFile.details(of: update.version) } catch {
                if !Task.isCancelled { problem = error.said }
            }
        }
    }
}
