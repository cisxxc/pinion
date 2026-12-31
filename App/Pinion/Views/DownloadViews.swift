import PinionSources
import SwiftUI

/// Gets an app, and then leads to whatever comes next for it.
struct GetButton: View {
    @Environment(AppModel.self) private var model
    let app: SourceApp
    let source: URL

    var body: some View {
        if let item = model.downloads.item(for: app, from: source), item.isActive {
            DownloadProgress(item: item)
        } else {
            let latest = app.latest(for: UIDevice.current.systemVersion)
            let mine = model.libraryApp(for: app, from: source)
            Group {
                if let mine, model.update(of: mine) == nil {
                    Button(mine.lastInstall == nil ? "Sign" : mine.awaitsInstall ? "Install" : "Open") { model.sheet = .signing(mine) }
                } else if let latest {
                    Button(mine == nil ? "Get" : "Update") { model.download(app, latest, from: source) }
                } else {
                    Text("Needs iOS \(app.versions[0].minimumOS ?? "")").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
        }
    }
}

struct UpdateRow: View {
    @Environment(AppModel.self) private var model
    let update: AppUpdate

    var body: some View {
        let item = model.downloads.item(replacing: update.id)
        VStack(alignment: .leading, spacing: 8) {
            AdaptiveRow {
                AppIcon(app: update.app, size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(update.app.name).font(.headline).oneLine()
                    Text("\(update.app.following?.version ?? update.app.details.version) → \(update.version.version)")
                        .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        .accessibilityLabel("Version \(update.version.version) is available")
                }
                Spacer(minLength: 8)
                if let item, item.isActive, !item.isWaiting {
                    DownloadProgress(item: item)
                } else {
                    Button("Update") { model.update(update) }
                        .font(.subheadline.weight(.semibold)).buttonStyle(.bordered).buttonBorderShape(.capsule)
                }
            }
            if let item, !item.isActive || item.isWaiting {
                DownloadStatus(item: item)
            } else if let notes = update.version.notes {
                Text(notes).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
            if item == nil {
                Button("See What Changes") { model.sheet = .compare(update) }.font(.footnote).buttonStyle(.borderless)
            }
        }
    }
}

/// A ring that fills up, and stops the download when it's tapped.
struct DownloadProgress: View {
    @Environment(AppModel.self) private var model
    let item: Downloads.Item

    var body: some View {
        switch item.state {
        case .downloading(let fraction):
            Button { model.downloads.stop(item.id) } label: {
                ZStack {
                    if let fraction {
                        Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 3)
                        Circle().trim(from: 0, to: fraction).stroke(Color.pinion, style: .init(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                        Image(systemName: "stop.fill").font(.system(size: 9)).foregroundStyle(Color.pinion)
                    } else {
                        ProgressView()
                    }
                }
                .frame(width: 28, height: 28)
                // Easier to hit than it looks, without taking up more room.
                .padding(8).contentShape(.circle).padding(-8)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Stop downloading \(item.request.name)")
            .accessibilityValue(fraction.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "")
        case .adding: ProgressView()
        case .failed:
            Button("Clear", systemImage: "xmark.circle.fill") { model.downloads.stop(item.id) }
                .labelStyle(.iconOnly).foregroundStyle(.secondary).buttonStyle(.borderless)
        }
    }
}

struct DownloadStatus: View {
    let item: Downloads.Item

    var body: some View {
        switch item.state {
        case .downloading: Text(item.isWaiting ? (item.request.needsWiFi == true ? "Downloads when there’s Wi-Fi" : "Downloads soon") : "Downloading").font(.footnote).foregroundStyle(.secondary)
        case .adding: Text("Adding to your library").font(.footnote).foregroundStyle(.secondary)
        case .failed(let message): Text(message).font(.footnote).foregroundStyle(.red)
        }
    }
}

struct RemoteIcon: View {
    let url: URL?
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: {
            Image(systemName: "app.dashed")
                .font(.system(size: size * 0.5))
                .foregroundStyle(Color.pinion)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.pinion.opacity(0.12))
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size * 0.23, style: .continuous))
        .accessibilityHidden(true)
    }
}
