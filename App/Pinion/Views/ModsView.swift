import PinionSigner
import SwiftUI

struct ModsView: View {
    @Environment(AppModel.self) private var model
    @State private var isPicking = false

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.modPath) {
            List {
                Section {
                    ForEach(model.mods.all) { mod in
                        NavigationLink(value: mod.id) { ModRow(mod: mod, detail: detail(mod)) }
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
                    Button("Add Mod", systemImage: "plus") { isPicking = true }
                }
            }
            .filePicker(isPresented: $isPicking) { model.open($0) }
            .navigationDestination(for: UUID.self) { id in
                if let mod = model.mods[id] { ModView(mod: mod) }
            }
        }
    }

    private func detail(_ mod: SavedMod) -> String {
        let apps = model.library.apps.filter { $0.mods?.contains(mod.id) == true }.map(\.name)
        return apps.isEmpty ? "Not in any app" : "In \(apps.formatted(.list(type: .and)))"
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
                Text([mod.name, mod.contents.version].compactMap(\.self).joined(separator: " ")).font(.headline).lineLimit(1)
                Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

struct ModView: View {
    @Environment(AppModel.self) private var model
    let mod: SavedMod
    @State private var isPicking = false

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
        .filePicker(isPresented: $isPicking) { model.addMod($0, replacing: mod.id) }
    }

    /// The ones it's made for come first.
    private var apps: [LibraryApp] {
        let sorted = model.library.apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let fits = { (app: LibraryApp) in mod.contents.apps.contains(app.details.bundleID) }
        return sorted.filter(fits) + sorted.filter { !fits($0) }
    }
}
