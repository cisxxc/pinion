import PinionSources
import SwiftUI

enum LibraryOrder: String, CaseIterable {
    case name, added, size, left

    var title: LocalizedStringKey {
        switch self {
        case .name: "Name"
        case .added: "Last Changed"
        case .size: "Size"
        case .left: "Days Left"
        }
    }

    func sort(_ apps: [LibraryApp]) -> [LibraryApp] {
        let named = apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        // Sorting keeps the order of whatever is the same.
        switch self {
        case .name: return named
        case .added: return named.sorted { $0.added > $1.added }
        case .size: return named.sorted { $0.size > $1.size }
        case .left: return named.sorted { ($0.lastInstall?.expires ?? .distantFuture) < ($1.lastInstall?.expires ?? .distantFuture) }
        }
    }
}

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var isPicking = false
    @AppStorage("libraryOrder") private var order = LibraryOrder.name
    @AppStorage("libraryGroups") private var showsGroups = false
    @State private var isSelecting = false
    @State private var chosen: Set<UUID> = []
    @State private var isDeleting = false
    @State private var removing: LibraryApp?
    /// The apps that a new group is being named for.
    @State private var grouping: Set<UUID>?
    @State private var renaming: String?
    @State private var groupName = ""

    var body: some View {
        NavigationStack {
            List {
                if !isSelecting {
                    if model.needsSetup { SetupSection() }
                    if search.isEmpty { EndingSection() }
                    updatesSection
                    awaitingSection
                }
                appSections
                if !isSelecting {
                    DownloadsSection()
                    waitingSection
                    ForEach(model.library.importing, id: \.self) { name in
                        Label { Text("Adding \(name)") } icon: { ProgressView() }
                    }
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
            .navigationTitle(isSelecting ? Text(chosen.isEmpty ? "Select Apps" : "\(chosen.count) Selected") : Text("Library"))
            .searchable(text: $search)
            .refreshable { await model.refresh() }
            .toolbar {
                if isSelecting { selectionToolbar } else { usualToolbar }
            }
            .toolbar(isSelecting ? .hidden : .automatic, for: .tabBar)
            .filePicker(isPresented: $isPicking, for: .apps) { model.open($0) }
            .confirmationDialog(chosen.count == 1 ? "Delete 1 app?" : "Delete \(chosen.count) apps?", isPresented: $isDeleting, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    chosen.forEach(model.forget)
                    stopSelecting()
                }
            } message: {
                Text("They’re removed from Pinion, with everything you set for them. Ones that are installed stay on your Home Screen.")
            }
            .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, titleVisibility: .visible, presenting: removing) { app in
                Button("Remove", role: .destructive) { model.forget(app.id) }
            } message: { app in
                model.saved.all[app.id] == nil
                    ? Text("It’s removed from Pinion, with everything you set for it. If it’s installed, it stays on your Home Screen.")
                    : Text("It’s removed from Pinion, with everything you set for it. That includes the data that was kept when you removed it from this iPhone, which can’t be brought back.")
            }
            .alert("New Group", isPresented: Binding { grouping != nil } set: { if !$0 { grouping = nil } }) {
                TextField("Name", text: $groupName)
                Button("Save") {
                    if let name = cleanName, let grouping {
                        model.library.group(grouping, as: name)
                        showsGroups = true
                        stopSelecting()
                    }
                    grouping = nil
                }
                Button("Cancel", role: .cancel) { grouping = nil }
            }
            .alert("Rename Group", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }) {
                TextField("Name", text: $groupName)
                Button("Save") {
                    if let name = cleanName, let renaming { model.library.group(members(of: renaming), as: name) }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
        }
    }

    private var apps: [LibraryApp] {
        order.sort(model.library.apps.filter {
            search.isEmpty || $0.name.localizedStandardContains(search) || $0.details.bundleID.localizedStandardContains(search) || ($0.group ?? "").localizedStandardContains(search)
        })
    }

    private var updates: [AppUpdate] {
        let shown = Set(apps.map(\.id))
        return model.updates.filter { shown.contains($0.id) }
    }

    // MARK: Order

    @ViewBuilder private var appSections: some View {
        let apps = apps
        let rest = apps.filter { $0.isPinned != true }
        section(Text("Pinned"), apps.filter { $0.isPinned == true })
        if showsGroups {
            ForEach(model.library.groups, id: \.self) { name in section(Text(verbatim: name), rest.filter { $0.group == name }, group: name) }
            section(Text("Not in a Group"), rest.filter { $0.group == nil })
        } else {
            section(Text("Signed"), rest.filter { $0.lastInstall != nil })
            section(Text("Imported"), rest.filter { $0.lastInstall == nil })
        }
    }

    @ToolbarContentBuilder private var usualToolbar: some ToolbarContent {
        if !model.library.apps.isEmpty {
            ToolbarItem(placement: .topBarLeading) { Button("Select") { isSelecting = true } }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Sort and Group", systemImage: "arrow.up.arrow.down") {
                    Picker("Sort", selection: $order) {
                        ForEach(LibraryOrder.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Toggle("Show Groups", systemImage: "folder", isOn: $showsGroups)
                }
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Add App", systemImage: "plus") { isPicking = true }
        }
    }

    private var cleanName: String? {
        let name = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    private func members(of group: String) -> Set<UUID> { Set(model.library.apps.filter { $0.group == group }.map(\.id)) }

    /// Which group some apps go into.
    private func groupMenu(_ ids: Set<UUID>) -> some View {
        Menu("Group", systemImage: "folder") {
            let current = Set(model.library.apps.filter { ids.contains($0.id) }.map(\.group))
            ForEach(model.library.groups, id: \.self) { name in
                Button {
                    model.library.group(ids, as: name)
                    stopSelecting()
                } label: {
                    if current == [name] { Label(name, systemImage: "checkmark") } else { Text(verbatim: name) }
                }
            }
            Button("New Group", systemImage: "plus") {
                groupName = ""
                grouping = ids
            }
            if current != [nil] {
                Button("Remove from Group", systemImage: "folder.badge.minus") {
                    model.library.group(ids, as: nil)
                    stopSelecting()
                }
            }
        }
    }

    // MARK: Several at once

    @ToolbarContentBuilder private var selectionToolbar: some ToolbarContent {
        let shown = Set(apps.map(\.id))
        ToolbarItem(placement: .topBarLeading) {
            Button(chosen == shown ? "Select None" : "Select All") { chosen = chosen == shown ? [] : shown }
        }
        ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { stopSelecting() } }
        ToolbarItemGroup(placement: .bottomBar) {
            let updates = model.updates.filter { chosen.contains($0.id) }
            Button("Sign and Install", systemImage: "signature") {
                let ids = apps.map(\.id).filter(chosen.contains)
                stopSelecting()
                model.installTogether(ids)
            }
            .disabled(chosen.isEmpty || model.queue.isRunning || !model.localCertificate.isTrusted || model.certificates.all.isEmpty)
            Spacer()
            Button("Update", systemImage: "arrow.down.circle") {
                stopSelecting()
                model.updateAll(updates)
            }
            .disabled(updates.isEmpty)
            Spacer()
            Button("Export", systemImage: "square.and.arrow.up") {
                let ids = apps.map(\.id).filter(chosen.contains)
                stopSelecting()
                model.sheet = .export(ids)
            }
            .disabled(chosen.isEmpty || model.certificates.all.isEmpty)
            Spacer()
            Menu("More", systemImage: "ellipsis.circle") {
                let arePinned = model.library.apps.allSatisfy { !chosen.contains($0.id) || $0.isPinned == true }
                Button(arePinned ? "Unpin" : "Pin", systemImage: arePinned ? "pin.slash" : "pin") {
                    model.library.pin(chosen, !arePinned)
                    stopSelecting()
                }
                groupMenu(chosen)
            }
            .disabled(chosen.isEmpty)
            Spacer()
            Button("Delete", systemImage: "trash", role: .destructive) { isDeleting = true }.disabled(chosen.isEmpty)
        }
    }

    private func stopSelecting() { (isSelecting, chosen) = (false, []) }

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

    /// Apps that a backup had, but whose files weren't in it.
    @ViewBuilder private var waitingSection: some View {
        let waiting = model.library.waiting.filter { $0.copyOf == nil }
        if !waiting.isEmpty {
            Section {
                ForEach(waiting) { recipe in
                    AdaptiveRow {
                        let listing = model.listing(for: recipe)
                        RemoteIcon(url: listing?.iconURL, size: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(recipe.name).font(.headline).oneLine()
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
    private func section(_ title: Text, _ apps: [LibraryApp], group: String? = nil) -> some View {
        if !apps.isEmpty {
            Section {
                ForEach(apps) { app in
                    if isSelecting {
                        let isChosen = chosen.contains(app.id)
                        Button { if isChosen { chosen.remove(app.id) } else { chosen.insert(app.id) } } label: {
                            HStack(spacing: 12) {
                                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                                    .font(.title3).foregroundStyle(isChosen ? AnyShapeStyle(Color.pinion) : AnyShapeStyle(.tertiary))
                                AppRow(app: app)
                            }
                        }
                        .tint(.primary)
                        .accessibilityAddTraits(isChosen ? .isSelected : [])
                    } else {
                        row(app)
                    }
                }
            } header: {
                HStack {
                    title
                    Text(apps.count, format: .number).foregroundStyle(.secondary)
                    if let group, !isSelecting {
                        Spacer()
                        Menu("Change Group", systemImage: "ellipsis") {
                            Button("Rename", systemImage: "pencil") {
                                groupName = group
                                renaming = group
                            }
                            Button("Remove Group", systemImage: "folder.badge.minus") { model.library.group(members(of: group), as: nil) }
                        }
                        .labelStyle(.iconOnly)
                    }
                }
            }
        }
    }

    private func row(_ app: LibraryApp) -> some View {
        let isPinned = app.isPinned == true
        return Button { model.sheet = .signing(app) } label: { AppRow(app: app) }
            .tint(.primary)
            .swipeActions(allowsFullSwipe: false) {
                Button("Remove", systemImage: "trash") { removing = app }.tint(.red)
            }
            .swipeActions(edge: .leading) {
                Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") { model.library.pin([app.id], !isPinned) }.tint(Color.pinion)
            }
            .contextMenu {
                Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") { model.library.pin([app.id], !isPinned) }
                groupMenu([app.id])
                Button("Select", systemImage: "checkmark.circle") { (isSelecting, chosen) = (true, [app.id]) }
                if app.following?.source != OwnUpdate.address.url {
                    Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicate(app.id) }
                }
                Button("Remove", systemImage: "trash", role: .destructive) { removing = app }
            }
    }
}

struct AppRow: View {
    let app: LibraryApp

    var body: some View {
        AdaptiveRow {
            AppIcon(app: app, size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.headline).oneLine()
                Text("\(app.details.version) • \(app.lastInstall?.bundleID ?? app.details.bundleID)")
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if app.awaitsInstall {
                // Updated, but only here so far.
                Text("Install").font(.subheadline.weight(.semibold)).foregroundStyle(Color.pinion)
            } else if let install = app.lastInstall {
                DaysLeft(until: install.expires, isShort: install.isShort)
            } else {
                Text("Sign").font(.subheadline.weight(.semibold)).foregroundStyle(Color.pinion)
            }
        }
        .contentShape(.rect)
    }
}

/// New apps on their way in. Updates show their progress where they're listed.
///
/// A view of its own, so that the rest of the library isn't drawn again with every bit of progress.
private struct DownloadsSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let items = model.downloads.items.filter { item in item.request.replaces.map { model.library[$0] == nil } ?? true }
        if !items.isEmpty {
            Section("Downloads") {
                ForEach(items) { item in
                    AdaptiveRow {
                        RemoteIcon(url: item.request.iconURL, size: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.request.name).font(.headline).oneLine()
                            DownloadStatus(item: item)
                        }
                        Spacer(minLength: 8)
                        DownloadProgress(item: item)
                    }
                }
            }
        }
    }
}

/// How long until something ends, coloured by how soon that is.
struct DaysLeft: View {
    let until: Date
    /// A week is all there is, so it's no cause for alarm.
    var isShort = false

    var body: some View {
        let days = max(0, Int(until.timeIntervalSinceNow / 86400))
        Text(until < .now ? "Expired" : days == 0 ? "Under a day" : "\(days) days")
            .font(.footnote.weight(.semibold))
            .monospacedDigit()
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 10).padding(.vertical, 5)
            .foregroundStyle(color(days))
            .background(color(days).opacity(0.15), in: .capsule)
            .accessibilityLabel(until < .now ? "Expired" : days == 0 ? "Under a day" : "\(days) days left")
    }

    private func color(_ days: Int) -> Color {
        if days < (isShort ? 1 : 7) { return .red }
        return days < (isShort ? 3 : 30) ? .orange : .green
    }
}

struct AppIcon: View {
    @Environment(AppModel.self) private var model
    let app: LibraryApp
    let size: CGFloat

    var body: some View {
        Group {
            // Read from the library, as the app here may be from before an icon was chosen.
            let current = model.library[app.id] ?? app
            let file = current.iconChosen == nil ? model.library.icon(for: app.id) : model.library.chosenIcon(for: app.id)
            if let image = IconCache.image(at: file, version: current.iconChosen ?? current.added) {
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
            if model.certificates.all.isEmpty {
                NavigationLink { Locked { AccountGuideView() } } label: {
                    row("Or use an Apple Account", "Free ones work too, for three apps at a time", "person.crop.circle")
                }
            }
            if !model.localCertificate.isTrusted, !model.usesLink(model.certificates.preferred) {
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
