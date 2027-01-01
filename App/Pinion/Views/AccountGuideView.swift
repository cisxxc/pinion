import SwiftUI

/// Leads through setting up an Apple Account, one thing at a time. It only goes on once that works.
struct AccountGuideView: View {
    enum Step: Int, CaseIterable { case mode, pairing, account, vpn, automatic, done }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// From the first step, whatever has been done.
    var startsOver = false
    @State private var step: Step?
    @State private var sawMode = false

    private var steps: [Step] { model.accounts.account?.isFree == false ? [.mode, .pairing, .account, .done] : Step.allCases }

    private func isDone(_ step: Step) -> Bool {
        switch step {
        // Apps that are signed for development don't open without it.
        case .mode: sawMode || OwnSignature.profile?.kind == .development || model.link.pairing != nil
        case .pairing: model.link.pairing != nil && !model.link.isPairing
        case .account: model.certificates.all.contains(where: model.accounts.owns)
        case .vpn: model.link.status == .ready
        case .automatic, .done: true
        }
    }

    /// Where to begin, which isn't at the start if some of it has been done before.
    private var first: Step { steps.first { !isDone($0) } ?? (model.link.status == .ready ? .done : .vpn) }

    var body: some View {
        let current = step ?? first
        let index = steps.firstIndex(of: current) ?? 0
        List {
            if current != .done {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Step \(index + 1) of \(steps.count - 1)").font(.subheadline.weight(.semibold)).foregroundStyle(Color.pinion)
                        ProgressView(value: Double(index), total: Double(steps.count - 1))
                        Text(title(current)).font(.title2.bold())
                        Text(why(current)).foregroundStyle(.secondary)
                    }
                    // Clear of the rounded corners, which cut off what's in them.
                    .padding(.vertical, 12)
                    .accessibilityElement(children: .combine)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(.init(top: 0, leading: 12, bottom: 0, trailing: 12))
            }
            content(current)
        }
        .navigationTitle("Setting Up")
        .navigationBarTitleDisplayMode(.inline)
        .accountSetup()
        .animation(.default, value: current)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 12) {
                if index > 0, current != .done { Button("Back") { step = steps[index - 1] }.buttonStyle(.glass).controlSize(.large) }
                Button { current == .done ? dismiss() : (step = steps[index + 1]) } label: {
                    Text(current == .done ? "Done" : "Continue").foregroundStyle(isDone(current) ? AnyShapeStyle(Color.onPinion) : AnyShapeStyle(.secondary)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent).controlSize(.large).disabled(!isDone(current))
            }
            .padding(.horizontal, 20).padding(.bottom, 8)
        }
        // It stays where it was, even when something later turns out to be done.
        .onAppear {
            #if DEBUG
            if let wanted = Pictures.guideStep { step = Step(rawValue: wanted) }
            #endif
            if step == nil { step = startsOver ? .mode : first }
        }
    }

    private func title(_ step: Step) -> LocalizedStringKey {
        switch step {
        case .mode: "Turn On Developer Mode"
        case .pairing: "Pair This iPhone"
        case .account: "Sign In"
        case .vpn: "Let Pinion Reach This iPhone"
        case .automatic: "Turn the VPN On by Itself"
        case .done: "All Set"
        }
    }

    private func why(_ step: Step) -> LocalizedStringKey {
        switch step {
        case .mode: "iOS only opens apps like these while it’s on. Your iPhone restarts once."
        case .pairing: "This makes Pinion a computer that your iPhone trusts, so that it can install apps."
        case .account: "Apple gives your account a certificate, and Pinion signs apps with it."
        case .vpn: "The free WireGuard app makes the connection. Nothing leaves your iPhone through it."
        case .automatic: "This one is up to you. It saves you from opening WireGuard each time, and lets apps be renewed by themselves."
        case .done: ""
        }
    }

    @ViewBuilder private func content(_ step: Step) -> some View {
        switch step {
        case .mode:
            Section {
                NumberedStep(1, "Open **Settings › Privacy & Security › Developer Mode**.")
                NumberedStep(2, "Turn it on, and let your iPhone restart.")
                NumberedStep(3, "Unlock it, tap **Turn On**, then open Pinion again.")
                if isDone(.mode) { Label { Text("It’s on") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) } } else { Button("I’ve Turned It On", systemImage: "checkmark") { sawMode = true } }
            }
        case .pairing: PairingSection()
        case .account:
            if model.link.pairing == nil { Label("Pair this iPhone first, as Apple wants to know which one the certificate is for.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            AccountSection()
        case .vpn: VPNSection(showsSteps: true)
        case .automatic:
            Section { NavigationLink { AutomaticVPNView() } label: { Label("Show Me How", systemImage: "bolt.badge.automatic") } }
        case .done:
            Section {
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 56)).foregroundStyle(Color.pinion).accessibilityHidden(true)
                    Text("All Set").font(.title.bold())
                    Text("Pick an app in the Library and tap **Sign and Install**. The first time, iOS wants you to trust your account in **Settings › General › VPN & Device Management**.").multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 24)
            }
            .listRowBackground(Color.clear)
            Section { NavigationLink { LiveContainerView() } label: { Label("Want More Than Three Apps?", systemImage: "square.stack.3d.up") } }
        }
    }
}

/// Shows everything that would be sent before it is.
struct ProblemReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var report: String?
    @State private var isCopied = false

    var body: some View {
        List {
            Section {
                if let report {
                    ShareLink(item: report) { Label("Share", systemImage: "square.and.arrow.up") }
                    Button("Copy and Open GitHub", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = report
                        isCopied = true
                        openURL(AboutView.project.appendingPathComponent("issues/new").appending(queryItems: [URLQueryItem(name: "template", value: "problem.yml")]))
                    }
                    if isCopied { Label("Copied. Paste it into the issue, and say what you were doing.", systemImage: "checkmark").font(.subheadline).foregroundStyle(.green) }
                } else {
                    Label { Text("Testing the connection") } icon: { ProgressView() }
                }
            } footer: {
                Text("Your email addresses, names, passwords, keys and device numbers are left out. It does name the apps you’ve installed, so have a look before you share it.")
            }
            if let report { Section("What’s in It") { Text(report).font(.caption.monospaced()).textSelection(.enabled) } }
        }
        .navigationTitle("Report a Problem")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if model.link.pairing != nil { await model.link.check(tries: 2) }
            report = model.problemReport()
        }
    }
}
