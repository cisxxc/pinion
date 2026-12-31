import PinionSigner
import SwiftUI

struct CertificatesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section {
                ForEach(model.certificates.all) { certificate in
                    Button { model.certificates.prefer(certificate) } label: {
                        CertificateRow(certificate: certificate, isPreferred: certificate.id == model.certificates.preferred?.id, isRevoked: model.certificates.revoked.contains(certificate.id))
                    }
                    .tint(.primary)
                    .swipeActions {
                        Button("Remove", systemImage: "trash", role: .destructive) { model.certificates.remove(certificate) }
                    }
                }
            } footer: {
                if model.certificates.all.count > 1 { Text("New apps are signed with the one that’s ticked.") }
            }
            if !model.certificates.all.isEmpty, model.library.apps.contains(where: { $0.lastInstall != nil }) || model.canReinstallOwn {
                Section {
                    Button("Sign Apps Again", systemImage: "arrow.trianglehead.2.clockwise.rotate.90") { model.sheet = .resign(model.certificates.preferred?.id) }
                } footer: {
                    Text("Moves the apps you’ve installed over to another certificate, one after the other.")
                }
            }
        }
        .overlay {
            if model.certificates.all.isEmpty {
                ContentUnavailableView("No Certificates", systemImage: "person.text.rectangle", description: Text("Add a .p12 file and its .mobileprovision."))
            }
        }
        .navigationTitle("Certificates")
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
                Text(certificate.profile.name).font(.headline)
                if isPreferred {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.pinion).accessibilityLabel("Used for new apps")
                }
                Spacer()
                DaysLeft(until: certificate.expires)
            }
            Text(certificate.name).font(.subheadline).foregroundStyle(.secondary)
            Text(kind).font(.footnote).foregroundStyle(.secondary)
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
        case .development: "Development"
        case .adHoc: "Ad hoc"
        case .enterprise: "Enterprise"
        }
        return "\(name), for \(certificate.profile.onlyBundleID ?? "any app")"
    }
}

struct NewCertificateView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isPicking = false
    @State private var problem: String?

    private var certificate: NewCertificate { model.newCertificate }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    file("Certificate", certificate.p12Name ?? ".p12")
                    file("Profile", certificate.profileName ?? ".mobileprovision")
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
            .filePicker(isPresented: $isPicking) { url in
                do {
                    try model.newCertificate.take(url)
                    problem = nil
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
        .presentationDetents([.medium, .large])
        // Not any sooner, or it would be seen to empty itself.
        .onDisappear { model.newCertificate = NewCertificate() }
    }

    private func file(_ title: LocalizedStringKey, _ value: String) -> some View {
        Button { isPicking = true } label: { LabeledContent(title) { Text(value) } }.tint(.primary)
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
            problem = error.localizedDescription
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
