import SwiftUI

/// The whole of phase 0 on one screen: a certificate, an app, and a button. The real design comes later.
struct ProofView: View {
    @Bindable var model: ProofModel
    @State private var importing: ProofModel.FileKind?

    var body: some View {
        NavigationStack {
            Form {
                Section("1. Certificate") {
                    row("Certificate (.p12)", model.certificateName, .certificate)
                    row("Profile (.mobileprovision)", model.profileName, .profile)
                    SecureField("Password for the .p12", text: $model.password)
                        .textContentType(.password)
                }

                Section {
                    if model.isTrusted {
                        Label("Trusted", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                    } else {
                        Button("Download local certificate", systemImage: "arrow.down.circle") {
                            Task { await model.offerLocalCertificate() }
                        }
                    }
                } header: {
                    Text("2. Local installs")
                } footer: {
                    if !model.isTrusted {
                        Text("Allow the download in Safari. Then install it in Settings under Profile Downloaded, and switch it on in General › About › Certificate Trust Settings. You only do this once.")
                    }
                }

                Section("3. App") {
                    row("App (.ipa)", model.appName, .app)
                    TextField("Bundle ID (leave empty to keep)", text: $model.bundleID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Toggle("Compatible install (slower)", isOn: $model.isEncrypted)
                    Button("Sign and install", systemImage: "signature") {
                        Task { await model.signAndInstall() }
                    }
                    .disabled(!model.isReady)
                }

                if !model.log.isEmpty {
                    Section("Log") {
                        ForEach(Array(model.log.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.footnote.monospaced()).textSelection(.enabled)
                        }
                        ShareLink("Share log", item: model.log.joined(separator: "\n"))
                    }
                }
            }
            .navigationTitle("Pinion")
        }
        .sheet(item: $importing) { kind in
            FilePicker { model.open($0, as: kind) }.ignoresSafeArea()
        }
        // Files shared to Pinion from another app.
        .onOpenURL { model.open($0) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            model.checkTrust()
        }
    }

    private func row(_ title: LocalizedStringKey, _ value: String?, _ kind: ProofModel.FileKind) -> some View {
        Button {
            importing = kind
        } label: {
            LabeledContent(title) { Text(value ?? "Choose") }
        }
        .tint(.primary)
    }
}
