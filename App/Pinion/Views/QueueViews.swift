import SwiftUI

/// Shows how far along a run of installs is.
struct QueueView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let queue = model.queue
        let isGoing = queue.isRunning || model.wantsOwn
        NavigationStack {
            List {
                Section {
                    ForEach(queue.items) { item in
                        if let app = model.library[item.id] {
                            AdaptiveRow {
                                AppIcon(app: app, size: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.name).font(.headline).oneLine()
                                    Text(detail(item)).font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                status(item)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    if model.wantsOwn, let item = model.ownDownload {
                        HStack {
                            Text("Pinion").font(.headline)
                            Spacer()
                            DownloadProgress(item: item)
                        }
                    }
                } footer: {
                    if queue.isRunning { Text("Tap Install each time iOS asks. If you tap Cancel, tap Skip here to go on.") }
                }
            }
            .navigationTitle(isGoing ? "Installing" : "Done")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if queue.isRunning { Button("Stop") { queue.stop(with: model) } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if queue.isRunning { Button("Skip") { queue.skip(with: model) } } else {
                        Button("Done", systemImage: "checkmark") { dismiss() }
                    }
                }
            }
        }
        .interactiveDismissDisabled(queue.isRunning)
    }

    private func detail(_ item: InstallQueue.Item) -> String {
        switch item.state {
        case .waiting: String(localized: "Waiting")
        case .skipped: String(localized: "Skipped")
        case .sent: String(localized: "Sent to iOS")
        case .failed(let message), .held(let message): message
        case .active:
            switch model.installer.step(for: item.id) {
            case .preparing: String(localized: "Asking Apple for a profile")
            case .signing: String(localized: "Signing")
            case .asking: String(localized: "Waiting for you to tap Install")
            case .sending: model.installer.isDirect ? String(localized: "Installing") : String(localized: "Sending to iOS")
            default: String(localized: "Getting ready")
            }
        }
    }

    @ViewBuilder private func status(_ item: InstallQueue.Item) -> some View {
        switch item.state {
        case .waiting: Image(systemName: "clock").foregroundStyle(.tertiary)
        case .active: ProgressView()
        case .sent: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .skipped: Image(systemName: "forward.end").foregroundStyle(.secondary)
        case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        case .held: Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
        }
    }
}

/// Moves installed apps over to another certificate.
struct ResignView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var certificateID: UUID?
    /// The ones to start with, or none for whichever aren't signed with it yet.
    var only: [UUID]?
    @State private var left: Set<UUID> = []
    @State private var includesOwn = true
    @State private var brings = true

    private var certificate: SavedCertificate? { model.certificates[certificateID] ?? model.certificates.preferred }
    private func usesIt(_ app: LibraryApp) -> Bool { app.lastInstall.map { install in certificate.map { install.expires == $0.expires(for: install.bundleID) && !isRenewed($0) } ?? false } ?? false }
    /// One from an account gets new profiles, so signing with it again always helps.
    private func isRenewed(_ certificate: SavedCertificate) -> Bool { model.accounts.owns(certificate) }
    private var installed: [LibraryApp] {
        model.library.apps.filter { $0.lastInstall != nil }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let chosen = installed.filter { !left.contains($0.id) }
        let own = model.canReinstallOwn && certificate?.profile.teamID == OwnSignature.profile?.teamID ?? certificate?.profile.teamID
        let moving = chosen.filter { model.startsOver($0, with: certificate) != nil }
        NavigationStack {
            Form {
                Section {
                    Picker("Certificate", selection: Binding(get: { certificate?.id }, set: { certificateID = $0 })) {
                        ForEach(model.certificates.all) { Text($0.title).tag(Optional($0.id)) }
                    }
                    if let certificate { LabeledContent("Time Left") { DaysLeft(until: certificate.expires) } }
                } header: {
                    Text("Sign With")
                } footer: {
                    Text("This becomes the one for new apps too.")
                }
                Section {
                    ForEach(installed) { app in
                        Toggle(isOn: Binding(get: { !left.contains(app.id) }, set: { if $0 { left.remove(app.id) } else { left.insert(app.id) } })) {
                            HStack(spacing: 12) {
                                AppIcon(app: app, size: 36)
                                VStack(alignment: .leading) {
                                    Text(app.name)
                                    if usesIt(app) { Text("Uses it already").font(.footnote).foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }
                    if own { Toggle("Pinion itself", isOn: $includesOwn) }
                } header: {
                    Text("Apps")
                } footer: {
                    moving.isEmpty
                        ? Text("Each keeps its data, name and mods. iOS asks about every one, and Pinion goes last, as installing it closes it.")
                        : Text("Each keeps its name and mods. Pinion goes last, as installing it closes it.")
                }
                if !moving.isEmpty {
                    Section {
                        Toggle(isOn: $brings) { Label("Bring Their Data Along", systemImage: "arrow.right.arrow.left") }.disabled(!model.canMoveData)
                    } footer: {
                        if model.canMoveData { StillTested() }
                        model.canMoveData
                            ? Text("To iOS, these become new apps: \(moving.map(\.name).formatted(.list(type: .and))). Pinion copies their files and settings over, and removes the old ones. You may have to sign in to them again.")
                            : Text("To iOS, these become new apps, and start with none of their data: \(moving.map(\.name).formatted(.list(type: .and))). Pair this iPhone in Settings › Apple Account, and Pinion can bring it along.")
                    }
                }
            }
            .navigationTitle("Sign Again")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") {
                        guard let certificate else { return }
                        for app in moving { model.moves.wanted[app.id] = brings && model.canMoveData ? model.startsOver(app, with: certificate).map { .init(from: $0) } : nil }
                        model.resign(chosen.map(\.id), with: certificate, own: own && includesOwn)
                    }
                    .disabled(certificate == nil || !(model.usesLink(certificate) ? model.link.pairing != nil : model.localCertificate.isTrusted) || chosen.isEmpty && !(own && includesOwn))
                }
            }
            .task {
                // What's signed with it already doesn't need it.
                left = Set(installed.filter { app in only.map { !$0.contains(app.id) } ?? usesIt(app) }.map(\.id))
                if only != nil { includesOwn = false }
            }
        }
    }
}
