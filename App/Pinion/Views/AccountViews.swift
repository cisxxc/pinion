import SwiftUI

/// Everything that signing with an Apple Account takes, in the order that it has to be done.
struct AccountView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(AccountStore.serverKey) private var server = ""
    @AppStorage(AccountStore.sharesKey) private var sharesID = true

    private var account: AccountStore.Account? { model.accounts.account }
    private var certificate: SavedCertificate? { model.certificates.all.first(where: model.accounts.owns) }
    private var isFree: Bool { account?.isFree ?? true }

    var body: some View {
        List {
            Section {
                Text("Sign apps without a certificate file. Pinion asks Apple for one, the way that Xcode does on a Mac. It works with a free account, for up to three apps at a time.")
                if model.isAccountReady {
                    NavigationLink { AccountGuideView(startsOver: true) } label: { Label("Set It Up Again", systemImage: "list.number") }
                } else {
                    NavigationLink { AccountGuideView() } label: { Label("Set It Up Step by Step", systemImage: "list.number").font(.headline).foregroundStyle(Color.pinion) }
                }
            } footer: {
                Text("This is new and still being tested. Apple has no official way for apps to do this, so an account that isn’t your main one is the safer choice.")
            }
            PairingSection()
            AccountSection()
            if isFree { VPNSection() }
            if let certificate {
                if certificate.isFree {
                    FreeAppsSection(apps: model.freeApps(of: certificate))
                    Section {
                        Toggle(isOn: $sharesID) { Label("One App ID for Each App", systemImage: "square.on.square.dashed") }
                        NavigationLink { AppIDsView() } label: {
                            LabeledContent { if let left = account?.idsLeft { Text("\(left) left") } } label: { Label("App IDs", systemImage: "number") }
                        }
                    } footer: {
                        Text("Widgets and other extensions then use the ID of their app, instead of one each. A free account can only make ten in a week. If an app’s widget or share button doesn’t work, turn this off and install the app again.")
                    }
                }
                Section {
                    NavigationLink { LiveContainerView() } label: { Label("LiveContainer", systemImage: "square.stack.3d.up") }
                    NavigationLink { ExpiryView() } label: { Label("When Apps Expire", systemImage: "calendar") }
                    Button("Get a New Certificate", systemImage: "arrow.trianglehead.2.clockwise.rotate.90") { model.setup.isReplacing = true }.disabled(model.setup.isMaking)
                } footer: {
                    if certificate.isFree { Text("Apps from a free account open for a week. Pinion reminds you two days before that and again on the last day, if they haven’t been renewed by then.") }
                }
            }
            if account == nil {
                Section {
                    TextField("https://ani.iloader.app", text: $server).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                } header: {
                    Text("Sign-In Server")
                } footer: {
                    Text("Apple only lets Macs sign in like this, and this server knows how a Mac introduces itself. It never gets your address or password. Leave it empty to use the usual one, which belongs to the makers of iloader.")
                }
            }
            Section { NavigationLink { ProblemReportView() } label: { Label("Report a Problem", systemImage: "ladybug") } }
        }
        .navigationTitle("Apple Account")
        .accountSetup()
    }
}

/// What the steps have in common, wherever they're shown.
@MainActor @Observable
final class AccountSetup {
    var isSigningIn = false
    var isReplacing = false
    fileprivate(set) var isMaking = false
    fileprivate(set) var problem: String?
}

extension AppModel {
    var isAccountReady: Bool {
        guard let account = accounts.account, link.pairing != nil, certificates.all.contains(where: accounts.owns) else { return false }
        return !account.isFree || link.status == .ready
    }

    /// As soon as there's an account and a pairing, as Apple needs both.
    func makeCertificateIfReady(replacing: Bool = false) {
        guard accounts.account != nil, link.pairing != nil, !setup.isMaking, !certificates.all.contains(where: accounts.owns) || replacing else { return }
        setup.isMaking = true
        setup.problem = nil
        Task {
            do { try await makeCertificate(replacing: replacing) } catch {
                setup.problem = error.said
                if (error as? Core.Problem)?.kind == "tooManyCertificates" { setup.isReplacing = true }
            }
            setup.isMaking = false
        }
    }
}

private struct AccountSetupModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase

    private var needsVPN: Bool { model.link.pairing != nil && model.accounts.account?.isFree ?? true }

    func body(content: Content) -> some View {
        @Bindable var setup = model.setup
        content
            .sheet(isPresented: $setup.isSigningIn, onDismiss: { model.makeCertificateIfReady() }) { SignInView().tint(Color.pinion) }
            .confirmationDialog("Replace a certificate?", isPresented: $setup.isReplacing, titleVisibility: .visible) {
                Button("Replace", role: .destructive) { model.makeCertificateIfReady(replacing: true) }
            } message: {
                if OwnSignature.profile?.teamID == model.accounts.account?.teamID {
                    Text("Pinion itself was signed with this account. If its certificate is the one that’s ended, Pinion stops opening until you install it again the way you did before.")
                } else {
                    Text("One that this account already has is ended to make room. Apps that were signed with it by another tool, such as SideStore or Xcode, stop opening until you sign them again there.")
                }
            }
            .onChange(of: phase) {
                // Back from Settings or from WireGuard.
                if phase == .active, needsVPN, model.link.status != .ready { Task { await model.link.check() } }
            }
            .task {
                await model.link.startLoopback()
                if needsVPN, model.link.status == .unknown { await model.link.check() }
            }
    }
}

extension View {
    func accountSetup() -> some View { modifier(AccountSetupModifier()) }
}

struct NumberedStep: View {
    let number: Int
    let text: LocalizedStringKey

    init(_ number: Int, _ text: LocalizedStringKey) { (self.number, self.text) = (number, text) }

    var body: some View { Label { Text(text) } icon: { Image(systemName: "\(number).circle") }.font(.subheadline) }
}

struct PairingSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            if let pairing = model.link.pairing, !model.link.isPairing {
                Label { Text("Paired with \(pairing.name)") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                Button("Pair Again", systemImage: "arrow.clockwise") { pair() }
            } else if model.link.isPairing {
                switch model.link.pairingStep {
                case .code(let code):
                    LabeledContent("Code") { Text(code).font(.title2.monospaced().bold()).textSelection(.enabled) }
                case .again:
                    Label("That didn’t work. Choose Pinion in Settings again.", systemImage: "arrow.clockwise").foregroundStyle(.orange)
                default:
                    Label { Text("Waiting for you to choose Pinion in Settings") } icon: { ProgressView() }
                }
                NumberedStep(1, "Open **Settings › Privacy & Security › Developer Mode**.")
                NumberedStep(2, "At the bottom, tap **Pair with Pinion**.")
                NumberedStep(3, "Type in the code that shows up in a notification.")
                Button("Stop", role: .cancel) { model.link.stopPairing() }
            } else {
                Button("Pair This iPhone", systemImage: "link") { pair() }
            }
            if case .failed(let message) = model.link.pairingStep { Text(message).font(.subheadline).foregroundStyle(.red) }
        } header: {
            Text("1. Pairing")
        } footer: {
            Text("Lets Pinion do what a Mac does with an iPhone that’s plugged in. Developer Mode has to be on, and the iPhone has to be on Wi-Fi. If Pinion isn’t in the list, allow Local Network for it in Settings.")
        }
    }

    private func pair() {
        Task {
            guard await WiFi.confirm() else { return }
            await model.link.pair()
            model.makeCertificateIfReady()
        }
    }
}

struct AccountSection: View {
    @Environment(AppModel.self) private var model
    @State private var isSigningOut = false

    private var account: AccountStore.Account? { model.accounts.account }

    var body: some View {
        let setup = model.setup
        Section {
            if let account {
                LabeledContent("Signed In") { Text(account.email).privacySensitive() }
                if account.teams.count > 1 {
                    Picker("Team", selection: Binding(get: { account.teamID }, set: { id in
                        if let team = account.teams.first(where: { $0.id == id }) {
                            model.accounts.use(team)
                            model.makeCertificateIfReady()
                        }
                    })) { ForEach(account.teams) { Text($0.name).tag($0.id) } }
                }
                LabeledContent("Kind") { Text(account.isFree ? "Free" : "Paid") }
                if setup.isMaking {
                    Label { Text("Asking Apple for a certificate") } icon: { ProgressView() }
                } else if model.certificates.all.contains(where: model.accounts.owns) {
                    Label { Text("It has a certificate") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                } else {
                    Button("Get a Certificate", systemImage: "person.text.rectangle") { model.makeCertificateIfReady() }.disabled(model.link.pairing == nil)
                }
                Button("Sign In Again", systemImage: "arrow.clockwise") { setup.isSigningIn = true }
                Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { isSigningOut = true }
                    .confirmationDialog("Sign out?", isPresented: $isSigningOut, titleVisibility: .visible) {
                        Button("Sign Out", role: .destructive) { model.accounts.signOut() }
                    } message: {
                        Text("Apps that are installed keep working until their week is over. To sign them again, you’ll have to sign in again.")
                    }
            } else {
                Button("Sign In", systemImage: "person.crop.circle") { setup.isSigningIn = true }
            }
            if let problem = setup.problem { Text(problem).font(.subheadline).foregroundStyle(.red) }
        } header: {
            Text("2. Account")
        } footer: {
            if account == nil { Text("Your password goes to Apple and nowhere else, and Pinion doesn’t keep it.") }
        }
    }
}

struct VPNSection: View {
    @Environment(AppModel.self) private var model
    /// Even if it works already.
    var showsSteps = false
    var header: LocalizedStringKey? = "3. Reaching This iPhone"

    var body: some View {
        Section {
            switch model.link.status {
            case .ready: Label { Text("This iPhone can be reached") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            case .checking: Label { Text("Trying it") } icon: { ProgressView() }
            case .failed(let message): Text(message).font(.subheadline).foregroundStyle(.red)
            case .unknown: EmptyView()
            }
            if showsSteps || model.link.status != .ready {
                Link(destination: URL(string: "https://apps.apple.com/app/wireguard/id1441195209")!) { Label("Get WireGuard", systemImage: "arrow.down.app") }
                if let file = model.link.file {
                    ShareLink(item: file) { Label("Add Pinion to WireGuard", systemImage: "square.and.arrow.up") }
                }
                NumberedStep(1, "Get the free WireGuard app from the App Store.")
                NumberedStep(2, "Share the file above, and choose **WireGuard**.")
                NumberedStep(3, "Turn on **Pinion** in WireGuard, then come back.")
                Text("If Pinion is already in WireGuard, delete it there first.").font(.footnote).foregroundStyle(.secondary)
            } else {
                NavigationLink { VPNView() } label: { Label("Set Up WireGuard Again", systemImage: "network") }
            }
            NavigationLink { AutomaticVPNView() } label: { Label("Turn It On by Itself", systemImage: "bolt.badge.automatic") }
            Button("Try It", systemImage: "arrow.trianglehead.2.clockwise.rotate.90") { Task { await model.link.check() } }
                .disabled(model.link.pairing == nil || model.link.status == .checking)
        } header: {
            if let header { Text(header) }
        } footer: {
            Text("iOS doesn’t let apps talk to the iPhone they’re on, except through a VPN. This one ends in Pinion and goes nowhere else, so the rest of your connections stay as they are. It only has to be on while something is being installed. If you already use LocalDevVPN, that works too.")
        }
    }
}

/// What Apple knows this account's apps by, and when that's over.
struct AppIDsView: View {
    @Environment(AppModel.self) private var model
    @State private var isAsking = false
    @State private var problem: String?

    var body: some View {
        let account = model.accounts.account
        let ids = (account?.ids ?? []).sorted { ($0.ends ?? .infinity, $0.name) < ($1.ends ?? .infinity, $1.name) }
        List {
            Section {
                if let left = account?.idsLeft {
                    LabeledContent("Left This Week") { if let max = account?.idsMax { Text("\(left) of \(max)") } else { Text(left, format: .number) } }
                }
                if let problem { Text(problem).font(.subheadline).foregroundStyle(.red) }
            } footer: {
                Text("Every new app takes one, and it comes back a week later. Installing or renewing an app that has one already is free. Removing an app doesn’t give its ID back any sooner.")
            }
            Section {
                ForEach(ids) { one in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(library(one)?.name ?? one.name).font(.headline).oneLine()
                        Text(one.id).font(.footnote.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                        if let date = one.date { Text("Until \(date.formatted(date: .abbreviated, time: .shortened))").font(.footnote).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .overlay { if ids.isEmpty, isAsking { ProgressView() } }
        .navigationTitle("App IDs")
        .navigationBarTitleDisplayMode(.inline)
        .task { await ask() }
        .refreshable { await ask() }
    }

    private func library(_ one: AccountStore.AppID) -> LibraryApp? { model.library.apps.first { $0.lastInstall?.bundleID.lowercased() == one.id.lowercased() } }

    private func ask() async {
        isAsking = true
        do {
            try await model.accounts.listIDs()
            problem = nil
        } catch { problem = error.said }
        isAsking = false
    }
}

/// The apps that take up the three places, each of which can be given up for another one.
struct FreeAppsSection: View {
    @Environment(AppModel.self) private var model
    let apps: [AppModel.FreeApp]
    @State private var removing: AppModel.FreeApp?
    @State private var busy: String?
    @State private var partial: (free: AppModel.FreeApp, count: Int)?
    @AppStorage(Renewals.key) private var renews = true
    @State private var problem: String?

    var body: some View {
        Section {
            LabeledContent("Apps") { Text("\(apps.count) of \(AppModel.freeLimit)").foregroundStyle(apps.count >= AppModel.freeLimit ? .orange : .secondary) }
            ForEach(apps) { row($0) }
            if let copied = model.link.copying { Label { Text("Copying its data: \(copied.formatted(.byteCount(style: .file)))") } icon: { ProgressView() } }
            if let problem { Text(problem).font(.subheadline).foregroundStyle(.red) }
        } header: {
            Text("In Use")
        } footer: {
            Text("iOS allows three apps from free accounts on each iPhone, and Pinion is one of them if it was installed that way. LiveContainer counts as one, however many apps you put in it.")
        }
        .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, titleVisibility: .visible, presenting: removing) { free in
            if free.app != nil { Button("Remove and Keep Its Data") { remove(free, keeps: true) } }
            Button("Remove with Its Data", role: .destructive) { remove(free, keeps: false) }
        } message: { free in
            free.app == nil
                ? Text("It’s deleted from this iPhone, with everything it has saved. It isn’t in Pinion’s library, so you’d need its file to install it again.")
                : Text("\(Text("It stays in Pinion’s library. If you keep its data, its files and settings are put back when you install it again, though you may have to sign in again.")) \(StillTested.text)")
        }
        .confirmationDialog("Some of its data couldn’t be copied", isPresented: Binding { partial != nil } set: { if !$0 { partial = nil } }, titleVisibility: .visible, presenting: partial) { partial in
            Button("Remove Anyway", role: .destructive) { remove(partial.free, keeps: false, forgets: false) }
        } message: { partial in
            Text("Files that would be lost: \(partial.count). The rest is safe in Pinion. The app is still on this iPhone.")
        }
        if model.canRenewAny {
            Section {
                RenewButton()
                Toggle(isOn: $renews) { Label("Renew by Itself", systemImage: "clock.arrow.2.circlepath") }
            } footer: {
                if let last = model.renewals.last { Text("Last time: \(last.date.formatted(date: .abbreviated, time: .shortened)). \(last.problem ?? last.renewed.formatted(.list(type: .and)))") } else {
                    Text("When Pinion can reach this iPhone, apps with less than four days left get another week. They aren’t installed again, so it only takes seconds, and nothing in them changes.")
                }
            }
        }
    }

    private func row(_ free: AppModel.FreeApp) -> some View {
        AdaptiveRow {
            if let app = free.app { AppIcon(app: app, size: 36) } else {
                Image(systemName: free.isPinion ? "signature" : "app.dashed").font(.title3).foregroundStyle(Color.pinion).frame(width: 36, height: 36).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(free.name).oneLine()
                if free.isPinion { Text("This app").font(.footnote).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            if let expires = free.expires { DaysLeft(until: expires, isShort: true) }
            if busy == free.id { ProgressView() } else if !free.isPinion {
                Button("Remove", systemImage: "minus.circle.fill") { removing = free }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.red).disabled(busy != nil || model.installer.isBusy)
                    .accessibilityLabel("Remove \(free.name)")
            }
        }
    }

    /// - Parameter forgets: Whether to throw away what was kept, for when it was meant to go with the app.
    private func remove(_ free: AppModel.FreeApp, keeps: Bool, forgets: Bool = true) {
        (busy, problem) = (free.id, nil)
        Task {
            guard await WiFi.confirm() else { return busy = nil }
            do {
                if keeps {
                    let missing = try await model.saveData(of: free)
                    guard missing == 0 else {
                        (partial, busy) = ((free, missing), nil)
                        return
                    }
                } else if forgets, let id = free.app?.id { model.saved.remove(id) }
                try await model.remove(free)
            } catch { problem = error.said }
            busy = nil
        }
    }
}

/// Until enough people have tried it on real iPhones, as what goes wrong here can't be undone.
struct StillTested: View {
    static let text = Text("Keeping data is still being tested, so don’t rely on it for anything you can’t lose.")

    var body: some View { Self.text.foregroundStyle(.orange) }
}

/// What was kept from an app that was removed to make room.
struct KeptDataSection: View {
    @Environment(AppModel.self) private var model
    let app: LibraryApp
    let kept: SavedDataStore.Saved
    @State private var isDeleting = false
    @State private var isPuttingBack = false
    @State private var problem: String?

    var body: some View {
        Section {
            LabeledContent("From \(kept.date.formatted(date: .abbreviated, time: .shortened))") { Text(kept.size, format: .byteCount(style: .file)) }
            // Something went wrong the first time, or it was installed in some other way.
            if app.lastInstall != nil {
                if isPuttingBack { Label { Text("Putting it back") } icon: { ProgressView() } } else {
                    Button("Put It Back Now", systemImage: "arrow.uturn.backward") {
                        (isPuttingBack, problem) = (true, nil)
                        Task {
                            if await WiFi.confirm() { do { _ = try await model.putBack(app.id) } catch { problem = error.said } }
                            isPuttingBack = false
                        }
                    }
                }
            }
            Button("Delete It", systemImage: "trash", role: .destructive) { isDeleting = true }
                .confirmationDialog("Delete the data of \(app.name)?", isPresented: $isDeleting, titleVisibility: .visible) {
                    Button("Delete It", role: .destructive) { model.saved.remove(app.id) }
                } message: {
                    Text("The app starts from nothing the next time you install it.")
                }
            if let problem { Text(problem).font(.subheadline).foregroundStyle(.red) }
        } header: {
            Text("Kept Data")
        } footer: {
            app.lastInstall != nil
                ? Text("Putting it back replaces files with the same name in the app. Close the app first.")
                : Text("It’s put back by itself when you install the app again.")
        }
    }
}

/// iOS can turn on the VPN together with Pinion, but only someone can tell it to.
struct AutomaticVPNView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section {
                Text("Pinion isn’t allowed to turn on a VPN, but the Shortcuts app is. Set this up once, and the VPN is on whenever Pinion is open.")
                AddShortcutLink()
                step(1, "Tap the button above, then **Add Shortcut**.")
                step(2, "When it asks for the VPN, choose **Pinion**.")
                step(3, "Open the shortcut, check that it’s for **Pinion**, and turn its automation on.")
            }
            Section("Or Make It Yourself") {
                Link(destination: URL(string: "shortcuts://create-shortcut")!) { Label("Open Shortcuts", systemImage: "arrow.up.forward.app") }
                step(1, "In a new shortcut, choose **Automation**, then **App**.")
                step(2, "Pick **Pinion**, and choose **Opened**.")
                step(3, "Search for **VPN** and add **Set VPN**. Choose **Connect**, and **Pinion** as the VPN.")
                step(4, "Make sure that it runs without asking.")
            }
            Section {
                step(1, "Do the same again, but choose **Closed**.")
                step(2, "Choose **Disconnect** this time.")
            } header: {
                Text("When You Leave It")
            } footer: {
                Text("This part is up to you. Leaving the VPN on does no harm, as only Pinion uses it. If you do turn it off this way, stay in Pinion until an install is done.")
            }
            Section {
                step(1, "Make an automation for a **Time of Day**, when your iPhone is usually unlocked.")
                step(2, "Add **Set VPN** and choose **Connect**, as above.")
                step(3, "Then add **Renew Apps** from Pinion.")
            } header: {
                Text("Every Day, without Opening Pinion")
            } footer: {
                Text("Apps with less than five days left get another week. It can’t work while your iPhone is locked, so the reminders stay on.")
            }
            Section {
                switch model.link.status {
                case .ready: Label { Text("This iPhone can be reached") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                case .checking: Label { Text("Trying it") } icon: { ProgressView() }
                default: Button("Try It", systemImage: "arrow.trianglehead.2.clockwise.rotate.90") { Task { await model.link.check() } }.disabled(model.link.pairing == nil)
                }
            }
        }
        .navigationTitle("Turn It On by Itself")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View { NumberedStep(number, text) }
}

/// A ready-made shortcut that connects the VPN when Pinion opens. It comes with its trigger, which iOS leaves off until someone turns it on.
struct AddShortcutLink: View {
    private static let address = URL(string: "https://www.icloud.com/shortcuts/a2ccf3fc62894cb893df9da9a793f63f")!

    var body: some View {
        Link(destination: Self.address) { Label("Add “Open Pinion” to Shortcuts", systemImage: "plus.square.on.square").font(.headline) }
    }
}

/// Asks for the address and password, and then for the code that Apple sends.
private struct SignInView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var problem: String?
    @FocusState private var isTypingCode: Bool

    var body: some View {
        let accounts = model.accounts
        NavigationStack {
            Form {
                if let question = accounts.question { codeSection(question) } else {
                    Section {
                        TextField("Email", text: $email).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Password", text: $password).textContentType(.password)
                    } footer: {
                        if let problem { Text(problem).foregroundStyle(.red) } else {
                            Text("Your password goes to Apple and nowhere else, and Pinion doesn’t keep it.")
                        }
                    }
                    .disabled(accounts.isBusy)
                }
            }
            .navigationTitle("Sign In")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") {
                        accounts.giveUp()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if accounts.question != nil {
                        Button("Continue", systemImage: "checkmark") { send() }.disabled(code.count < 6)
                    } else if accounts.isBusy { ProgressView() } else {
                        Button("Sign In", systemImage: "checkmark") { signIn() }.disabled(email.isEmpty || password.isEmpty)
                    }
                }
            }
        }
        .interactiveDismissDisabled(accounts.isBusy)
        .presentationDetents([.medium, .large])
        .onAppear { email = accounts.account?.email ?? "" }
    }

    private func codeSection(_ question: AccountStore.Question) -> some View {
        Section {
            TextField("Code", text: $code)
                .textContentType(.oneTimeCode).keyboardType(.numberPad).font(.title2.monospaced())
                .focused($isTypingCode)
                .onAppear { isTypingCode = true }
                .onChange(of: code) { if code.count > 6 { code = String(code.prefix(6)) } }
            ForEach(question.numbers) { number in
                Button("Text \(number.number)", systemImage: "message") { model.accounts.sendText(to: number.id) }
            }
            if question.isSMS { Button("Send It to My Devices", systemImage: "iphone") { model.accounts.askDevices() } }
            Button("Send Again", systemImage: "arrow.clockwise") { model.accounts.sendAgain() }
        } header: {
            Text("Verification Code")
        } footer: {
            if question.problem != nil { Text("Apple didn’t accept that. Try again, or get a new code.").foregroundStyle(.red) } else {
                question.isSMS ? Text("Apple has sent it in a text message.") : Text("It’s on your other Apple devices, or on this one.")
            }
        }
    }

    private func send() {
        model.accounts.send(code: code)
        code = ""
    }

    private func signIn() {
        problem = nil
        Task {
            do {
                try await model.accounts.signIn(email, password)
                password = ""
                dismiss()
            } catch {
                problem = error.said
            }
        }
    }
}

/// Puts an app into LiveContainer instead of installing it, where it doesn't take up one of the three places.
struct LiveContainerSection: View {
    @Environment(AppModel.self) private var model
    let app: LibraryApp
    @State private var file: URL?
    @State private var isSending = false

    var body: some View {
        Section {
            if model.canSend(app) {
                Button { send() } label: {
                    if isSending { Label { Text("Sending") } icon: { ProgressView() } } else { Label("Send to LiveContainer", systemImage: "shippingbox.and.arrow.backward") }
                }
                .disabled(isSending)
            } else if let file {
                ShareLink(item: file) { Label("Choose LiveContainer", systemImage: "square.and.arrow.up") }
            } else {
                Button("Send to LiveContainer", systemImage: "shippingbox.and.arrow.backward") {
                    do { file = try model.named(app) } catch { model.problem = error.said }
                }
            }
            NavigationLink("Set Up LiveContainer") { LiveContainerView() }
        } footer: {
            Text("Runs the app inside LiveContainer, so it doesn’t count towards the three. It goes there as it came, without mods or options from here. Notifications from the internet and widgets don’t work in there.")
        }
    }

    private func send() {
        isSending = true
        Task {
            do { try await model.sendToLiveContainer(app) } catch { model.problem = error.said }
            isSending = false
        }
    }
}

/// Everything about LiveContainer in one place: getting it, letting it sign, and filling it.
struct LiveContainerView: View {
    @Environment(AppModel.self) private var model
    @State private var chosen: [UUID] = []
    @State private var sent: Set<UUID> = []
    @State private var isSending = false
    @State private var isGiving = false
    @State private var problem: String?

    private var apps: [LibraryApp] {
        model.library.apps.filter { $0.id != model.liveContainerApp?.id && !model.isOwn($0) && !model.library.isCopy($0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var next: LibraryApp? { chosen.first { !sent.contains($0) }.flatMap { model.library[$0] } }

    var body: some View {
        List {
            Section {
                if model.hasLiveContainer {
                    Label { Text("LiveContainer is installed") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                } else if let item = model.liveContainerDownload, item.isActive {
                    LabeledContent("Downloading") { DownloadProgress(item: item) }
                } else {
                    Button("Get LiveContainer", systemImage: "arrow.down.circle") { Task { await model.getLiveContainer() } }
                }
            } header: {
                Text("1. Install It")
            } footer: {
                Text("It runs other apps inside itself. They need no place, no app ID and no renewing of their own.")
            }
            Section {
                if model.hasGivenCertificate {
                    Label { Text("It has your certificate") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                }
                Button(model.hasGivenCertificate ? "Give It Again" : "Give It Your Certificate", systemImage: "key") { isGiving = true }
                    .disabled(!model.hasLiveContainer || model.liveContainerCertificate == nil)
                    .confirmationDialog("Give LiveContainer this certificate?", isPresented: $isGiving, titleVisibility: .visible) {
                        Button("Give It") {
                            guard let certificate = model.liveContainerCertificate else { return }
                            Task { do { try await model.giveToLiveContainer(certificate) } catch { problem = error.said } }
                        }
                    } message: {
                        Text("It gets the private key and its password. Only do this with a LiveContainer that you installed yourself.")
                    }
            } header: {
                Text("2. Let It Sign")
            } footer: {
                Text("LiveContainer signs the apps in it by itself, with the certificate that it was installed with.")
            }
            Section {
                if apps.isEmpty { Text("Your library is empty.").foregroundStyle(.secondary) }
                ForEach(apps) { app in
                    Button { toggle(app.id) } label: {
                        AdaptiveRow {
                            Image(systemName: chosen.contains(app.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(chosen.contains(app.id) ? Color.pinion : .secondary)
                            AppIcon(app: app, size: 36)
                            Text(app.name).oneLine()
                            Spacer(minLength: 0)
                            if sent.contains(app.id) { Text("Sent").font(.footnote).foregroundStyle(.green) } else if !model.canSend(app) { Text("Needs the VPN").font(.footnote).foregroundStyle(.secondary) }
                        }
                    }
                    .tint(.primary)
                    .accessibilityAddTraits(chosen.contains(app.id) ? .isSelected : [])
                }
                if let next {
                    Button { send(next) } label: {
                        if isSending {
                            Label { if let copied = model.link.copying { Text("Copying: \(copied.formatted(.byteCount(style: .file)))") } else { Text("Sending") } } icon: { ProgressView() }
                        } else { Label("Send \(next.name)", systemImage: "paperplane").font(.headline) }
                    }
                    .disabled(isSending || !model.hasLiveContainer)
                    LabeledContent("Sent") { Text("\(chosen.count { sent.contains($0) }) of \(chosen.count)") }
                }
                if let problem { Text(problem).font(.subheadline).foregroundStyle(.red) }
            } header: {
                Text("3. Put Apps in It")
            } footer: {
                Text("Pick as many as you like. LiveContainer takes one at a time: when it’s done with an app, come back here and send the next.")
            }
        }
        .navigationTitle("LiveContainer")
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.link.pairing != nil, model.link.status != .ready || model.link.seen == nil { await model.link.check() } }
    }

    private func toggle(_ id: UUID) {
        if let index = chosen.firstIndex(of: id) { chosen.remove(at: index) } else { chosen.append(id) }
        sent.remove(id)
    }

    private func send(_ app: LibraryApp) {
        (isSending, problem) = (true, nil)
        Task {
            do {
                try await model.sendToLiveContainer(app)
                sent.insert(app.id)
            } catch { problem = error.said }
            isSending = false
        }
    }
}
