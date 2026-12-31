import PinionSources
import SwiftUI

/// Sources that stopped working, moved or went quiet, each with what can be done about it.
struct SourceHealthView: View {
    @Environment(AppModel.self) private var model
    @State private var isChecking = false
    @State private var hasChecked = false

    var body: some View {
        let issues = model.sources.issues
        List {
            ForEach(issues) { SourceIssueSection(source: $0.source, issue: $0.issue) }
            Section {
                Button {
                    isChecking = true
                    Task {
                        await model.sources.examine()
                        (isChecking, hasChecked) = (false, true)
                    }
                } label: {
                    if isChecking { Label { Text("Checking") } icon: { ProgressView() } } else { Label("Check Every Source", systemImage: "stethoscope") }
                }
                .disabled(isChecking)
            } footer: {
                if hasChecked, issues.isEmpty { Text("All of your sources work, and the newest apps in them can be downloaded.") } else {
                    Text("Loads every source again, and makes sure that the newest apps in it can still be downloaded.")
                }
            }
        }
        .overlay {
            if issues.isEmpty, !isChecking, !hasChecked {
                ContentUnavailableView("Nothing to Fix", systemImage: "checkmark.circle", description: Text("Sources that stop working, move or go quiet show up here."))
                    .allowsHitTesting(false)
            }
        }
        .navigationTitle("Source Health")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SourceIssueSection: View {
    private enum Search { case none, looking, nothing, moving }

    @Environment(AppModel.self) private var model
    let source: SavedSource
    let issue: SourceIssue
    @State private var search = Search.none
    @State private var found: SourceAddress?

    var body: some View {
        Section {
            HStack(spacing: 12) {
                RemoteIcon(url: source.feed?.iconURL, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.name).font(.headline).lineLimit(1)
                    Text(explanation).font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let address = moved {
                LabeledContent("New Address") { Text(address.url.absoluteString).font(.footnote).textSelection(.enabled) }
                Button("Use New Address", systemImage: "arrow.right.circle") {
                    search = .moving
                    Task {
                        await model.moveSource(source.url, to: address)
                        search = .none
                    }
                }
                .disabled(search == .moving)
            } else if isBroken {
                switch search {
                case .looking: Label { Text("Looking") } icon: { ProgressView() }
                case .nothing: Text("Pinion couldn’t find a new address. The source’s own website may have one.").font(.footnote).foregroundStyle(.secondary)
                default:
                    Button("Look for a New Address", systemImage: "magnifyingglass") {
                        search = .looking
                        Task {
                            found = await model.sources.findNewAddress(of: source)
                            search = found == nil ? .nothing : .none
                        }
                    }
                }
            } else {
                Button("Keep It", systemImage: "checkmark") {
                    model.sources.note(source.url) { health in
                        health.missing = nil
                        if case .quiet = issue { health.ignoresAge = true }
                    }
                }
            }
            Button("Remove Source", systemImage: "trash", role: .destructive) { model.sources.remove(source.url) }
        } footer: {
            let count = model.library.apps.count { $0.following?.source == source.url }
            if count > 0 { Text("Apps in your library that get their updates here: \(count)") }
        }
    }

    private var moved: SourceAddress? {
        if case .moved(let address) = issue { return address }
        return found
    }

    private var isBroken: Bool { if case .failing = issue { true } else { false } }

    private var explanation: String {
        switch issue {
        case .moved: String(localized: "The server says that it’s at a new address from now on.")
        case .failing(let since): String(localized: "It hasn’t worked since \(since.formatted(date: .abbreviated, time: .omitted)). \(source.problem ?? "")")
        case .missing(let names): String(localized: "These can’t be downloaded any more: \(names.formatted(.list(type: .and)))")
        case .quiet(let since): String(localized: "Nothing new since \(since.formatted(date: .abbreviated, time: .omitted)). Its apps still work, but may not get updates.")
        }
    }
}
