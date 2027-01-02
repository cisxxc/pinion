import PhotosUI
import PinionArchive
import PinionSigner
import PinionSources
import SwiftUI

/// Everything about signing one app, with a single button at the end.
struct SigningSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let app: LibraryApp
    @State private var options: SigningOptions
    @State private var certificateID: UUID?
    @State private var isPickingPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var isPickingFile = false
    @State private var iconProblem: String?
    @State private var exported: URL?
    @State private var isExporting = false
    @State private var exportProblem: String?
    private enum Wanted { case install, export }
    /// What someone was about to do with an app that unpacks to a lot.
    @State private var asking: Wanted?

    /// Whether to go ahead as soon as it opens.
    private let installs: Bool

    init(app: LibraryApp, installs: Bool = false) {
        self.app = app
        self.installs = installs
        _options = State(initialValue: app.options)
        _certificateID = State(initialValue: app.certificateID)
    }

    private var certificate: SavedCertificate? { model.certificates[certificateID] ?? model.certificates.preferred }
    private var step: Installer.Step? { model.installer.step(for: app.id) }

    private var current: LibraryApp { model.library[app.id] ?? app }
    /// With what the certificate adds to them.
    private var used: SigningOptions { model.used(options, with: certificate) }
    private var isDirect: Bool { model.usesLink(certificate) }
    private var needsFix: Bool { model.needsFilePickerFix(app, options: used, with: certificate) }
    private var fixes: Bool { current.fixesFilePicker ?? needsFix }

    private var checks: [SigningCheck] {
        model.checks(current, options: used, with: certificate)
    }

    var body: some View {
        NavigationStack {
            Form {
                header
                changesSection
                if model.isOtherPinion(current, with: certificate) {
                    Section {
                        Label("This Pinion was installed with another account. iOS doesn’t replace it with one from this certificate, or puts a second one beside it that knows nothing of what you’ve set up.", systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.orange)
                    } footer: {
                        Text("Choose the certificate that it was installed with. To change accounts, export a backup with a password first, and import it in the new one.")
                    }
                }
                if !checks.isEmpty {
                    Section {
                        ForEach(checks) { check in
                            Label {
                                Text(translated(check.message))
                            } icon: {
                                Image(systemName: check.stopsSigning ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(check.stopsSigning ? .red : .orange)
                                    .accessibilityLabel(check.stopsSigning ? "Problem" : "Warning")
                            }
                            .font(.subheadline)
                        }
                    }
                }
                certificateSection
                modsSection
                optionsSection
                moveSection
                updatesSection
                previousSection
                copiesSection
                if let kept = model.saved.all[app.id] { KeptDataSection(app: current, kept: kept) }
                if certificate?.isFree == true { LiveContainerSection(app: current) }
                exportSection
            }
            .disabled(step.map { !$0.isFinished } ?? false)
            .navigationTitle("Sign App")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) { action.padding(.horizontal, 20).padding(.bottom, 8) }
            .alert("Large App", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { wanted in
                Button("Continue") {
                    model.library.update(app.id) { $0.allowedSize = $0.details.unpackedSize }
                    switch wanted {
                    case .install: install()
                    case .export: export()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("\(app.name) is a \(UnpackSize.text(current.size)) file that unpacks to \(UnpackSize.text(current.details.unpackedSize ?? 0)). If you expected a large app, tap Continue. If you didn’t, check where it’s from first, as a damaged or harmful file can fill up your iPhone.")
            }
        }
        .task {
            await model.library.readTraits(app.id)
            await model.library.readGroups()
            await model.library.readSize(app.id)
        }
        .task { if installs, canInstall, step == nil { install() } }
        // Kept as they're changed, so that closing this can't undo what was changed elsewhere.
        .onChange(of: options) { model.library.update(app.id) { $0.options = options } }
        .onChange(of: certificateID) { model.library.update(app.id) { $0.certificateID = certificateID } }
        .onDisappear {
            if step?.isFinished == true { model.installer.finish() }
        }
    }

    private var header: some View {
        Section {
            HStack(spacing: 14) {
                iconMenu
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.title3.bold())
                    Text("Version \(app.details.version)").foregroundStyle(.secondary)
                    Text(Int64(app.size), format: .byteCount(style: .file)).font(.footnote).foregroundStyle(.secondary)
                }
            }
        } footer: {
            if let iconProblem { Text(iconProblem).foregroundStyle(.red) }
        }
        .listRowBackground(Color.clear)
    }

    private var iconMenu: some View {
        Menu {
            Button("Choose a Photo", systemImage: "photo") { isPickingPhoto = true }
            Button("Choose a File", systemImage: "folder") { isPickingFile = true }
            if current.iconChosen != nil {
                Button("Use the App’s Own", systemImage: "arrow.uturn.backward") { try? model.library.setIcon(nil, for: app.id) }
            }
        } label: {
            AppIcon(app: app, size: 60)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "pencil.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color.onPinion, Color.pinion)
                        .offset(x: 6, y: 6)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Change Icon")
        .photosPicker(isPresented: $isPickingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) {
            guard let photo else { return }
            self.photo = nil
            Task { setIcon(try? await photo.loadTransferable(type: Data.self)) }
        }
        .filePicker(isPresented: $isPickingFile, for: .picture) { setIcon(try? Data(contentsOf: $0)) }
    }

    private func setIcon(_ data: Data?) {
        guard let data, let image = UIImage(data: data) else { return iconProblem = String(localized: "That isn’t a picture Pinion can use.") }
        do {
            try model.library.setIcon(image.icon(1024), for: app.id)
            iconProblem = nil
        } catch {
            iconProblem = error.said
        }
    }

    // MARK: Changes

    @ViewBuilder private var changesSection: some View {
        if let changes = current.changes, let installed = current.installed {
            ChangesSection(changes: changes, from: installed, to: current.details, sizes: current.installedSize.map { ($0, current.size) })
                .onAppear { if current.sawChanges != true { model.library.update(app.id) { $0.sawChanges = true } } }
        }
    }

    private var bundleID: String { used.bundleID(for: app.details.bundleID) }
    private var profile: ProvisioningProfile? { certificate?.profile(for: bundleID) }
    private var extraOptions: [ExtraOption] { model.extraOptions(for: current.details, with: profile) }

    // MARK: Exporting

    @ViewBuilder private var exportSection: some View {
        Section {
            if let exported {
                ShareLink(item: exported) { Label("Save or Share", systemImage: "square.and.arrow.up") }
            } else if isExporting {
                Label { Text("Making the file") } icon: { ProgressView() }
            } else {
                Button("Export Signed IPA", systemImage: "shippingbox", action: export)
                .disabled(certificate == nil || checks.contains(where: \.stopsSigning))
            }
        } footer: {
            if let exportProblem { Text(exportProblem).foregroundStyle(.red) } else {
                options.leavesOutProfile == true
                    ? Text("This won’t have a provisioning file, so it may not install anywhere else. Turn off Remove Provisioning File under More Options to share it.")
                    : Text("For installing it in another way. It only opens on devices that are in your profile.")
            }
        }
        .onChange(of: options) { exported = nil }
        .onChange(of: certificateID) { exported = nil }
    }

    private func export() {
        Task {
            await model.library.readSize(app.id)
            guard current.asksForSize == nil else { return asking = .export }
            isExporting = true
            do { exported = try await model.exportSigned(app.id) } catch { exportProblem = error.said }
            isExporting = false
        }
    }

    // MARK: Copies

    @ViewBuilder private var copiesSection: some View {
        if !OwnUpdate.isOwn(current.following?.source) {
            let count = model.library.copies(of: app.id).count
            Section {
                Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicate(app.id) }
            } footer: {
                if model.library.isCopy(current) {
                    Text("This is a copy. It’s updated together with the original.")
                } else {
                    Text("A copy installs beside this app with its own data, so you can use another account. It takes up no more space in Pinion, and gets the same updates. Copies so far: \(count)")
                }
            }
        }
    }

    // MARK: Going back

    @ViewBuilder private var previousSection: some View {
        if let previous = current.previous {
            Section {
                Button("Go Back to \(previous.details.version)", systemImage: "clock.arrow.circlepath") {
                    do {
                        try model.library.goBack(app.id)
                        if let changed = model.library[app.id] { model.sheet = .signing(changed) }
                    } catch {
                        model.problem = error.said
                    }
                }
                Button("Delete That Version", systemImage: "trash", role: .destructive) { model.library.forgetPrevious(app.id) }
            } header: {
                Text("Other Version")
            } footer: {
                Text("It’s kept from before the last change, and takes up \(Int64(previous.size).formatted(.byteCount(style: .file))). Some apps can’t read data that a newer version has saved.")
            }
        }
    }

    private var certificateSection: some View {
        Section("Certificate") {
            if model.certificates.all.isEmpty {
                Text("None yet").foregroundStyle(.secondary)
            } else {
                Picker("Certificate", selection: Binding(get: { certificate?.id }, set: { certificateID = $0 })) {
                    ForEach(model.certificates.all) { Text($0.title).tag(Optional($0.id)) }
                }
                if let certificate {
                    if model.accounts.owns(certificate) {
                        LabeledContent("Lasts Until") { Text(certificate.reach, format: .dateTime.day().month().year()) }
                    } else {
                        LabeledContent("Time Left") { DaysLeft(until: certificate.expires(for: bundleID), isShort: certificate.isFree) }
                    }
                    if model.canRenew(current) { RenewButton(only: [app.id]) }
                    if certificate.isFree {
                        let count = model.freeApps(of: certificate).count
                        LabeledContent("Apps") { Text("\(count) of \(AppModel.freeLimit)") }
                        if let new = model.newIDs(for: current, options: options, with: certificate), let left = model.accounts.account?.idsLeft {
                            LabeledContent("New App IDs") { Text("\(new), with \(left) left").foregroundStyle(new > left ? .red : .secondary) }
                            if new > left { Text(AccountStore.sharesID || current.details.extensionCount == 0 ? "There’s none left this week. You can send the app to LiveContainer instead." : "There aren’t enough left this week. Turn on One App ID for Each App in Settings › Apple Account, or remove the extensions.").font(.subheadline).foregroundStyle(.red) }
                        }
                        if model.isFull(for: current, with: certificate) {
                            Label("iOS only allows three apps from a free account. Remove one first, or send this one to LiveContainer below.", systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.orange)
                            NavigationLink { List { FreeAppsSection(apps: model.freeApps(of: certificate)) }.navigationTitle("Make Room").navigationBarTitleDisplayMode(.inline) } label: { Label("Make Room", systemImage: "square.stack.3d.up.slash") }
                        }
                    }
                    if !model.accounts.owns(certificate), certificate.profiles.count > 1, let profile { LabeledContent("Profile", value: profile.name) }
                    if model.certificates.revoked.contains(certificate.id) {
                        Label("Apple has revoked this certificate, so the app may not open.", systemImage: "xmark.octagon.fill").font(.subheadline).foregroundStyle(.red)
                    }
                }
            }
        }
    }

    // MARK: Moving

    /// What it's installed as, if this would make another app of it.
    @ViewBuilder private var moveSection: some View {
        if let status = model.moves.status[app.id] { Section { Label(status, systemImage: "arrow.right.arrow.left").font(.subheadline) } }
        if let old = model.startsOver(current, options: options, with: certificate) {
            let move = model.moves.wanted[app.id]
            Section {
                Toggle(isOn: Binding(get: { move != nil }, set: { model.moves.wanted[app.id] = $0 ? .init(from: old) : nil })) { Label("Bring Its Data Along", systemImage: "arrow.right.arrow.left") }.disabled(!model.canMoveData)
                if move != nil, old != bundleID {
                    Toggle("Remove the Old One Afterwards", isOn: Binding(get: { move?.removesOld ?? true }, set: { model.moves.wanted[app.id]?.removesOld = $0 }))
                }
            } footer: {
                if move != nil { StillTested() }
                if !model.canMoveData { Text("To iOS, this is a new app that knows nothing of the old one. Pinion can bring its data along if you pair this iPhone in Settings › Apple Account first.") } else if old == bundleID {
                    Text("iOS doesn’t replace an app from one team with one from another, so the old one is removed first. Its data is copied into Pinion before that, and put back afterwards. You may have to sign in again.")
                } else {
                    Text("Copies its files and settings into the new app. This only works if the old one was signed with a development certificate, and the VPN has to be on. You may have to sign in again.")
                }
            }
        }
    }

    private var optionsSection: some View {
        Section {
            LabeledContent("Name") {
                TextField(app.details.name, text: text(\.name)).multilineTextAlignment(.trailing)
            }
            LabeledContent("Bundle ID") {
                TextField(app.details.bundleID, text: text(\.bundleID))
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            if let certificate, !model.accounts.owns(certificate), let only = profile?.onlyBundleID, only != bundleID {
                Button("Use \(only)") { (options.bundleID, options.ppqSuffix) = (only, nil) }
            }
            if !model.isOwn(current) {
                Toggle("PPQ Protection", isOn: Binding(get: { options.ppqSuffix != nil }, set: { options.ppqSuffix = $0 ? SigningOptions.newSuffix() : nil }))
            }
            if app.details.extensionCount > 0 {
                Toggle("Remove Extensions", isOn: $options.removesExtensions)
            }
            NavigationLink { InsideView(app: current, profile: profile, options: $options) } label: {
                LabeledContent("Look Inside") { if let left = options.leavesOut { Text("\(left.count) left out") } }
            }
            let extra = extraOptions
            if !extra.isEmpty {
                NavigationLink { MoreOptionsView(app: current.details, available: extra, sharers: model.library.sharers(of: current).shared, options: $options) } label: {
                    let count = extra.count(where: options.isChanged)
                    LabeledContent("More Options") { if count > 0 { Text("\(count) changed") } }
                }
            }
            if needsFix {
                Toggle("Fix File Picking", isOn: Binding(get: { fixes }, set: { isOn in
                    model.library.update(app.id) { $0.fixesFilePicker = isOn }
                }))
            }
        } header: {
            Text("Options")
        } footer: {
            if let installed = current.lastInstall?.bundleID, installed != bundleID {
                Text("You have this app as \(installed). It’s now \(bundleID), so it installs beside that one, and starts with none of its data.").foregroundStyle(.orange)
            } else if used.ppqSuffix != options.ppqSuffix {
                Text("Signed as \(bundleID), as Apple only gives an account bundle IDs that nobody else has.")
            } else if options.ppqSuffix != nil {
                profile?.checksPPQ == true
                    ? Text("Signed as \(bundleID), which Apple can’t match to an app in the App Store. Your profile lets Apple look.")
                    : Text("Signed as \(bundleID), which Apple can’t match to an app in the App Store. Your profile doesn’t ask for it, so it isn’t really needed.")
            } else if options.bundleID != nil {
                Text("An app under a different bundle ID installs beside the original, and starts with none of its data.")
            } else if app.details.extensionCount > 0 {
                Text("Extensions are widgets, share sheets and the like. This app has \(app.details.extensionCount).")
            }
        }
    }

    // MARK: Mods

    private var modsSection: some View {
        let mods = model.mods(of: current)
        return Section("Mods") {
            ForEach(Mod.problems(with: mods.map(\.contents), bundleID: app.details.bundleID), id: \.self) { problem in
                Label { Text(problem) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }.font(.subheadline)
            }
            NavigationLink { ModChoiceView(app: app) } label: {
                LabeledContent("Mods") {
                    Text(mods.isEmpty ? "None" : mods.map(\.name).formatted(.list(type: .and))).lineLimit(1)
                }
            }
        }
    }

    // MARK: Updates

    private struct Choice: Identifiable {
        let source: SavedSource
        let app: SourceApp
        var id: String { "\(source.url.absoluteString)|\(app.id)" }
    }

    /// Wherever this app is listed. Imported apps aren't followed until one is picked, as variants of an app share its bundle ID.
    private var choices: [Choice] {
        model.sources.all.flatMap { source in
            (source.feed?.apps ?? [])
                .filter { $0.bundleID == app.details.bundleID || $0.name.localizedCaseInsensitiveCompare(app.details.name) == .orderedSame }
                .map { Choice(source: source, app: $0) }
        }
    }

    @ViewBuilder private var updatesSection: some View {
        let choices = choices
        if !choices.isEmpty, !model.library.isCopy(current) {
            let chosen = choices.first { $0.source.url == current.following?.source && $0.app.name == current.following?.name && $0.app.bundleID == current.following?.bundleID }
            Section("Updates") {
                Picker("Get From", selection: Binding(get: { chosen?.id }, set: { id in
                    let choice = choices.first { $0.id == id }
                    model.library.update(app.id) { app in
                        app.following = choice.map { Following($0.app, version: app.details.version, from: $0.source.url) }
                        app.skipped = nil
                    }
                })) {
                    Text("None").tag(String?.none)
                    ForEach(choices) { Text("\($0.app.name), \($0.source.name)").tag(Optional($0.id)) }
                }
                if chosen != nil {
                    Toggle("Notify Me", isOn: Binding(get: { current.isMuted != true }, set: { isOn in
                        model.library.update(app.id) { $0.isMuted = isOn ? nil : true }
                    }))
                }
            }
        }
    }

    /// Empty means "as it is in the app", which is what the placeholder shows.
    private func text(_ path: WritableKeyPath<SigningOptions, String?>) -> Binding<String> {
        Binding(get: { options[keyPath: path] ?? "" }, set: {
            let value = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            options[keyPath: path] = value.isEmpty ? nil : $0
        })
    }

    // MARK: Signing

    @ViewBuilder private var action: some View {
        VStack(spacing: 10) {
            switch step {
            case .preparing: progress("Asking Apple for a profile", nil)
            case .signing: progress("Signing", nil)
            case .asking: progress("Waiting for you to tap Install", nil)
            case .sending(let fraction): progress(model.installer.isDirect ? "Installing" : "Sending to iOS", fraction)
            case .sent:
                Label("Sent to iOS. Look for it on the Home Screen.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .installed:
                Label("Installed. Look for it on the Home Screen.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                if isDirect { Text("If it doesn’t open, trust your account in Settings › General › VPN & Device Management.").foregroundStyle(.secondary).multilineTextAlignment(.center) }
            case .failed(let message):
                Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                if model.installer.couldBeCompatible {
                    Button("Try with Compatible Installs", systemImage: "tortoise") {
                        UserDefaults.standard.set(true, forKey: Installer.compatibleKey)
                        install()
                    }
                    .buttonStyle(.glass)
                }
            case nil:
                if let missing { Text(missing).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            }
            if step == .asking || step == .preparing || model.installer.isDirect && step?.isFinished == false {
                // iOS doesn't say when someone taps Cancel.
                Button("Stop", role: .cancel) { model.installer.finish() }.buttonStyle(.glass)
            } else {
                Button(action: install) {
                    Text(current.lastInstall == nil ? "Sign and Install" : "Sign and Install Again")
                        .foregroundStyle(canInstall ? AnyShapeStyle(Color.onPinion) : AnyShapeStyle(.secondary))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(!canInstall)
            }
        }
        .font(.subheadline)
        .animation(.default, value: step)
    }

    private func progress(_ title: LocalizedStringKey, _ fraction: Double?) -> some View {
        Group {
            if let fraction { ProgressView(value: fraction) { Text(title) } } else { ProgressView { Text(title) } }
        }
        .padding()
        .frame(maxWidth: .infinity)
        .glassEffect(in: .rect(cornerRadius: 20))
    }

    private var canInstall: Bool {
        certificate != nil && (isDirect ? model.link.pairing != nil : model.localCertificate.isTrusted) && !model.installer.isBusy && !checks.contains(where: \.stopsSigning)
    }

    /// Why the button can't be used, where the checks don't already say.
    private var missing: LocalizedStringKey? {
        if certificate == nil { return "Add a certificate in Settings first." }
        if isDirect, model.link.pairing == nil { return "Pair this iPhone in Settings › Apple Account first." }
        if !isDirect, !model.localCertificate.isTrusted { return "Allow Local Installs in Settings first." }
        return model.installer.isBusy ? "Another app is being installed." : nil
    }

    private func install() {
        Task {
            await model.library.readSize(app.id)
            guard current.asksForSize == nil else { return asking = .install }
            if model.needsWiFi(app.id), await !WiFi.confirm() { return }
            do { try await model.install(app.id) } catch { model.problem = error.said }
        }
    }
}

/// Which mods go into one app.
private struct ModChoiceView: View {
    @Environment(AppModel.self) private var model
    let app: LibraryApp
    @State private var isPicking = false
    @State private var problem: String?

    var body: some View {
        let chosen = model.library[app.id]?.mods ?? []
        List {
            Section {
                ForEach(model.mods.all.filter(fits) + model.mods.all.filter { !fits($0) }) { mod in
                    Toggle(isOn: Binding(get: { chosen.contains(mod.id) }, set: { model.use(mod.id, in: app.id, $0) })) {
                        ModRow(mod: mod, detail: fits(mod) ? "Made for this app" : mod.contents.author ?? mod.fileName)
                    }
                }
                Button("Add Mod", systemImage: "plus") { isPicking = true }
            } footer: {
                Text("They’re added again each time the app is signed, updates included.")
            }
        }
        .navigationTitle("Mods")
        .navigationBarTitleDisplayMode(.inline)
        .filePicker(isPresented: $isPicking, for: .mods) { url in
            Task {
                do {
                    let mod = try await model.mods.add(url)
                    model.use(mod.id, in: app.id, true)
                } catch {
                    problem = error.said
                }
            }
        }
        .alert("Couldn’t Add It", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
    }

    private func fits(_ mod: SavedMod) -> Bool { mod.contents.apps.contains(app.details.bundleID) }
}
