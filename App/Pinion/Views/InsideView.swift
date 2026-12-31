import PinionSigner
import SwiftUI

/// What's in an app, with a choice of what to leave out.
struct InsideView: View {
    let app: LibraryApp
    let profile: ProvisioningProfile?
    @Binding var options: SigningOptions

    var body: some View {
        List {
            if let contents = app.details.contents {
                let removable = contents.libraries.filter(\.isRemovable)
                if !removable.isEmpty {
                    Section {
                        ForEach(removable) { library in
                            Toggle(isOn: keeps(library.path)) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(library.name)
                                    Text(library.looksAdded ? String(localized: "\(size(library.size)) • probably a mod") : size(library.size))
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: {
                        Text("Mods and Loose Libraries")
                    } footer: {
                        Text("Turn one off to leave it out when the app is signed. If the app needs it after all, it won’t open until you turn it back on.")
                    }
                }
                if !contents.extensions.isEmpty {
                    Section {
                        ForEach(contents.extensions) { item in
                            Toggle(isOn: keeps(item.path)) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                    Text(kind(item.kind)).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            .disabled(options.removesExtensions)
                        }
                    } header: {
                        Text("Extensions")
                    } footer: {
                        Text(options.removesExtensions ? "Remove Extensions is on, so all of these are left out." : "Leaving out the ones you don’t use can help if iOS won’t install the app.")
                    }
                }
                if !contents.trackers.isEmpty {
                    Section {
                        ForEach(contents.trackers, id: \.self) { Text($0) }
                    } header: {
                        Text("Trackers")
                    } footer: {
                        Text("These companies show ads or follow what people do. Some apps have them built in where Pinion can’t see, so this may not be all.")
                    }
                }
                if !contents.privacy.isEmpty {
                    Section("Can Ask For") {
                        ForEach(contents.privacy.sorted { AppContents.name(ofPrivacy: $0.key) < AppContents.name(ofPrivacy: $1.key) }, id: \.key) { key, reason in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(translated(AppContents.name(ofPrivacy: key)))
                                if !reason.isEmpty { Text("“\(reason)”").font(.footnote).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
                let own = contents.libraries.filter { !$0.isRemovable }
                if !own.isEmpty {
                    Section("The App’s Own Parts") {
                        ForEach(own) { LabeledContent($0.name, value: size($0.size)) }
                    }
                }
                if !contents.schemes.isEmpty {
                    Section("Opens Links That Start With") {
                        ForEach(contents.schemes, id: \.self) { Text("\($0)://").font(.footnote.monospaced()) }
                    }
                }
            } else {
                HStack(spacing: 12) { ProgressView(); Text("Reading the app") }
            }
            if !app.details.permissions.isEmpty {
                Section {
                    ForEach(app.details.permissions, id: \.self) { permission in
                        let isAllowed = profile?.entitlements[permission] != nil
                        Label {
                            Text(permission).font(.footnote.monospaced())
                        } icon: {
                            Image(systemName: isAllowed ? "checkmark.circle" : "minus.circle").foregroundStyle(isAllowed ? .green : .secondary)
                                .accessibilityLabel(isAllowed ? "Allowed" : "Not allowed")
                        }
                    }
                } header: {
                    Text("Asks iOS For")
                } footer: {
                    Text("The ticked ones are in your profile. The others are left out when it’s signed.")
                }
            }
            Section("About This File") {
                LabeledContent("Bundle ID", value: app.details.bundleID)
                LabeledContent("Version", value: app.details.version)
                if let sdk = app.details.traits?.sdk { LabeledContent("Built For", value: "iOS \(sdk)") }
                if let minimum = app.details.minimumOS { LabeledContent("Needs", value: "iOS \(minimum)") }
                LabeledContent("Size", value: size(app.size))
            }
            .textSelection(.enabled)
        }
        .navigationTitle("Look Inside")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func size(_ bytes: Int) -> String { Int64(bytes).formatted(.byteCount(style: .file)) }

    private func keeps(_ path: String) -> Binding<Bool> {
        Binding(get: { options.leavesOut?.contains(path) != true }, set: { isKept in
            var paths = options.leavesOut ?? []
            paths.removeAll { $0 == path }
            if !isKept { paths.append(path) }
            options.leavesOut = paths.isEmpty ? nil : paths
        })
    }

    private func kind(_ kind: String) -> String {
        let known = [
            "com.apple.widgetkit-extension": "Widgets and Live Activities", "com.apple.share-services": "In the share sheet",
            "com.apple.ui-services": "Action in the share sheet", "com.apple.intents-service": "Siri and Shortcuts", "com.apple.intents-ui-service": "Siri and Shortcuts",
            "com.apple.usernotifications.service": "Changes notifications as they arrive", "com.apple.usernotifications.content-extension": "Draws notifications",
            "com.apple.Safari.web-extension": "Safari extension", "com.apple.Safari.content-blocker": "Blocks things in Safari", "com.apple.keyboard-service": "Keyboard",
            "com.apple.fileprovider-nonui": "Shows its files in Files", "com.apple.networkextension.packet-tunnel": "VPN", "com.apple.photo-editing": "Edits in Photos",
            "com.apple.broadcast-services-upload": "Records the screen", "com.apple.message-payload-provider": "In Messages", "com.apple.appintents-extension": "Shortcuts",
        ]
        return known[kind].map(translated) ?? (kind.isEmpty ? String(localized: "Unknown kind") : kind)
    }
}

/// What a new version does differently, for before it's installed.
struct ChangesSection: View {
    let changes: AppChanges
    let from: AppDetails
    let to: AppDetails
    let sizes: (from: Int, to: Int)?

    var body: some View {
        Section {
            LabeledContent("Version", value: "\(from.version) → \(to.version)")
            if let sizes, abs(sizes.to - sizes.from) > max(1_000_000, sizes.from / 20) {
                LabeledContent("Size", value: "\(size(sizes.from)) → \(size(sizes.to))")
            }
            if !changes.privacy.isEmpty {
                Label {
                    Text("Can now ask for: \(changes.privacy.map(translated).formatted(.list(type: .and)))")
                } icon: {
                    Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
                }
            }
            if !changes.trackers.isEmpty {
                Label {
                    Text("New trackers: \(changes.trackers.formatted(.list(type: .and)))")
                } icon: {
                    Image(systemName: "eye.fill").foregroundStyle(.orange)
                }
            }
            row("New permissions", changes.permissions.map(translated), "key")
            row("Added", changes.addedLibraries, "plus.circle")
            row("Removed", changes.removedLibraries, "minus.circle")
            row("New extensions", changes.addedExtensions, "puzzlepiece.extension")
            row("Extensions gone", changes.removedExtensions, "puzzlepiece.extension")
            if let minimum = changes.minimumOS { LabeledContent("Needs", value: "iOS \(minimum)") }
        } header: {
            Text("What’s Changed")
        } footer: {
            if changes.isEmpty { Text("It can ask for the same things and has the same parts as the version you have.") }
        }
    }

    private func size(_ bytes: Int) -> String { Int64(bytes).formatted(.byteCount(style: .file)) }

    @ViewBuilder private func row(_ title: String, _ names: [String], _ image: String) -> some View {
        if !names.isEmpty {
            Label { Text(verbatim: "\(translated(title)): \(names.prefix(6).joined(separator: ", "))\(names.count > 6 ? " +\(names.count - 6)" : "")") } icon: { Image(systemName: image) }
                .font(.subheadline)
        }
    }
}
