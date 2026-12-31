import SwiftUI

/// Signs several apps and makes a file of each.
struct AppExportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let ids: [UUID]
    @State private var files: [UUID: URL] = [:]
    @State private var problems: [UUID: String] = [:]

    private var isDone: Bool { files.count + problems.count >= ids.count }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(ids, id: \.self) { id in
                        if let app = model.library[id] {
                            HStack(spacing: 12) {
                                AppIcon(app: app, size: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.name).font(.headline).lineLimit(1)
                                    if let problem = problems[id] { Text(problem).font(.footnote).foregroundStyle(.red) }
                                }
                                Spacer(minLength: 8)
                                if files[id] != nil {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                } else if problems[id] != nil {
                                    Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                                } else {
                                    ProgressView()
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                } footer: {
                    Text("They only open on devices that are in your profile. The files are deleted when you close this, so save them first.")
                }
                if isDone, !files.isEmpty {
                    ShareLink(items: ids.compactMap { files[$0] }) { Label("Save or Share", systemImage: "square.and.arrow.up") }
                }
            }
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
        .task {
            // One at a time, as each can take a lot of memory.
            for id in ids where files[id] == nil && problems[id] == nil {
                guard !Task.isCancelled else { return }
                do { files[id] = try await model.exportSigned(id) } catch { problems[id] = error.said }
            }
        }
        .onDisappear { for file in files.values { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) } }
    }
}
