import SwiftUI

struct AboutView: View {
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
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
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
