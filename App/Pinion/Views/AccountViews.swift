import SwiftUI

/// Everything that signing with an Apple Account takes, in the order that it has to be done.
struct AccountView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var isSigningIn = false
    @State private var isSigningOut = false
    @State private var isReplacing = false
    @State private var isMaking = false
    @State private var problem: String?
    @AppStorage(AccountStore.serverKey) private var server = ""

    private var account: AccountStore.Account? { model.accounts.account }
    private var certificate: SavedCertificate? { model.certificates.all.first(where: model.accounts.owns) }
    private var isFree: Bool { account?.isFree ?? true }

    var body: some View {
        List {
            Section {
                Text("Sign apps without a certificate file. Pinion asks Apple for one, the way that Xcode does on a Mac. It works with a free account, for up to three apps at a time.")
            } footer: {
                Text("This is new and still being tested. Apple has no official way for apps to do this, so an account that isn’t your main one is the safer choice.")
            }
            pairingSection
            accountSection
            if isFree { vpnSection }
            if let certificate {
                if certificate.isFree { FreeAppsSection(apps: model.freeApps(of: certificate)) }
                certificateSection(certificate)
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
        }
        .navigationTitle("Apple Account")
        .sheet(isPresented: $isSigningIn, onDismiss: { make() }) { SignInView().tint(Color.pinion) }
        .confirmationDialog("Sign out?", isPresented: $isSigningOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { model.accounts.signOut() }
        } message: {
            Text("Apps that are installed keep working until their week is over. To sign them again, you’ll have to sign in again.")
        }
        .confirmationDialog("Replace a certificate?", isPresented: $isReplacing, titleVisibility: .visible) {
            Button("Replace", role: .destructive) { make(replacing: true) }
        } message: {
            if OwnSignature.profile?.teamID == account?.teamID {
                Text("Pinion itself was signed with this account. If its certificate is the one that’s ended, Pinion stops opening until you install it again the way you did before.")
            } else {
                Text("One that this account already has is ended to make room. Apps that were signed with it by another tool, such as SideStore or Xcode, stop opening until you sign them again there.")
            }
        }
        .onChange(of: phase) {
            // Back from Settings or from WireGuard.
            if phase == .active, model.link.pairing != nil, isFree, model.link.status != .ready { Task { await model.link.check() } }
        }
        .task {
            await model.link.startLoopback()
            if model.link.pairing != nil, isFree, model.link.status == .unknown { await model.link.check() }
        }
    }

    // MARK: Pairing

    private var pairingSection: some View {
        Section {
            if let pairing = model.link.pairing, !model.link.isPairing {
                Label { Text("Paired with \(pairing.name)") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                Button("Pair Again", systemImage: "arrow.clockwise") { Task { await pair() } }
            } else if model.link.isPairing {
                switch model.link.pairingStep {
                case .code(let code):
                    LabeledContent("Code") { Text(code).font(.title2.monospaced().bold()).textSelection(.enabled) }
                case .again:
                    Label("That didn’t work. Choose Pinion in Settings again.", systemImage: "arrow.clockwise").foregroundStyle(.orange)
                default:
                    Label { Text("Waiting for you to choose Pinion in Settings") } icon: { ProgressView() }
                }
                step(1, "Open **Settings › Privacy & Security › Developer Mode**.")
                step(2, "At the bottom, tap **Pair with Pinion**.")
                step(3, "Type in the code that shows up in a notification.")
                Button("Stop", role: .cancel) { model.link.stopPairing() }
            } else {
                Button("Pair This iPhone", systemImage: "link") { Task { await pair() } }
            }
            if case .failed(let message) = model.link.pairingStep { Text(message).font(.subheadline).foregroundStyle(.red) }
        } header: {
            Text("1. Pairing")
        } footer: {
            Text("Lets Pinion do what a Mac does with an iPhone that’s plugged in. Developer Mode has to be on, and the iPhone has to be on Wi-Fi. If Pinion isn’t in the list, allow Local Network for it in Settings.")
        }
    }

    private func pair() async {
        await model.link.pair()
        make()
    }

    // MARK: The account

    private var accountSection: some View {
        Section {
            if let account {
                LabeledContent("Signed In") { Text(account.email).privacySensitive() }
                if account.teams.count > 1 {
                    Picker("Team", selection: Binding(get: { account.teamID }, set: { id in
                        if let team = account.teams.first(where: { $0.id == id }) {
                            model.accounts.use(team)
                            make()
                        }
                    })) { ForEach(account.teams) { Text($0.name).tag($0.id) } }
                }
                LabeledContent("Kind") { Text(account.isFree ? "Free" : "Paid") }
                if let left = account.idsLeft { LabeledContent("App IDs Left This Week") { Text(left, format: .number) } }
                if isMaking {
                    Label { Text("Asking Apple for a certificate") } icon: { ProgressView() }
                } else if certificate == nil {
                    Button("Get a Certificate", systemImage: "person.text.rectangle") { make(again: true) }.disabled(model.link.pairing == nil)
                }
                Button("Sign In Again", systemImage: "arrow.clockwise") { isSigningIn = true }
                Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { isSigningOut = true }
            } else {
                Button("Sign In", systemImage: "person.crop.circle") { isSigningIn = true }
            }
            if let problem { Text(problem).font(.subheadline).foregroundStyle(.red) }
        } header: {
            Text("2. Account")
        } footer: {
            account == nil
                ? Text("Your password goes to Apple and nowhere else, and Pinion doesn’t keep it.")
                : Text("Each new app and each of its extensions takes one app ID. A free account can make ten in a week.")
        }
    }

    /// As soon as there's an account and a pairing, as Apple needs both.
    private func make(replacing: Bool = false, again: Bool = false) {
        guard account != nil, model.link.pairing != nil, !isMaking, certificate == nil || replacing else { return }
        isMaking = true
        problem = nil
        Task {
            do { try await model.makeCertificate(replacing: replacing) } catch {
                problem = error.said
                if (error as? Core.Problem)?.kind == "tooManyCertificates" { isReplacing = true }
            }
            isMaking = false
        }
    }

    // MARK: The VPN

    private var vpnSection: some View {
        Section {
            switch model.link.status {
            case .ready: Label { Text("This iPhone can be reached") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            case .checking: Label { Text("Trying it") } icon: { ProgressView() }
            case .failed(let message): Text(message).font(.subheadline).foregroundStyle(.red)
            case .unknown: EmptyView()
            }
            if model.link.status != .ready {
                Link(destination: URL(string: "https://apps.apple.com/app/wireguard/id1441195209")!) { Label("Get WireGuard", systemImage: "arrow.down.app") }
                if let file = model.link.file {
                    ShareLink(item: file) { Label("Add Pinion to WireGuard", systemImage: "square.and.arrow.up") }
                }
                step(1, "Get the free WireGuard app from the App Store.")
                step(2, "Share the file above, and choose **WireGuard**.")
                step(3, "Turn on **Pinion** in WireGuard, then come back.")
            }
            NavigationLink { AutomaticVPNView() } label: { Label("Turn It On by Itself", systemImage: "bolt.badge.automatic") }
            Button("Try It", systemImage: "arrow.trianglehead.2.clockwise.rotate.90") { Task { await model.link.check() } }
                .disabled(model.link.pairing == nil || model.link.status == .checking)
        } header: {
            Text("3. Reaching This iPhone")
        } footer: {
            Text("iOS doesn’t let apps talk to the iPhone they’re on, except through a VPN. This one ends in Pinion and goes nowhere else, so the rest of your connections stay as they are. It only has to be on while something is being installed. If you already use LocalDevVPN, that works too.")
        }
    }

    // MARK: What there is

    private func certificateSection(_ certificate: SavedCertificate) -> some View {
        Section {
            NavigationLink { ExpiryView() } label: { Label("When Apps Expire", systemImage: "calendar") }
            Button("Get a New Certificate", systemImage: "arrow.trianglehead.2.clockwise.rotate.90") { isReplacing = true }.disabled(isMaking)
        } footer: {
            if certificate.isFree { Text("Apps from a free account open for a week. Pinion reminds you two days before that and again on the last day, if they haven’t been renewed by then.") }
        }
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        Label { Text(text) } icon: { Image(systemName: "\(number).circle") }.font(.subheadline)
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
                : Text("It stays in Pinion’s library. If you keep its data, its files and settings are put back when you install it again, though you may have to sign in again.")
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
            if app.lastInstall?.isShort == true {
                if isPuttingBack { Label { Text("Putting it back") } icon: { ProgressView() } } else {
                    Button("Put It Back Now", systemImage: "arrow.uturn.backward") {
                        (isPuttingBack, problem) = (true, nil)
                        Task {
                            do { _ = try await model.putBack(app.id) } catch { problem = error.said }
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
            app.lastInstall?.isShort == true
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
                Link(destination: URL(string: "shortcuts://create-automation")!) { Label("Open Shortcuts", systemImage: "arrow.up.forward.app") }
            }
            Section("When Pinion Opens") {
                step(1, "In Shortcuts, open **Automation** and tap **+**.")
                step(2, "Choose **App**, pick **Pinion**, and tick **Is Opened**.")
                step(3, "Choose **Run Immediately**, then **Next**.")
                step(4, "Search for **VPN** and add **Set VPN**. Choose **Connect**, and **Pinion** as the VPN.")
            }
            Section {
                step(1, "Do the same again, but tick **Is Closed**.")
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

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        Label { Text(text) } icon: { Image(systemName: "\(number).circle") }.font(.subheadline)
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

    var body: some View {
        Section {
            if let link = model.liveContainerLink(for: app) {
                Button("Send to LiveContainer", systemImage: "shippingbox.and.arrow.backward") { Task { await model.openLiveContainer(link) } }
            } else if let file {
                ShareLink(item: file) { Label("Choose LiveContainer", systemImage: "square.and.arrow.up") }
            } else {
                Button("Send to LiveContainer", systemImage: "shippingbox.and.arrow.backward") { makeFile() }
            }
        } footer: {
            Text("Runs the app inside LiveContainer, so it doesn’t count towards the three. It goes there as it came, without mods or options from here. Notifications from the internet and widgets don’t work in there.")
        }
    }

    /// The library's own has no name that means anything.
    private func makeFile() {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("Signing-\(UUID().uuidString)")
        let name = app.name.map { "/:\\?*\"<>|".contains($0) ? "-" : String($0) }.joined()
        let copy = folder.appendingPathComponent("\(name).ipa")
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            // The same data under another name, so it takes up no room.
            if (try? files.linkItem(at: model.library.ipa(for: app.id), to: copy)) == nil { try files.copyItem(at: model.library.ipa(for: app.id), to: copy) }
            file = copy
        } catch {
            model.problem = error.said
        }
    }
}
