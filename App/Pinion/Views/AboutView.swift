import PinionSources
import SwiftUI

/// Everything about Pinion itself: its version, its updates and who made it.
struct AboutView: View {
    @Environment(AppModel.self) private var model

    private static let project = URL(string: "https://github.com/cisxxc/pinion")!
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
                    Text("Version \(OwnUpdate.currentVersion)").foregroundStyle(.secondary)
                    Text("Signs and installs apps on your iPhone, with your own certificate.")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear)
            updateSection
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
                        leaves
                    }
                }
            }
            Section("Project") {
                link("Pinion on GitHub", "chevron.left.forwardslash.chevron.right", Self.project)
                link("Report a Problem", "ladybug", Self.project.appendingPathComponent("issues"))
                link("All Versions", "clock.arrow.circlepath", Self.project.appendingPathComponent("releases"))
            }
            Section {
                NavigationLink { AcknowledgementsView() } label: { Label("Acknowledgements", systemImage: "heart") }
                link("Licence: GPL-3.0", "doc.text", Self.project.appendingPathComponent("blob/main/LICENSE"))
            } footer: {
                Text("Free and open source. No ads, no accounts, and nothing to buy.")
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
                        Text("Version \(version.version)").font(.headline)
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

    private func link(_ title: LocalizedStringKey, _ image: String, _ url: URL) -> some View {
        Link(destination: url) {
            HStack {
                Label { Text(title).foregroundStyle(Color.primary) } icon: { Image(systemName: image) }
                Spacer()
                leaves
            }
        }
    }

    /// Shows that it opens outside Pinion.
    private var leaves: some View {
        Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
    }
}
