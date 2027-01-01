import PinionSources
import SwiftUI

/// Everything about Pinion itself: its version, its updates and who made it.
struct AboutView: View {
    @Environment(AppModel.self) private var model
    @State private var isJoining = false
    @State private var isGoingBack = false

    static let project = URL(string: "https://github.com/cisxxc/pinion")!
    static let website = URL(string: "https://cisxxc.github.io/pinion/")!
    private static let creator = URL(string: "https://github.com/cisxxc")!

    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    Image("Preview\(Appearance.shared.icon.rawValue)")
                        .resizable()
                        .frame(width: 96, height: 96)
                        .clipShape(.rect(cornerRadius: 22, style: .continuous))
                        .accessibilityHidden(true)
                    Text("Pinion").font(.title.bold())
                    Text("Version \(OwnUpdate.currentName)").foregroundStyle(.secondary)
                    Text("Signs and installs apps on your iPhone, with your own certificate or a free Apple Account.")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear)
            updateSection
            channelSection
            Section("Created By") {
                Link(destination: Self.creator) {
                    HStack(spacing: 12) {
                        AsyncImage(url: URL(string: "https://github.com/cisxxc.png?size=132")) { $0.resizable().scaledToFill() } placeholder: {
                            Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(Color.pinion)
                        }
                        .frame(width: 44, height: 44)
                        .clipShape(.circle)
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("cisxxc").font(.headline).foregroundStyle(Color.primary)
                            Text("github.com/cisxxc").font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        LeavesPinion()
                    }
                }
            }
            Section("Project") {
                link("Website", "globe", Self.website)
                link("Pinion on GitHub", "chevron.left.forwardslash.chevron.right", Self.project)
                link("Report a Problem", "ladybug", Self.project.appendingPathComponent("issues"))
                link("All Versions", "clock.arrow.circlepath", Self.project.appendingPathComponent("releases"))
            }
            Section {
                NavigationLink { AcknowledgementsView() } label: { Label("Acknowledgements", systemImage: "heart") }
                link("Licence: GPL-3.0", "doc.text", Self.project.appendingPathComponent("blob/stable/LICENSE"))
            } footer: {
                Text("Free and open source. No ads, no tracking, and nothing to buy.")
            }
        }
        .navigationTitle("Pinion")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.own.checkIfOld() }
        .refreshable { await model.own.check() }
    }

    private var updateSection: some View {
        let own = model.own
        return Section {
            if let version = own.version {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Version \(version.shown)").font(.headline)
                        Text([version.date?.formatted(date: .abbreviated, time: .omitted), version.size?.formatted(.byteCount(style: .file))].compactMap(\.self).joined(separator: " • "))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let item = model.ownDownload, item.isActive {
                        DownloadProgress(item: item)
                    } else {
                        Button("Update", action: model.updateOwn)
                            .font(.subheadline.weight(.semibold)).buttonStyle(.bordered).buttonBorderShape(.capsule)
                    }
                }
                if let item = model.ownDownload, !item.isActive { DownloadStatus(item: item) }
                if let notes = version.notes { LongText(text: notes, isNotes: true, lines: 12).font(.subheadline) }
            } else if own.isChecking {
                Label { Text("Checking for updates") } icon: { ProgressView() }
            } else if own.problem == nil, own.listing != nil {
                Label { Text("Pinion is up to date") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            }
            if let problem = own.problem {
                Label("Couldn’t check: \(problem)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            Button("Check for Updates") { Task { await own.check() } }.disabled(own.isChecking)
        } footer: {
            if own.version != nil { Text("Pinion signs its own update with your certificate. iOS closes it to put the new version in place, and your library stays.") }
        }
    }

    private var channelSection: some View {
        let own = model.own
        return Section {
            Picker(selection: Binding(get: { own.channel }, set: { new in
                if new == .beta { isJoining = true } else { Task { await own.choose(new) } }
            })) {
                Text("Stable").tag(OwnUpdate.Channel.stable)
                Text("Beta").tag(OwnUpdate.Channel.beta)
            } label: { Label("Versions to Get", systemImage: "arrow.trianglehead.branch") }
                .confirmationDialog("Get betas?", isPresented: $isJoining, titleVisibility: .visible) {
                    Button("Get Betas") { Task { await own.choose(.beta) } }
                } message: {
                    Text("They have new things first, and more goes wrong in them. Export a backup before you update.")
                }
            if own.channel == .beta {
                link("What to Test", "checklist", Self.project.appendingPathComponent("blob/stable/docs/testing.md"))
            }
            if let older = own.older {
                if let item = model.ownDownload, item.isActive { DownloadProgress(item: item) } else {
                    Button("Go Back to \(older.shown)", systemImage: "arrow.uturn.backward") { isGoingBack = true }
                        .confirmationDialog("Go back to \(older.shown)?", isPresented: $isGoingBack, titleVisibility: .visible) {
                            Button("Go Back", action: model.updateOwn)
                        } message: {
                            Text("It may not understand everything that the beta has saved. Export a backup first.")
                        }
                }
            }
        } footer: {
            if own.older != nil { Text("You have a beta that’s newer than the stable version. You can go back now, or keep it until the next stable version comes out.") } else if own.channel == .beta { Text("Thanks for testing. If something goes wrong, use Report a Problem under Help.") } else { Text("Betas are for trying new things before everyone gets them.") }
        }
    }

    private func link(_ title: LocalizedStringKey, _ image: String, _ url: URL) -> some View {
        WebLink(title: title, image: image, url: url)
    }
}

/// A row that opens a page outside Pinion, and shows that it does.
struct WebLink: View {
    let title: LocalizedStringKey
    let image: String
    let url: URL

    var body: some View {
        Link(destination: url) {
            HStack {
                Label { Text(title).foregroundStyle(Color.primary) } icon: { Image(systemName: image) }
                Spacer()
                LeavesPinion()
            }
        }
    }
}

private struct LeavesPinion: View {
    var body: some View {
        Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
    }
}
