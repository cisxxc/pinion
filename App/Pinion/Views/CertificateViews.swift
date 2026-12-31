import PinionSigner
import SwiftUI

struct CertificatesView: View {
    @Environment(AppModel.self) private var model
    @State private var removing: SavedCertificate?

    var body: some View {
        List {
            Section {
                ForEach(model.certificates.all) { certificate in
                    HStack {
                        Button { model.certificates.prefer(certificate) } label: {
                            CertificateRow(certificate: certificate, isPreferred: certificate.id == model.certificates.preferred?.id, isRevoked: model.certificates.revoked.contains(certificate.id))
                        }
                        .tint(.primary)
                        .buttonStyle(.borderless)
                        Button("Details", systemImage: "info.circle") { model.sheet = .certificate(certificate.id) }
                            .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(Color.pinion)
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Remove", systemImage: "trash") { removing = certificate }.tint(.red)
                    }
                }
                if model.certificates.all.isEmpty { Button("Add Certificate", systemImage: "plus") { model.addCertificate() } }
            } footer: {
                if model.certificates.all.isEmpty { Text("Add a .p12 file and its .mobileprovision.") } else if model.certificates.all.count > 1 { Text("New apps are signed with the one that’s ticked.") }
            }
            Section {
                NavigationLink(value: AppModel.SettingsRoute.account) {
                    LabeledContent { Text(model.accounts.account == nil ? "Off" : "On") } label: { Label("Apple Account", systemImage: "person.crop.circle") }
                }
            } footer: {
                Text("Gets a certificate from Apple by itself. Free accounts work too, for three apps at a time.")
            }
            if !model.certificates.all.isEmpty, model.library.apps.contains(where: { $0.lastInstall != nil }) || model.canReinstallOwn {
                Section {
                    Button("Sign Apps Again", systemImage: "arrow.trianglehead.2.clockwise.rotate.90") { model.sheet = .resign(model.certificates.preferred?.id) }
                    NavigationLink { ExpiryView() } label: { Label("When Apps Expire", systemImage: "calendar") }
                } footer: {
                    Text("Moves the apps you’ve installed over to another certificate, one after the other.")
                }
            }
        }
        .navigationTitle("Certificates")
        .confirmationDialog("Remove \(removing?.title ?? "")?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, titleVisibility: .visible, presenting: removing) { certificate in
            Button("Remove", role: .destructive) { model.certificates.remove(certificate) }
        } message: { _ in
            Text("Apps signed with it keep working until it ends. To sign with it again, you need its .p12 file, profile and password.")
        }
        .toolbar {
            Button("Add Certificate", systemImage: "plus") { model.addCertificate() }
        }
    }
}

struct CertificateRow: View {
    let certificate: SavedCertificate
    let isPreferred: Bool
    let isRevoked: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(certificate.title).font(.headline)
                if isPreferred {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.pinion).accessibilityLabel("Used for new apps")
                }
                Spacer()
                if certificate.files.account == nil { DaysLeft(until: certificate.expires, isShort: certificate.isFree) }
            }
            Text(certificate.name).font(.subheadline).foregroundStyle(.secondary)
            if certificate.files.account == nil { Text(kind).font(.footnote).foregroundStyle(.secondary) } else {
                (certificate.isFree ? Text("From your Apple Account, for three apps at a time") : Text("From your Apple Account")).font(.footnote).foregroundStyle(.secondary)
            }
            if isRevoked {
                Label("Apple has revoked it. Apps signed with it may not open.", systemImage: "xmark.octagon.fill").font(.footnote).foregroundStyle(.red)
            } else if certificate.profile.kind == .enterprise {
                Label("If this one is shared with others, Apple can end it at any time.", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(.orange)
            }
        }
        .contentShape(.rect)
    }

    private var kind: String {
        let name = switch certificate.profile.kind {
        case .development: String(localized: "Development")
        case .adHoc: String(localized: "Ad hoc")
        case .enterprise: String(localized: "Enterprise")
        }
        let more = certificate.profiles.count > 1 ? " " + String(localized: "and \(certificate.profiles.count - 1) more") : ""
        return certificate.profile.onlyBundleID.map { String(localized: "\(name), for \($0)") + more } ?? String(localized: "\(name), for any app") + more
    }
}

/// One certificate with its profiles.
struct CertificateView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var isGiving = false
    @State private var isPicking = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Locked {
                Form {
                    if let certificate = model.certificates[id] {
                        Section("Certificate") {
                            LabeledContent("Name", value: certificate.name)
                            LabeledContent("Team", value: certificate.profile.teamID)
                            LabeledContent("Ends") { Text(certificate.expires, format: .dateTime.day().month().year()) }
                        }
                        Section {
                            ForEach(certificate.profiles, id: \.data) { profile in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(profile.name).font(.headline)
                                        Spacer()
                                        DaysLeft(until: profile.expires, isShort: profile.isFree)
                                    }
                                    if let only = profile.onlyBundleID { Text("Only for \(only)") } else { Text("For any app") }
                                    if let devices = profile.devices { Text("Devices: \(devices.count)") }
                                    if profile.checksPPQ { Text("Lets Apple look at what you sign") }
                                }
                                .font(.footnote).foregroundStyle(.secondary)
                                .swipeActions {
                                    if certificate.profiles.count > 1 {
                                        Button("Remove", systemImage: "trash", role: .destructive) {
                                            do { try model.certificates.remove(profile: profile.data, from: id) } catch { problem = error.said }
                                        }
                                    }
                                }
                            }
                            Button("Add a Profile", systemImage: "plus") { isPicking = true }
                        } header: {
                            Text("Profiles")
                        } footer: {
                            if let problem { Text(problem).foregroundStyle(.red) } else {
                                Text("Each app and extension is signed with the profile that fits its bundle ID best. One made just for an app can bring back notifications and widgets.")
                            }
                        }
                        Section {
                            Button("Give to LiveContainer", systemImage: "shippingbox.and.arrow.backward") { isGiving = true }
                                .confirmationDialog("Give LiveContainer this certificate?", isPresented: $isGiving, titleVisibility: .visible) {
                                    Button("Give It") { Task { do { try await model.giveToLiveContainer(certificate) } catch { problem = error.said } } }
                                } message: {
                                    Text("It gets the private key and its password. Only do this with a LiveContainer that you installed yourself.")
                                }
                        } footer: {
                            Text("LiveContainer signs the apps in it by itself, with the certificate that it was installed with.")
                        }
                    }
                }
            }
            .navigationTitle(model.certificates[id]?.title ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
            .filePicker(isPresented: $isPicking, for: .profile) { url in
                do {
                    var one = NewCertificate()
                    try one.take(url)
                    guard let data = one.profile else { throw SigningError(String(localized: "Choose a .mobileprovision file.")) }
                    try model.certificates.add(profile: data, to: id)
                    problem = nil
                } catch {
                    problem = error.said
                }
            }
        }
    }
}

struct NewCertificateView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isPicking = false
    @State private var wanted = PickableFiles.certificate
    @State private var problem: String?

    private var certificate: NewCertificate { model.newCertificate }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    file("Certificate", certificate.p12Name ?? ".p12", .certificate)
                    file("Profile", certificate.profileName ?? ".mobileprovision", .profile)
                    SecureField("Password for the .p12", text: $model.newCertificate.password)
                } footer: {
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    } else {
                        Text("These stay in this device’s keychain, and are never sent anywhere.")
                    }
                }
            }
            .navigationTitle("New Certificate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", systemImage: "checkmark", action: add).disabled(certificate.p12 == nil || certificate.profile == nil)
                }
            }
            .filePicker(isPresented: $isPicking, for: wanted) { url in
                do {
                    try model.newCertificate.take(url)
                    problem = nil
                } catch {
                    problem = error.said
                }
            }
        }
        .presentationDetents([.medium, .large])
        // Not any sooner, or it would be seen to empty itself.
        .onDisappear { model.newCertificate = NewCertificate() }
    }

    private func file(_ title: LocalizedStringKey, _ value: String, _ files: PickableFiles) -> some View {
        Button { (wanted, isPicking) = (files, true) } label: { LabeledContent(title) { Text(value) } }.tint(.primary)
    }

    private func add() {
        guard let p12 = certificate.p12, let profile = certificate.profile else { return }
        do {
            let isFirst = model.certificates.all.isEmpty
            let added = try model.certificates.add(p12: p12, password: certificate.password, profile: profile)
            // A new certificate usually takes over from an old one.
            if !isFirst, model.library.apps.contains(where: { $0.lastInstall != nil }) { model.sheet = .resign(added.id) } else { dismiss() }
            // So that Pinion can say when it's about to end.
            Task { await model.alerts.ask() }
        } catch {
            problem = error.said
        }
    }
}

struct LocalCertificateView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section {
                if model.localCertificate.isTrusted {
                    Label("Local installs are allowed", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                } else {
                    Button("Download Certificate", systemImage: "arrow.down.circle") {
                        Task { await model.localCertificate.offer() }
                    }
                }
            } footer: {
                Text(model.localCertificate.problem ?? "iOS only installs apps from servers it trusts. Pinion makes a certificate for its own server, on this device. It only works for this device’s own address, so it can’t be used for any website.")
            }
            if !model.localCertificate.isTrusted {
                Section("After it downloads") {
                    step(1, "Open Settings and tap **Profile Downloaded**, then **Install**.")
                    step(2, "Go to **General › About › Certificate Trust Settings**.")
                    step(3, "Turn on **Pinion Local Authority**, then come back.")
                }
            }
        }
        .navigationTitle("Local Installs")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        Label { Text(text) } icon: { Image(systemName: "\(number).circle") }
    }
}
