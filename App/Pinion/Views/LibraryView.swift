import PinionSources
import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var isPicking = false

    var body: some View {
        NavigationStack {
            List {
                if model.needsSetup { SetupSection() }
                if search.isEmpty { EndingSection() }
                updatesSection
                awaitingSection
                section("Signed", apps.filter { $0.lastInstall != nil })
                section("Imported", apps.filter { $0.lastInstall == nil })
                downloadsSection
                waitingSection
                ForEach(model.library.importing, id: \.self) { name in
                    Label { Text("Adding \(name)") } icon: { ProgressView() }
                }
            }
            .overlay {
                if model.library.apps.isEmpty, model.library.waiting.isEmpty, model.library.importing.isEmpty, !model.needsSetup {
                    ContentUnavailableView {
                        Label("No Apps Yet", systemImage: "square.grid.2x2")
                    } description: {
                        Text("Add an IPA from Files to sign and install it.")
                    } actions: {
                        Button { isPicking = true } label: { Text("Add App").foregroundStyle(Color.onPinion) }.buttonStyle(.borderedProminent)
                    }
                } else if !search.isEmpty, apps.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            .navigationTitle("Library")
            .searchable(text: $search)
            .refreshable { await model.refresh() }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add App", systemImage: "plus") { isPicking = true }
                }
            }
            .filePicker(isPresented: $isPicking) { model.open($0) }
        }
    }

    private var apps: [LibraryApp] {
        model.library.apps
            .filter { search.isEmpty || $0.name.localizedStandardContains(search) || $0.details.bundleID.localizedStandardContains(search) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var updates: [AppUpdate] {
        let shown = Set(apps.map(\.id))
        return model.updates.filter { shown.contains($0.id) }
    }

    @ViewBuilder private var updatesSection: some View {
        let updates = updates
        if !updates.isEmpty {
            Section {
                ForEach(updates) { update in
                    UpdateRow(update: update)
                        .swipeActions {
                            Button("Skip", systemImage: "forward.end") {
                                model.library.update(update.id) { $0.skipped = update.version.id }
                            }
                        }
                }
            } header: {
                HStack {
                    Text("Updates")
                    Text(updates.count, format: .number).foregroundStyle(.secondary)
                    Spacer()
                    if updates.count > 1 {
                        Button("Update All") { model.updateAll(updates) }.font(.subheadline)
                    }
                }
            }
        }
    }

    /// For several that are here but not installed yet, as after an update that was put off.
    @ViewBuilder private var awaitingSection: some View {
        let ids = model.library.apps.filter(\.awaitsInstall).map(\.id)
        if !ids.isEmpty, search.isEmpty {
            Section {
                Button(ids.count == 1 ? "Install \(model.library[ids[0]]?.name ?? "")" : "Install \(ids.count) Changed Apps", systemImage: "square.and.arrow.down.on.square") { model.installTogether(ids) }
                    .disabled(model.queue.isRunning || !model.localCertificate.isTrusted)
            }
        }
    }

    /// New apps on their way in. Updates show their progress where they're listed.
    @ViewBuilder private var downloadsSection: some View {
        let items = model.downloads.items.filter { item in item.request.replaces.map { model.library[$0] == nil } ?? true }
        if !items.isEmpty {
            Section("Downloads") {
                ForEach(items) { item in
                    HStack(spacing: 12) {
                        RemoteIcon(url: item.request.iconURL, size: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.request.name).font(.headline).lineLimit(1)
                            DownloadStatus(item: item)
                        }
                        Spacer(minLength: 8)
                        DownloadProgress(item: item)
                    }
                }
            }
        }
    }

    /// Apps that a backup had, but whose files weren't in it.
    @ViewBuilder private var waitingSection: some View {
        let waiting = model.library.waiting.filter { $0.copyOf == nil }
        if !waiting.isEmpty {
            Section {
                ForEach(waiting) { recipe in
                    HStack(spacing: 12) {
                        let listing = model.listing(for: recipe)
                        RemoteIcon(url: listing?.iconURL, size: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(recipe.name).font(.headline).lineLimit(1)
                            Text(recipe.bundleID).font(.footnote).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        if let listing, let source = recipe.following?.source { GetButton(app: listing, source: source) }
                    }
                    .swipeActions {
                        Button("Remove", systemImage: "trash", role: .destructive) { model.library.forget(recipe) }
                    }
                }
            } header: {
                Text("From Your Backup")
            } footer: {
                Text("Get these again, or add their IPA files, and they’ll be set up the way they were.")
            }
        }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ apps: [LibraryApp]) -> some View {
        if !apps.isEmpty {
            Section {
                ForEach(apps) { app in
                    Button { model.sheet = .signing(app) } label: { AppRow(app: app) }
                        .tint(.primary)
                        .swipeActions {
                            Button("Remove", systemImage: "trash", role: .destructive) { model.library.remove(app.id) }
                        }
                        .contextMenu {
                            if app.following?.source != OwnUpdate.address.url {
                                Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicate(app.id) }
                            }
                            Button("Remove", systemImage: "trash", role: .destructive) { model.library.remove(app.id) }
                        }
                }
            } header: {
                HStack {
                    Text(title)
                    Text(apps.count, format: .number).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct AppRow: View {
    let app: LibraryApp

    var body: some View {
        HStack(spacing: 12) {
            AppIcon(app: app, size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.headline).lineLimit(1)
                Text("\(app.details.version) • \(app.lastInstall?.bundleID ?? app.details.bundleID)")
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if app.awaitsInstall {
                // Updated, but only here so far.
                Text("Install").font(.subheadline.weight(.semibold)).foregroundStyle(Color.pinion)
            } else if let install = app.lastInstall {
                DaysLeft(until: install.expires)
            } else {
                Text("Sign").font(.subheadline.weight(.semibold)).foregroundStyle(Color.pinion)
            }
        }
        .contentShape(.rect)
    }
}

/// How long until something ends, coloured by how soon that is.
struct DaysLeft: View {
    let until: Date

    var body: some View {
        let days = max(0, Int(until.timeIntervalSinceNow / 86400))
        Text(until < .now ? "Expired" : "\(days) days")
            .font(.footnote.weight(.semibold))
            .monospacedDigit()
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 10).padding(.vertical, 5)
            .foregroundStyle(color(days))
            .background(color(days).opacity(0.15), in: .capsule)
            .accessibilityLabel(until < .now ? "Expired" : "\(days) days left")
    }

    private func color(_ days: Int) -> Color {
        if days < 7 { return .red }
        return days < 30 ? .orange : .green
    }
}

struct AppIcon: View {
    @Environment(AppModel.self) private var model
    let app: LibraryApp
    let size: CGFloat

    var body: some View {
        Group {
            // Read from the library, as the app here may be from before an icon was chosen.
            let isChosen = (model.library[app.id] ?? app).iconChosen != nil
            if let image = UIImage(contentsOfFile: (isChosen ? model.library.chosenIcon(for: app.id) : model.library.icon(for: app.id)).path) {
                Image(uiImage: image).resizable()
            } else {
                Image(systemName: "app.dashed")
                    .font(.system(size: size * 0.5))
                    .foregroundStyle(Color.pinion)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.pinion.opacity(0.12))
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size * 0.23, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// What's left to do before anything can be signed.
struct SetupSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            if model.certificates.all.isEmpty {
                Button { model.addCertificate() } label: {
                    row("Add your certificate", "The .p12 file and its profile", "person.text.rectangle")
                }
            }
            if !model.localCertificate.isTrusted {
                NavigationLink { LocalCertificateView() } label: {
                    row("Allow local installs", "Lets iOS accept apps from Pinion", "checkmark.shield")
                }
            }
        } header: {
            Text("Get Started")
        }
        .tint(.primary)
    }

    private func row(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, _ image: String) -> some View {
        Label {
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: image).foregroundStyle(Color.pinion)
        }
    }
}
