import PinionSources
import SwiftUI

/// Shows what a link wants to add, and where it's from, before anything happens.
struct LinkView: View {
    private enum Found {
        case source(SourceFeed)
        case app(SourceApp, SourceVersion)
        case file(name: String, size: Int64?)
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let link: PinionLink
    @State private var found: Found?
    @State private var problem: String?
    @State private var addsSource = true
    @State private var isAdding = false

    var body: some View {
        NavigationStack {
            Form {
                if let problem {
                    Section { Label { Text(problem) } icon: { Image(systemName: "xmark.octagon.fill").foregroundStyle(.red) } }
                } else if let found {
                    summary(found)
                } else {
                    Section { HStack(spacing: 12) { ProgressView(); Text("Looking at \(link.host)") } }
                }
                Section {
                    LabeledContent("From", value: link.host)
                    LabeledContent("Address") { Text(address.absoluteString).font(.footnote).textSelection(.enabled) }
                } footer: {
                    if address.scheme == "http" {
                        Text("This address isn’t encrypted, so others on the network could change what you get.").foregroundStyle(.orange)
                    } else {
                        Text("A link can come from anyone. Only go on if you trust this website.")
                    }
                }
            }
            .disabled(isAdding)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isAdding { ProgressView() } else if let found { Button(button(found)) { accept(found) } }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task { await look() }
    }

    private var address: URL {
        switch link {
        case .source(let source), .app(let source, _): source.url
        case .file(let url): url
        // These never get here.
        case .certificate, .wantsCertificate: URL(filePath: "/")
        }
    }

    private var title: LocalizedStringKey { if case .source = link { "Add This Source?" } else { "Get This App?" } }

    private func button(_ found: Found) -> LocalizedStringKey {
        if case .source = found { return model.sources[address] == nil ? "Add" : "Open" }
        return "Download"
    }

    @ViewBuilder private func summary(_ found: Found) -> some View {
        switch found {
        case .source(let feed):
            Section {
                row(feed.iconURL, feed.name, String(localized: "\(feed.apps.count) apps"))
            } footer: {
                if model.sources[address] != nil { Text("You have this source already.") }
            }
        case .app(let app, let version):
            Section {
                row(app.iconURL, app.name, [version.version, version.size.map { $0.formatted(.byteCount(style: .file)) }].compactMap(\.self).joined(separator: " • "))
                if case .app(let source, _) = link, model.sources[source.url] == nil { Toggle("Add Its Source for Updates", isOn: $addsSource) }
            }
        case .file(let name, let size):
            Section {
                row(nil, name, size.map { $0.formatted(.byteCount(style: .file)) } ?? String(localized: "Size not given"))
            } footer: {
                Text("None of your sources list this file, so it won’t get updates.")
            }
        }
    }

    private func row(_ icon: URL?, _ name: String, _ detail: String) -> some View {
        HStack(spacing: 14) {
            RemoteIcon(url: icon, size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func look() async {
        do {
            switch link {
            case .source(let source):
                found = .source(try await SourceStore.fetch(source))
            case .app(let source, let wanted):
                let feed = try await SourceStore.fetch(source)
                guard let app = feed.apps.first(where: { $0.bundleID == wanted }) ?? feed.apps.first(where: { $0.name.localizedCaseInsensitiveCompare(wanted) == .orderedSame }) else {
                    throw SourceError(String(localized: "\(feed.name) doesn’t have this app."))
                }
                guard let version = app.latest(for: UIDevice.current.systemVersion) else { throw SourceError(String(localized: "\(app.name) doesn’t run on this version of iOS.")) }
                found = .app(app, version)
            case .file(let url):
                if let known = model.listing(of: url) { return found = .app(known.app, known.version) }
                var request = URLRequest(url: url, timeoutInterval: 15)
                request.httpMethod = "HEAD"
                // Not every server answers this, and the download may still work.
                let response = try? await URLSession.shared.data(for: request).1 as? HTTPURLResponse
                if response?.statusCode == 404 { throw SourceError(String(localized: "There’s nothing at this address.")) }
                let size = response.flatMap { (200..<300).contains($0.statusCode) && $0.expectedContentLength > 0 ? $0.expectedContentLength : nil }
                let name = url.deletingPathExtension().lastPathComponent
                found = .file(name: name.isEmpty || name == "/" ? link.host : name, size: size)
            case .certificate, .wantsCertificate: break
            }
        } catch is CancellationError {
        } catch {
            problem = error.said
        }
    }

    private func accept(_ found: Found) {
        switch (found, link) {
        case (.source, .source(let source)):
            Task { if await add(source) { (model.page, model.sourcePath) = (.sources, [.source(source.url)]); dismiss() } }
        case (.app(let app, let version), .app(let source, _)):
            Task {
                if addsSource, model.sources[source.url] == nil { guard await add(source) else { return } }
                model.download(app, version, from: source.url)
                finish()
            }
        case (.app(let app, let version), .file(let url)):
            if let known = model.listing(of: url) { model.download(app, version, from: known.source) }
            finish()
        case (.file(let name, let size), .file(let url)):
            model.download(url, name: name, size: size)
            finish()
        default: break
        }
    }

    private func add(_ source: SourceAddress) async -> Bool {
        guard model.sources[source.url] == nil else { return true }
        isAdding = true
        defer { isAdding = false }
        let problems = await model.sources.add(source.url.absoluteString)
        problem = problems.first
        return problems.isEmpty
    }

    private func finish() {
        model.page = .library
        dismiss()
    }
}
