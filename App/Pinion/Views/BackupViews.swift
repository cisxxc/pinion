import PinionBackup
import SwiftUI

struct ExportView: View {
    @Environment(AppModel.self) private var model
    @State private var isBackup = true
    @State private var parts = BackupParts()
    @State private var password = ""
    @State private var repeated = ""
    @State private var isWorking = false
    @State private var result: URL?
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                Picker("Kind", selection: $isBackup) {
                    Text("Full Backup").tag(true)
                    Text("Settings Only").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            } footer: {
                Text(isBackup
                    ? "Everything, certificates and their passwords included. It’s encrypted with a password you choose."
                    : "Safe to share. It has your sources and how your apps are set up, but no certificates, mods or passwords.")
            }
            Section("Include") {
                Toggle("Appearance and Settings", isOn: $parts.look)
                Toggle("Sources", isOn: $parts.sources)
                Toggle("App Options", isOn: $parts.apps)
                if isBackup {
                    Toggle("Certificates and Access", isOn: $parts.certificates)
                    Toggle("Mods", isOn: $parts.mods)
                    Toggle(isOn: $parts.files) {
                        VStack(alignment: .leading) {
                            Text("The Apps Themselves")
                            Text(size, format: .byteCount(style: .file)).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(!parts.apps)
                }
            }
            if isBackup {
                Section {
                    SecureField("Password", text: $password).textContentType(.newPassword)
                    SecureField("Password Again", text: $repeated).textContentType(.newPassword)
                } footer: {
                    if !repeated.isEmpty, password != repeated {
                        Text("The passwords aren’t the same.").foregroundStyle(.red)
                    } else {
                        Text("At least 8 characters. Without it, the backup can’t be opened, and nobody can recover it.")
                    }
                }
            }
            Section {
                if let result {
                    ShareLink(item: result) { Label("Save or Share", systemImage: "square.and.arrow.up") }
                } else if isWorking {
                    Label { Text("Making the file") } icon: { ProgressView() }
                } else {
                    Button("Make the File", systemImage: "doc.badge.gearshape", action: export).disabled(!isReady)
                }
            } footer: {
                if let problem { Text(problem).foregroundStyle(.red) }
            }
        }
        .disabled(isWorking)
        .navigationTitle("Export")
        .navigationBarTitleDisplayMode(.inline)
        // Whatever was made doesn't match any more.
        .onChange(of: parts) { result = nil }
        .onChange(of: isBackup) { result = nil }
        .onChange(of: password) { result = nil }
    }

    private var size: Int64 { model.library.apps.reduce(0) { $0 + Int64($1.size) } }
    private var isReady: Bool { !isBackup || password.count >= 8 && password == repeated }

    private func export() {
        isWorking = true
        problem = nil
        Task {
            do { result = try await model.export(parts, password: isBackup ? password : nil) } catch { problem = error.said }
            isWorking = false
        }
    }
}

/// Shows what's in a file before anything is done with it.
struct ImportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let url: URL
    @State private var password = ""
    @State private var opened: OpenedBackup?
    @State private var parts = BackupParts(files: true)
    @State private var isWorking = false
    @State private var problems: [String] = []
    @State private var isDone = false
    @State private var access = BackupAccess()
    @State private var isAsking = false

    var body: some View {
        NavigationStack {
            Form {
                if isDone {
                    Section {
                        Label("Imported", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        ForEach(problems, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    }
                } else if let backup = opened?.backup {
                    contents(backup)
                } else {
                    Section {
                        SecureField("Password", text: $password).onSubmit(open)
                    } footer: {
                        if let problem = problems.first { Text(problem).foregroundStyle(.red) } else { Text("The one that was chosen when this backup was made.") }
                    }
                }
            }
            .disabled(isWorking)
            .navigationTitle(url.deletingPathExtension().lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking { ProgressView() } else if isDone { Button("Done", systemImage: "checkmark") { dismiss() } } else if opened == nil {
                        Button("Open", action: open).disabled(password.isEmpty)
                    } else {
                        Button("Import") { if access.says(parts).isEmpty { restore() } else { isAsking = true } }
                    }
                }
            }
            .alert("Did You Make This Backup?", isPresented: $isAsking) {
                Button("Import", action: restore)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(access.says(parts).joined(separator: "\n") + "\n\n" + String(localized: "Only go on if this file is your own. With someone else’s, they could get into your apps."))
            }
            .task { if opened == nil, !SealedFile.isSealed(url) { open() } }
            .onDisappear {
                opened?.close()
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    @ViewBuilder private func contents(_ backup: Backup) -> some View {
        Section {
            LabeledContent("Made", value: backup.created.formatted(date: .abbreviated, time: .shortened))
            LabeledContent("With", value: "Pinion \(backup.pinion)")
        }
        Section {
            if backup.look != nil { Toggle("Appearance and Settings", isOn: $parts.look) }
            row("Sources", backup.sources?.count, $parts.sources)
            row("App Options", backup.apps?.count, $parts.apps)
            row("Certificates", backup.certificates?.count, $parts.certificates)
            if access.hasAccess { Toggle("Accounts and Access", isOn: $parts.access) }
            row("Mods", backup.mods?.count, $parts.mods)
            row("The Apps Themselves", backup.library?.count, $parts.files)
        } header: {
            Text("Import")
        } footer: {
            Text("This is added to what you have. An app or mod you already have is set up the way it is in this file.")
        }
        let says = access.says(parts)
        if !says.isEmpty {
            Section {
                ForEach(says, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.orange) }
            } header: {
                Text("Only From Your Own Backup")
            }
        }
        let sources = model.newSources(in: backup), changes = model.sourceChanges(in: backup)
        if parts.sources, !sources.isEmpty {
            Section("New Sources") { ForEach(sources, id: \.self) { Text($0.absoluteString).font(.footnote).textSelection(.enabled) } }
        }
        if parts.apps, !changes.isEmpty {
            Section {
                Toggle("Change Where Apps Get Updates", isOn: $parts.follows)
                ForEach(changes) { change in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(change.name)
                        if let from = change.from { Text("Now: \(from.absoluteString)").font(.footnote).foregroundStyle(.secondary) }
                        Text("In this file: \(change.to.absoluteString)").font(.footnote).foregroundStyle(change.isHere ? .orange : .secondary)
                    }
                }
            } header: {
                Text("Updates")
            } footer: {
                Text("Whoever runs a source decides what these apps become. Only turn this on if you trust every address here.")
            }
        }
    }

    @ViewBuilder private func row(_ title: LocalizedStringKey, _ count: Int?, _ isOn: Binding<Bool>) -> some View {
        if let count, count > 0 {
            Toggle(isOn: isOn) {
                HStack {
                    Text(title)
                    Text(count, format: .number).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func open() {
        isWorking = true
        problems = []
        Task {
            do {
                let new = try await AppModel.openBackup(url, password: password.isEmpty ? nil : password)
                // A backup on a new iPhone is most likely someone's own. Nothing that's here already changes without asking.
                parts.follows = new.folder != nil && !model.sourceChanges(in: new.backup).contains(where: \.isHere)
                access = model.access(in: new.backup)
                opened = new
            } catch { problems = [error.said] }
            isWorking = false
            // There's no password to try again with.
            if opened == nil, !SealedFile.isSealed(url) {
                let problem = problems.first
                dismiss()
                model.problem = problem
            }
        }
    }

    private func restore() {
        guard let backup = opened else { return }
        isWorking = true
        Task {
            problems = await model.restore(backup, parts)
            opened = nil
            isWorking = false
            isDone = true
        }
    }
}
