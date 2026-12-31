import SwiftUI

struct StorageView: View {
    @Environment(AppModel.self) private var model
    @State private var mods: Int64 = 0
    @State private var temporary: Int64 = 0

    private var apps: [LibraryApp] { model.library.apps.sorted { total($0) > total($1) } }
    private var previous: Int64 { model.library.apps.reduce(0) { $0 + Int64($1.previous?.size ?? 0) } }
    private var isBusy: Bool { model.installer.isBusy || model.queue.isRunning || model.downloads.items.contains(where: \.isActive) }

    var body: some View {
        List {
            Section {
                LabeledContent("Apps", value: size(model.library.apps.reduce(0) { $0 + own($1) }))
                LabeledContent("Previous Versions", value: size(previous))
                LabeledContent("Mods", value: size(mods))
                let kept = model.saved.all.values.reduce(0) { $0 + $1.size }
                if kept > 0 { LabeledContent("Kept App Data", value: size(kept)) }
                LabeledContent("Temporary Files", value: size(temporary))
            } footer: {
                Text("This is what Pinion itself takes up. The apps on your Home Screen come on top.")
            }
            Section {
                Button("Delete All Previous Versions", role: .destructive) {
                    model.library.apps.filter { $0.previous != nil }.forEach { model.library.forgetPrevious($0.id) }
                }
                .disabled(previous == 0)
                Button("Delete Temporary Files", role: .destructive) {
                    Storage.clearTemporary()
                    Task { await measure() }
                }
                .disabled(temporary == 0 || isBusy)
            }
            if !apps.isEmpty {
                Section {
                    ForEach(apps) { app in
                        AdaptiveRow {
                            AppIcon(app: app, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name).font(.headline).oneLine()
                                if model.library.isCopy(app) { Text("Shares its file with the original").font(.footnote).foregroundStyle(.secondary) }
                                if let kept = model.saved.all[app.id] { Text("With kept data: \(size(kept.size))").font(.footnote).foregroundStyle(.secondary) }
                                if let previous = app.previous { Text("With version \(previous.details.version): \(size(Int64(previous.size)))").font(.footnote).foregroundStyle(.secondary) }
                            }
                            Spacer(minLength: 8)
                            Text(size(own(app))).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                        .swipeActions {
                            Button("Remove", systemImage: "trash", role: .destructive) { model.forget(app.id) }
                            if app.previous != nil { Button("Previous Version", systemImage: "clock.arrow.circlepath") { model.library.forgetPrevious(app.id) } }
                        }
                    }
                } header: {
                    Text("Apps")
                } footer: {
                    Text("Removing an app here doesn’t remove it from your Home Screen, but Pinion can’t update it any more.")
                }
            }
        }
        .navigationTitle("Storage")
        .navigationBarTitleDisplayMode(.inline)
        .task { await measure() }
    }

    private func own(_ app: LibraryApp) -> Int64 { model.library.isCopy(app) ? 0 : Int64(app.size) }
    private func total(_ app: LibraryApp) -> Int64 { own(app) + Int64(app.previous?.size ?? 0) }
    private func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }

    private func measure() async {
        mods = await model.mods.size()
        temporary = await Task.detached { Storage.size(of: FileManager.default.temporaryDirectory) }.value
    }
}
