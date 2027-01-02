import PinionSigner
import PinionSources
import SwiftUI

struct ModsView: View {
    @Environment(AppModel.self) private var model
    @State private var isPicking = false
    @State private var isSearching = false

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.modPath) {
            List {
                Section {
                    ForEach(model.mods.all) { mod in
                        NavigationLink(value: mod.id) { ModRow(mod: mod, detail: model.mods.updates[mod.id].map { String(localized: "\($0.version) is available") } ?? detail(mod)) }
                    }
                    .onDelete { places in places.map { model.mods.all[$0].id }.forEach(model.removeMod) }
                    if model.mods.isImporting { Label { Text("Adding a mod") } icon: { ProgressView() } }
                } footer: {
                    if !model.mods.all.isEmpty { Text("A mod can see everything its app can, passwords included. Only add ones you trust.") }
                }
            }
            .overlay {
                if model.mods.all.isEmpty, !model.mods.isImporting {
                    ContentUnavailableView {
                        Label("No Mods", systemImage: "puzzlepiece.extension")
                    } description: {
                        Text("Add a .dylib, .deb or .zip file, then choose the apps it goes into. It’s added again with every update.")
                    } actions: {
                        Button { isPicking = true } label: { Text("Add Mod").foregroundStyle(Color.onPinion) }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("Mods")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu("Add Mod", systemImage: "plus") {
                        Button("Choose a File", systemImage: "folder") { isPicking = true }
                        Button("From GitHub", systemImage: "chevron.left.forwardslash.chevron.right") { isSearching = true }
                    }
                }
            }
            .filePicker(isPresented: $isPicking, for: .mods) { model.open($0) }
            .sheet(isPresented: $isSearching) { GitHubModView(replacing: nil) }
            .refreshable { await model.checkMods() }
            .navigationDestination(for: UUID.self) { id in
                if let mod = model.mods[id] { ModView(mod: mod) }
            }
        }
    }

    private func detail(_ mod: SavedMod) -> String {
        let apps = model.library.apps.filter { $0.mods?.contains(mod.id) == true }.map(\.name)
        return apps.isEmpty ? String(localized: "Not in any app") : String(localized: "In \(apps.formatted(.list(type: .and)))")
    }
}

struct ModRow: View {
    let mod: SavedMod
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "puzzlepiece.extension.fill")
                .font(.title3).foregroundStyle(Color.pinion)
                .frame(width: 44, height: 44)
                .background(Color.pinion.opacity(0.12), in: .rect(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text([mod.name, mod.contents.version].compactMap(\.self).joined(separator: " ")).font(.headline).lineLimit(2)
                Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

struct ModView: View {
    @Environment(AppModel.self) private var model
    let mod: SavedMod
    @State private var isPicking = false
    @State private var isSearching = false
    @State private var isUpdating = false
    @State private var problem: String?

    var body: some View {
        List {
            if let about = mod.contents.about { Section { Text(about) } }
            if !mod.contents.needs.isEmpty {
                Section {
                    Label("Also needs \(mod.contents.needs.formatted(.list(type: .and)))", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            Section {
                ForEach(apps) { app in
                    Toggle(isOn: Binding(get: { app.mods?.contains(mod.id) == true }, set: { model.use(mod.id, in: app.id, $0) })) {
                        HStack(spacing: 12) {
                            AppIcon(app: app, size: 36)
                            VStack(alignment: .leading) {
                                Text(app.name)
                                if mod.contents.apps.contains(app.details.bundleID) {
                                    Text("Made for this app").font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if apps.isEmpty { Text("Your library is empty.").foregroundStyle(.secondary) }
            } header: {
                Text("Apps")
            } footer: {
                Text("Changes take effect the next time you sign and install the app.")
            }
            Section {
                if let origin = mod.origin {
                    LabeledContent("Project", value: "\(origin.owner)/\(origin.repository)")
                    Toggle("Update by Itself", isOn: Binding(get: { mod.updatesItself != false }, set: { model.mods.setUpdatesItself(mod.id, $0) }))
                    if isUpdating { Label { Text("Updating") } icon: { ProgressView() } } else if let update = model.mods.updates[mod.id] {
                        Button("Update to \(update.version)", systemImage: "arrow.down.circle") {
                            isUpdating = true
                            Task {
                                do { try await model.updateMod(mod.id) } catch { problem = error.said }
                                isUpdating = false
                            }
                        }
                    }
                    Button("Stop Following", role: .destructive) { model.mods.follow(mod.id, nil) }
                } else {
                    Button("Follow a GitHub Project") { isSearching = true }
                }
            } header: {
                Text("Updates")
            } footer: {
                if let problem { Text(problem).foregroundStyle(.red) } else if let update = model.mods.updates[mod.id], mod.origin?.isChanged(by: update) == true {
                    Text("The project changed the file of version \(update.version) without giving it a new number. Pinion doesn’t use changes like that by itself, so look at the project first.")
                } else {
                    Text(mod.origin == nil ? "Gets new versions from the project’s releases." : "Apps with this mod wait to be installed again after it’s updated. Whoever runs the project decides what’s in it, so turn this off to look at each version first.")
                }
            }
            if let previous = mod.previous {
                Section {
                    Button(previous.origin.map { "Go Back to \($0.version)" } ?? "Go Back to the One From \(previous.added.formatted(date: .abbreviated, time: .shortened))", systemImage: "clock.arrow.circlepath") {
                        do {
                            try model.mods.goBack(mod.id)
                            model.markChanged(withMod: mod.id)
                        } catch {
                            problem = error.said
                        }
                    }
                    Button("Delete That Version", systemImage: "trash", role: .destructive) { model.mods.forgetPrevious(mod.id) }
                } header: {
                    Text("Other Version")
                } footer: {
                    Text("If an app crashes since this mod changed, go back and install the app again. The version you leave isn’t used again, but newer ones are.")
                }
            }
            Section("Contents") {
                ForEach(mod.contents.items, id: \.self) { item in
                    Label(item.name, systemImage: item.kind == .bundle ? "folder" : "gearshape.2").lineLimit(1).truncationMode(.middle)
                }
                if mod.contents.usesHooks { Label("Uses ElleKit, which Pinion adds", systemImage: "link") }
            }
            Section {
                if let author = mod.contents.author { LabeledContent("Author", value: author) }
                LabeledContent("File", value: mod.fileName)
                LabeledContent("Added", value: mod.added.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Fingerprint") { Text(mod.fingerprint).font(.footnote.monospaced()).textSelection(.enabled) }
                Button("Replace With Another File") { isPicking = true }
            } footer: {
                Text("Replacing keeps the apps you chose. The same file always has the same fingerprint.")
            }
        }
        .navigationTitle(mod.name)
        .navigationBarTitleDisplayMode(.inline)
        .filePicker(isPresented: $isPicking, for: .mods) { model.addMod($0, replacing: mod.id) }
        .sheet(isPresented: $isSearching) { GitHubModView(replacing: mod.id) }
    }

    /// The ones it's made for come first.
    private var apps: [LibraryApp] {
        let sorted = model.library.apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let fits = { (app: LibraryApp) in mod.contents.apps.contains(app.details.bundleID) }
        return sorted.filter(fits) + sorted.filter { !fits($0) }
    }
}

/// Finds the mods in a GitHub project's releases.
struct GitHubModView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The mod to follow the project with, or none for a new one.
    let replacing: UUID?
    @State private var text = ""
    @State private var project: (owner: String, repository: String)?
    @State private var files: [ModFile] = []
    @State private var problem: String?
    @State private var isWorking = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("owner/project", text: $text)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                        .onSubmit(look)
                } footer: {
                    if let problem { Text(problem).foregroundStyle(.red) } else { Text("For projects that put a .dylib, .deb or .zip in their releases.") }
                }
                if !files.isEmpty {
                    Section {
                        ForEach(files) { file in
                            Button { get(file) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(file.file).font(.headline).lineLimit(2)
                                    Text([file.version, file.size?.formatted(.byteCount(style: .file))].compactMap(\.self).joined(separator: " • ")).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            .tint(.primary)
                        }
                    } footer: {
                        Text("If there are several, you most likely want the one with arm64 in its name.")
                    }
                }
            }
            .disabled(isWorking)
            .navigationTitle("From GitHub")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking { ProgressView() } else { Button("Search", systemImage: "magnifyingglass", action: look).disabled(text.isEmpty) }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func look() {
        guard case .gitHub(let owner, let repository, _)? = SourceAddress(text) else { return problem = String(localized: "Type it as owner/project.") }
        work {
            files = try await ModStore.files(owner: owner, repository: repository)
            project = (owner, repository)
            if files.isEmpty { problem = String(localized: "None of its releases have a mod.") }
        }
    }

    private func get(_ file: ModFile) {
        guard let project else { return }
        work {
            let mod = try await model.mods.get(file, owner: project.owner, repository: project.repository, replacing: replacing)
            model.markChanged(withMod: mod.id)
            dismiss()
            model.modPath = [mod.id]
        }
    }

    private func work(_ action: @escaping @MainActor () async throws -> Void) {
        isWorking = true
        problem = nil
        Task {
            do { try await action() } catch { problem = error.said }
            isWorking = false
        }
    }
}
