import PinionSigner
import SwiftUI

/// Everything about signing one app, with a single button at the end.
struct SigningSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let app: LibraryApp
    @State private var options: SigningOptions
    @State private var certificateID: UUID?

    init(app: LibraryApp) {
        self.app = app
        _options = State(initialValue: app.options)
        _certificateID = State(initialValue: app.certificateID)
    }

    private var certificate: SavedCertificate? { model.certificates[certificateID] ?? model.certificates.preferred }
    private var step: Installer.Step? { model.installer.step(for: app.id) }

    private var checks: [SigningCheck] {
        SigningCheck.run(
            app.details, with: certificate?.profile, options: options, expires: certificate?.expires,
            osVersion: UIDevice.current.systemVersion, isPad: UIDevice.current.userInterfaceIdiom == .pad
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                header
                if !checks.isEmpty {
                    Section {
                        ForEach(checks) { check in
                            Label {
                                Text(check.message)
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
                optionsSection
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
        }
        .onDisappear {
            keep()
            if step?.isFinished == true { model.installer.finish() }
        }
    }

    private var header: some View {
        Section {
            HStack(spacing: 14) {
                AppIcon(app: app, size: 60)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.title3.bold())
                    Text("Version \(app.details.version)").foregroundStyle(.secondary)
                    Text(Int64(app.size), format: .byteCount(style: .file)).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .listRowBackground(Color.clear)
    }

    private var certificateSection: some View {
        Section("Certificate") {
            if model.certificates.all.isEmpty {
                Text("None yet").foregroundStyle(.secondary)
            } else {
                Picker("Certificate", selection: Binding(get: { certificate?.id }, set: { certificateID = $0 })) {
                    ForEach(model.certificates.all) { Text($0.profile.name).tag(Optional($0.id)) }
                }
                if let certificate {
                    LabeledContent("Time Left") { DaysLeft(until: certificate.expires) }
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
            if let only = certificate?.profile.onlyBundleID, only != options.bundleID ?? app.details.bundleID {
                Button("Use \(only)") { options.bundleID = only }
            }
            if app.details.extensionCount > 0 {
                Toggle("Remove Extensions", isOn: $options.removesExtensions)
            }
        } header: {
            Text("Options")
        } footer: {
            if options.bundleID != nil {
                Text("An app under a different bundle ID installs beside the original, and starts with none of its data.")
            } else if app.details.extensionCount > 0 {
                Text("Extensions are widgets, share sheets and the like. This app has \(app.details.extensionCount).")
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
            case .signing: progress("Signing", nil)
            case .asking: progress("Waiting for you to tap Install", nil)
            case .sending(let fraction): progress("Sending to iOS", fraction)
            case .sent:
                Label("Sent to iOS. Look for it on the Home Screen.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed(let message):
                Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            case nil:
                if let missing { Text(missing).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            }
            if step == .asking {
                // iOS doesn't say when someone taps Cancel.
                Button("Stop", role: .cancel) { model.installer.finish() }.buttonStyle(.glass)
            } else {
                Button(action: install) {
                    Text((model.library[app.id] ?? app).lastInstall == nil ? "Sign and Install" : "Sign and Install Again").frame(maxWidth: .infinity)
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
        certificate != nil && model.localCertificate.isTrusted && !model.installer.isBusy && !checks.contains(where: \.stopsSigning)
    }

    /// Why the button can't be used, where the checks don't already say.
    private var missing: LocalizedStringKey? {
        if certificate == nil { return "Add a certificate in Settings first." }
        if !model.localCertificate.isTrusted { return "Allow Local Installs in Settings first." }
        return model.installer.isBusy ? "Another app is being installed." : nil
    }

    private func keep() {
        model.library.update(app.id) {
            $0.options = options
            $0.certificateID = certificateID
        }
    }

    private func install() {
        guard let certificate, let authority = model.localCertificate.authority else { return }
        keep()
        guard let current = model.library[app.id] else { return }
        Task {
            await model.installer.install(
                current, ipa: model.library.ipa(for: app.id), with: certificate, authority: authority, library: model.library
            )
        }
    }
}
