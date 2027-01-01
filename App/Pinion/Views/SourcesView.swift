import PinionSources
import SwiftUI

struct SourcesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.sourcePath) {
            List {
                if model.sources.all.count > 1 {
                    NavigationLink(value: AppModel.SourceRoute.all) {
                        SourceRow(name: String(localized: "All Apps"), detail: count(model.sources.all.reduce(0) { $0 + ($1.feed?.apps.count ?? 0) })) {
                            Image(systemName: "square.stack.3d.up.fill")
                                .font(.title2).foregroundStyle(Color.onPinion)
                                .frame(width: 44, height: 44)
                                .background(Color.pinion, in: .rect(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
                if !model.sources.all.isEmpty {
                    Button { model.sheet = .sourceLibrary } label: {
                        SourceRow(name: String(localized: "Source Library"), detail: String(localized: "LiveContainer, emulators, tools and more")) {
                            Image(systemName: "books.vertical.fill")
                                .font(.title2).foregroundStyle(Color.pinion)
                                .frame(width: 44, height: 44)
                                .background(Color.pinion.opacity(0.15), in: .rect(cornerRadius: 10, style: .continuous))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .tint(.primary)
                }
                let issues = model.sources.issues.count
                if issues > 0 {
                    NavigationLink(value: AppModel.SourceRoute.health) {
                        Label {
                            Text(issues == 1 ? "1 source needs a look" : "\(issues) sources need a look")
                        } icon: {
                            Image(systemName: "stethoscope").foregroundStyle(.orange)
                        }
                    }
                }
                Section {
                    ForEach(model.sources.all) { source in
                        NavigationLink(value: AppModel.SourceRoute.source(source.url)) {
                            SourceRow(name: source.name, detail: source.feed.map(detail) ?? String(localized: "Not loaded yet"), problem: source.problem) {
                                RemoteIcon(url: source.feed?.iconURL, size: 44)
                            }
                        }
                        .contextMenu {
                            Button("Copy Address", systemImage: "document.on.document") { UIPasteboard.general.url = source.url }
                            ShareLink(item: source.url)
                        }
                    }
                    .onDelete { places in places.map { model.sources.all[$0].url }.forEach(model.sources.remove) }
                    .onMove(perform: model.sources.move)
                }
            }
            .overlay {
                if model.sources.all.isEmpty {
                    ContentUnavailableView {
                        Label("No Sources", systemImage: "globe")
                    } description: {
                        Text("A source is a list of apps on the web. Pick one from the library, or add your own by its address.")
                    } actions: {
                        Button { model.sheet = .sourceLibrary } label: { Text("Browse Library").foregroundStyle(Color.onPinion) }.buttonStyle(.borderedProminent)
                        Button("Add by Address") { model.sheet = .newSource }
                    }
                }
            }
            .navigationTitle("Sources")
            .refreshable { await model.refresh() }
            .toolbar {
                if !model.sources.all.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationLink(value: AppModel.SourceRoute.health) { Label("Source Health", systemImage: "stethoscope") }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Source", systemImage: "plus") { model.sheet = .newSource }
                }
            }
            .navigationDestination(for: AppModel.SourceRoute.self) { route in
                switch route {
                case .health: SourceHealthView()
                case .all: SourceAppsView(title: String(localized: "All Apps"), sources: model.sources.all)
                case .source(let url):
                    let source = model.sources[url]
                    SourceAppsView(title: source?.name ?? "", sources: source.map { [$0] } ?? [])
                case .app(let url, let id):
                    if let app = model.sources[url]?.feed?.apps.first(where: { $0.id == id }) {
                        SourceAppView(app: app, source: url)
                    } else {
                        ContentUnavailableView("No Longer Listed", systemImage: "questionmark.app")
                    }
                }
            }
        }
    }

    /// Sources with a single app are about that app.
    private func detail(_ feed: SourceFeed) -> String { feed.apps.count == 1 ? feed.apps[0].subtitle ?? count(1) : count(feed.apps.count) }

    private func count(_ apps: Int) -> String { apps == 1 ? String(localized: "1 app") : String(localized: "\(apps) apps") }
}

private struct SourceRow<Icon: View>: View {
    let name: String
    let detail: String
    var problem: String?
    @ViewBuilder let icon: Icon

    var body: some View {
        HStack(spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.headline).oneLine()
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange).lineLimit(2)
                } else {
                    Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
    }
}

struct NewSourceView: View {
    private enum Kind { case address, project }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var kind = Kind.address
    @State private var text = ""
    @State private var search = ""
    @State private var found: [GitHub.Project] = []
    @State private var includesEarly = false
    @State private var problems: [String] = []
    @State private var isAdding = false
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Kind", selection: $kind) {
                        Text("Address").tag(Kind.address)
                        Text("GitHub Project").tag(Kind.project)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                switch kind {
                case .address: addressSection
                case .project: projectSections
                }
            }
            .disabled(isAdding)
            .navigationTitle("New Source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isAdding { ProgressView() } else {
                        Button("Add", systemImage: "checkmark") { if kind == .address { add() } else { addProject(search) } }.disabled(!canAdd)
                    }
                }
            }
            .onAppear {
                isFocused = true
                #if DEBUG
                if let words = Pictures.search { (kind, search, isFocused) = (.project, words, false) }
                #endif
            }
            .onChange(of: kind) { problems = [] }
        }
        .presentationDetents([.medium, .large])
    }

    private var addressSection: some View {
        Section {
            TextField("Address", text: $text, axis: .vertical)
                .lineLimit(1...8)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($isFocused)
            PasteButton(payloadType: String.self) { strings in
                text = (text.isEmpty ? "" : text + "\n") + strings.joined(separator: "\n")
            }
        } footer: {
            footer("Any AltStore-style source works. You can paste several at once.")
        }
    }

    @ViewBuilder private var projectSections: some View {
        Section {
            TextField("Search, or owner/project", text: $search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            Toggle("Include Pre-releases", isOn: $includesEarly)
        } footer: {
            footer("For projects that put an IPA in their releases. Each new release is an update.")
        }
        // Waits for a pause in the typing.
        .task(id: search) {
            guard search.count >= 3 else { return found = [] }
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            do {
                let result = try await GitHubAccess.search(search)
                if !Task.isCancelled { (found, problems) = (result, []) }
            } catch {
                if !Task.isCancelled { problems = [error.said] }
            }
        }
        if !found.isEmpty {
            Section("Projects") {
                ForEach(found) { project in
                    Button { addProject(project.id) } label: {
                        HStack(spacing: 12) {
                            RemoteIcon(url: project.iconURL, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(project.id).font(.headline).lineLimit(1).truncationMode(.middle)
                                if let about = project.about { Text(about).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
                            }
                            Spacer(minLength: 8)
                            Label(project.stars.formatted(.number.notation(.compactName)), systemImage: "star")
                                .font(.footnote).foregroundStyle(.secondary)
                                .accessibilityLabel("\(project.stars) stars")
                        }
                        .contentShape(.rect)
                    }
                    .tint(.primary)
                }
            }
        }
    }

    @ViewBuilder private func footer(_ hint: LocalizedStringKey) -> some View {
        if problems.isEmpty { Text(hint) } else { Text(problems.joined(separator: "\n")).foregroundStyle(.red) }
    }

    private var canAdd: Bool {
        if kind == .address { return !text.allSatisfy(\.isWhitespace) }
        if case .gitHub? = SourceAddress(search) { return true }
        return false
    }

    private func addProject(_ id: String) {
        finish {
            do {
                try await model.sources.addProject(id, early: includesEarly)
                return []
            } catch {
                return ["\(id): \(error.said)"]
            }
        }
    }

    private func add() { finish { await model.sources.add(text) } }

    private func finish(_ work: @escaping @MainActor () async -> [String]) {
        isAdding = true
        Task {
            let isFirst = model.sources.all.isEmpty
            problems = await work()
            isAdding = false
            if isFirst, !model.sources.all.isEmpty { await model.alerts.ask() }
            if problems.isEmpty { dismiss() }
        }
    }
}

/// The apps of one source, or of several together.
struct SourceAppsView: View {
    private struct Listing: Identifiable {
        let source: URL
        let app: SourceApp
        var id: AppModel.SourceRoute { .app(source, app.id) }
    }

    @Environment(AppModel.self) private var model
    let title: String
    let sources: [SavedSource]
    @State private var search = ""
    @AppStorage("sourceOrder") private var order = "source"

    var body: some View {
        let listings = listings
        List(listings) { listing in
            NavigationLink(value: listing.id) {
                AdaptiveRow {
                    RemoteIcon(url: listing.app.iconURL, size: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(listing.app.name).font(.headline).oneLine()
                        Text(listing.app.subtitle ?? listing.app.developer ?? listing.app.bundleID)
                            .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        Text(details(listing.app)).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    GetButton(app: listing.app, source: listing.source)
                }
            }
        }
        .overlay {
            if listings.isEmpty, !search.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search)
        .refreshable { await model.refresh() }
        .toolbar {
            Menu("Sort", systemImage: "arrow.up.arrow.down") {
                Picker("Sort", selection: $order) {
                    Text("As Listed").tag("source")
                    Text("Name").tag("name")
                    Text("Newest").tag("date")
                }
            }
        }
    }

    private var listings: [Listing] {
        let all = sources.flatMap { source in (source.feed?.apps ?? []).map { Listing(source: source.url, app: $0) } }
            .filter { search.isEmpty || $0.app.name.localizedStandardContains(search) || $0.app.bundleID.localizedStandardContains(search) || ($0.app.developer ?? "").localizedStandardContains(search) }
        switch order {
        case "name": return all.sorted { $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending }
        case "date": return all.sorted { ($0.app.versions[0].date ?? .distantPast) > ($1.app.versions[0].date ?? .distantPast) }
        default: return all
        }
    }

    private func details(_ app: SourceApp) -> String {
        let latest = app.versions[0]
        return [latest.version, latest.date?.formatted(date: .abbreviated, time: .omitted)].compactMap(\.self).joined(separator: " • ")
    }
}

struct SourceAppView: View {
    @Environment(AppModel.self) private var model
    let app: SourceApp
    let source: URL

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    RemoteIcon(url: app.iconURL, size: 76)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(app.name).font(.title3.bold())
                        if let developer = app.developer { Text(developer).font(.subheadline).foregroundStyle(.secondary) }
                        GetButton(app: app, source: source)
                    }
                }
                if let item = model.downloads.item(for: app, from: source), !item.isActive { DownloadStatus(item: item) }
            }
            .listRowBackground(Color.clear)
            if !app.screenshots.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(app.screenshots, id: \.self) { url in
                            AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { Color.secondary.opacity(0.12).frame(width: 150) }
                                .frame(height: 320)
                                .clipShape(.rect(cornerRadius: 16, style: .continuous))
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .listRowBackground(Color.clear)
                .listRowInsets(.init())
                .accessibilityLabel("Screenshots")
            }
            if let about = app.about ?? app.subtitle {
                Section("About") { LongText(text: about) }
            }
            if let notes = app.versions[0].notes {
                Section("What’s New in \(app.versions[0].version)") { LongText(text: notes, isNotes: true, lines: 12) }
            }
            Section("Versions") {
                // The newest one's notes are already above.
                ForEach(app.versions.prefix(30), id: \.self) { VersionRow(app: app, version: $0, source: source, showsNotes: $0 != app.versions[0]) }
            }
            Section {
                LabeledContent("Bundle ID") { Text(app.bundleID).textSelection(.enabled) }
                LabeledContent("Source", value: model.sources[source]?.name ?? "")
            }
        }
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct VersionRow: View {
    @Environment(AppModel.self) private var model
    let app: SourceApp
    let version: SourceVersion
    let source: URL
    let showsNotes: Bool

    var body: some View {
        let runs = version.runs(on: UIDevice.current.systemVersion)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(version.version).font(.headline)
                    Text(details).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                if !runs {
                    Text("Needs iOS \(version.minimumOS ?? "")").font(.footnote).foregroundStyle(.secondary)
                } else if model.libraryApp(for: app, from: source)?.following == Following(app, version, from: source) {
                    Text("In Library").font(.footnote).foregroundStyle(.secondary)
                } else {
                    Button("Get") { model.download(app, version, from: source) }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule)
                        .disabled(model.downloads.item(for: app, from: source)?.isActive == true)
                        .accessibilityLabel("Get version \(version.version)")
                }
            }
            if showsNotes, let notes = version.notes { LongText(text: notes, isNotes: true).font(.subheadline) }
        }
    }

    private var details: String {
        [
            version.date?.formatted(date: .abbreviated, time: .omitted),
            version.size.map { $0.formatted(.byteCount(style: .file)) },
        ].compactMap(\.self).joined(separator: " • ")
    }
}

/// A few lines, and the rest on tapping it.
struct LongText: View {
    let text: String
    /// Whether to make the titles in it stand out.
    var isNotes = false
    var lines = 4
    @State private var isOpen = false
    /// Whether there's more of it than fits.
    @State private var isCut = false

    private var whole: Text { isNotes ? Text(notes: text) : Text(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            whole
                .lineLimit(isOpen ? nil : lines)
                .background {
                    // All of it only fits behind the part that's shown if that is all of it.
                    ViewThatFits(in: .vertical) {
                        whole.hidden()
                        Color.clear.onAppear { isCut = true }
                    }
                    .accessibilityHidden(true)
                }
            if isCut { Text(isOpen ? "Less" : "More").font(.footnote.weight(.semibold)).foregroundStyle(Color.pinion).accessibilityHidden(true) }
        }
        .contentShape(.rect)
        .onTapGesture { if isCut { withAnimation { isOpen.toggle() } } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCut ? .isButton : [])
        .accessibilityHint(isCut ? isOpen ? "Shows less" : "Shows everything" : "")
    }
}

extension Text {
    /// Release notes, with their titles in bold.
    init(notes: String) {
        let lines = notes.components(separatedBy: "\n")
        let titles = ReleaseNotes.titles(in: lines)
        var result = AttributedString()
        for (index, line) in lines.enumerated() {
            var part = AttributedString(line + (index == lines.count - 1 ? "" : "\n"))
            if titles.contains(index) { part.inlinePresentationIntent = .stronglyEmphasized }
            result += part
        }
        self.init(result)
    }
}
