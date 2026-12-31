import PinionSources
import SwiftUI

/// Sources to choose from, each with what it has right now.
struct SourceLibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var loaded: [URL: Result<SourceFeed, any Error>] = [:]
    @State private var search = ""

    var body: some View {
        let groups = groups
        NavigationStack {
            List {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.sources) { source in
                            NavigationLink(value: source) { SuggestedSourceRow(source: source, result: result(source)) }
                        }
                    } header: {
                        Text(group.name)
                    } footer: {
                        if let note = group.note { Text(note) }
                    }
                }
                if search.isEmpty {
                    Section {} footer: {
                        Text("These sources belong to other people, not to Pinion. You can add any other with its address.")
                    }
                }
            }
            .overlay { if groups.isEmpty { ContentUnavailableView.search(text: search) } }
            .searchable(text: $search)
            .navigationTitle("Source Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
            .navigationDestination(for: SuggestedSource.self) { SuggestedSourceView(source: $0, result: result($0)) }
            .refreshable { await load(again: true) }
            .task { await load() }
        }
    }

    private var groups: [SuggestedSource.Group] {
        guard !search.isEmpty else { return SuggestedSource.groups }
        return SuggestedSource.groups.compactMap { group in
            let sources = group.sources.filter { $0.name.localizedStandardContains(search) || $0.about.localizedStandardContains(search) }
            return sources.isEmpty ? nil : SuggestedSource.Group(name: group.name, note: group.note, sources: sources)
        }
    }

    private func result(_ source: SuggestedSource) -> Result<SourceFeed, any Error>? {
        loaded[source.url] ?? model.sources[source.url]?.feed.map { .success($0) }
    }

    private func load(again: Bool = false) async {
        let wanted = SuggestedSource.groups.flatMap(\.sources).filter { again || result($0) == nil }
        await withTaskGroup(of: (URL, Result<SourceFeed, any Error>)?.self) { group in
            for source in wanted {
                group.addTask {
                    guard let address = SourceAddress(source.address) else { return nil }
                    do {
                        return (address.url, .success(try await SourceStore.fetch(address)))
                    } catch {
                        // Closing the list isn't a problem with the source.
                        return Task.isCancelled ? nil : (address.url, .failure(error))
                    }
                }
            }
            for await case let (url, result)? in group { loaded[url] = result }
        }
    }
}

private struct SuggestedSourceRow: View {
    let source: SuggestedSource
    let result: Result<SourceFeed, any Error>?

    var body: some View {
        HStack(spacing: 12) {
            SuggestedSourceIcon(source: source, result: result, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(source.name).font(.headline)
                Text(source.about).font(.footnote).foregroundStyle(.secondary)
                SuggestedSourceStatus(result: result)
            }
            Spacer(minLength: 8)
            AddSourceButton(source: source)
        }
    }
}

private struct SuggestedSourceIcon: View {
    let source: SuggestedSource
    let result: Result<SourceFeed, any Error>?
    let size: CGFloat

    var body: some View {
        if let url = (try? result?.get())?.iconURL {
            RemoteIcon(url: url, size: size)
        } else {
            Image(systemName: source.symbol)
                .font(.system(size: size * 0.42)).foregroundStyle(Color.pinion)
                .frame(width: size, height: size)
                .background(Color.pinion.opacity(0.12), in: .rect(cornerRadius: size * 0.23, style: .continuous))
                .accessibilityHidden(true)
        }
    }
}

private struct SuggestedSourceStatus: View {
    let result: Result<SourceFeed, any Error>?

    var body: some View {
        switch result {
        case .success(let feed):
            Text([
                feed.apps.count == 1 ? String(localized: "1 app") : String(localized: "\(feed.apps.count) apps"),
                feed.apps.compactMap { $0.versions[0].date }.max()?.formatted(date: .abbreviated, time: .omitted),
            ].compactMap(\.self).joined(separator: " • "))
            .font(.footnote).foregroundStyle(.secondary)
        case .failure(let error):
            Label(error.said, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
        case nil:
            EmptyView()
        }
    }
}

private struct AddSourceButton: View {
    @Environment(AppModel.self) private var model
    let source: SuggestedSource
    @State private var isAdding = false
    @State private var problem: String?

    var body: some View {
        Group {
            if model.sources[source.url] != nil {
                Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Color.pinion)
                    .accessibilityLabel("Added")
            } else if isAdding {
                ProgressView()
            } else {
                Button("Add", action: add)
                    .buttonStyle(.bordered).buttonBorderShape(.capsule)
                    .accessibilityLabel("Add \(source.name)")
            }
        }
        .alert("Couldn’t Add Source", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {} message: {
            Text(problem ?? "")
        }
    }

    private func add() {
        isAdding = true
        Task {
            let isFirst = model.sources.all.isEmpty
            let problems = await model.sources.add(source.address)
            isAdding = false
            problem = problems.first
            if isFirst, !model.sources.all.isEmpty { await model.alerts.ask() }
        }
    }
}

/// What a source has, before adding it.
private struct SuggestedSourceView: View {
    let source: SuggestedSource
    let result: Result<SourceFeed, any Error>?

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    SuggestedSourceIcon(source: source, result: result, size: 76)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(source.name).font(.title3.bold())
                        Text(source.about).font(.subheadline).foregroundStyle(.secondary)
                        AddSourceButton(source: source)
                    }
                }
            }
            .listRowBackground(Color.clear)
            switch result {
            case .success(let feed):
                Section("Apps") {
                    ForEach(feed.apps) { app in
                        HStack(spacing: 12) {
                            RemoteIcon(url: app.iconURL, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name).font(.headline).lineLimit(1)
                                if let subtitle = app.subtitle { Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
                                Text([app.versions[0].version, app.versions[0].date?.formatted(date: .abbreviated, time: .omitted)].compactMap(\.self).joined(separator: " • "))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if feed.apps.count == 1, let notes = feed.apps[0].versions[0].notes {
                    Section("What’s New in \(feed.apps[0].versions[0].version)") { LongText(text: notes, isNotes: true, lines: 12) }
                }
            case .failure: Section { SuggestedSourceStatus(result: result) }
            case nil: Section { ProgressView().frame(maxWidth: .infinity) }
            }
            Section("Address") {
                Text(source.url.absoluteString).font(.footnote).textSelection(.enabled)
            }
        }
        .navigationTitle(source.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
