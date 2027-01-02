import PinionSigner
import SwiftUI

/// The options that make a difference to this app on this device, each with what it does.
struct MoreOptionsView: View {
    let app: AppDetails
    let available: [ExtraOption]
    /// The apps that it would share logins with.
    let sharers: [String]
    @Binding var options: SigningOptions
    @State private var presets = SigningDefaults.presets
    @State private var isNaming = false
    @State private var newName = ""

    var body: some View {
        Form {
            Section {
                Menu {
                    ForEach(presets) { preset in
                        Button(preset.name) { options = options.using(preset, available, hasExtensions: app.extensionCount > 0) }
                    }
                    Button("Save These as a Preset", systemImage: "plus") { isNaming = true }
                } label: {
                    Label("Presets", systemImage: "slider.horizontal.3")
                }
            } footer: {
                Text("A preset replaces the options below, but not the app’s name, icon, bundle ID or version.")
            }
            Section {
                LabeledContent("Version") {
                    TextField(app.version, text: Binding(get: { options.version ?? "" }, set: { options.version = $0.isEmpty ? nil : $0 }))
                        .multilineTextAlignment(.trailing).keyboardType(.numbersAndPunctuation).autocorrectionDisabled()
                }
            } footer: {
                Text("Shows another version than the app’s own. A high one can stop the App Store from offering to replace it.")
            }
            if !sharers.isEmpty || options.sharesLogins == true {
                Section { toggle("Shared Logins", \.sharesLogins) } footer: {
                    if sharers.isEmpty { Text("None of your other apps use the same ones right now.") } else {
                        Text("Lets this app read and change logins that it shares with \(sharers.formatted(.list(type: .and))). Only for apps from the same developer that you trust.")
                    }
                }
            }
            ForEach(available) { option in
                Section { control(option) } footer: { Text(about(option)) }
            }
            let others = ExtraOption.allCases.filter { !available.contains($0) }
            if !others.isEmpty {
                Section("Not Needed Here") {
                    ForEach(others) { option in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.title)
                            Text(whyNot(option)).font(.footnote)
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("More Options")
        .alert("New Preset", isPresented: $isNaming) {
            TextField("Name", text: $newName)
            Button("Save") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                newName = ""
                guard !name.isEmpty else { return }
                presets.append(SigningPreset(name: name, options: options))
                SigningDefaults.presets = presets
            }
            Button("Cancel", role: .cancel) {}
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func control(_ option: ExtraOption) -> some View {
        switch option {
        case .glass:
            let usual = app.traits?.hasGlass ?? false
            Toggle("Liquid Glass", isOn: Binding(get: { options.usesGlass ?? usual }, set: { options.usesGlass = $0 == usual ? nil : $0 }))
        case .appearance:
            Picker("Appearance", selection: $options.appearance) {
                Text("Up to the App").tag(String?.none)
                Text("Always Light").tag(Optional("Light"))
                Text("Always Dark").tag(Optional("Dark"))
            }
        case .files: toggle(option.title, \.sharesFiles)
        case .game: toggle(option.title, \.isGame)
        case .links: Toggle(option.title, isOn: Binding(get: { options.refusesLinks != true }, set: { options.refusesLinks = $0 ? nil : true }))
        case .everything: toggle(option.title, \.getsEverything)
        case .fullScreen: toggle(option.title, \.isFullScreen)
        case .duo: toggle(option.title, \.fillsDuo).disabled(options.usesGlass == false)
        case .modsExtensions: toggle(option.title, \.modsExtensions)
        case .groups: Toggle(option.title, isOn: Binding(get: { options.leavesOutGroups != true }, set: { options.leavesOutGroups = $0 ? nil : true }))
        case .profile: toggle(option.title, \.leavesOutProfile)
        case .smooth: toggle(option.title, \.isSmooth)
        case .memory: toggle(option.title, \.getsMoreMemory)
        case .anyDevice: toggle(option.title, \.runsOnAnyDevice)
        case .anyVersion: toggle(option.title, \.runsOnAnyVersion)
        }
    }

    private func whyNot(_ option: ExtraOption) -> LocalizedStringKey {
        switch option {
        case .glass: "The app doesn’t say what it was built for."
        case .appearance: "The app can’t be changed."
        case .files, .game: "The app does this already."
        case .links: "The app has none."
        case .everything: "The app asks for all of it already."
        case .fullScreen: "This is only for iPad."
        case .duo: UIDevice.current.userInterfaceIdiom == .pad ? "This is only for iPhone." : "The app does this already."
        case .modsExtensions: "The app has no extensions."
        case .groups: "The app has none, or your profile doesn’t allow them."
        case .profile: "It’s always there."
        case .smooth: app.traits?.isSmooth == true ? "The app does this already." : "This device doesn’t need it."
        case .memory: app.permissions.contains("com.apple.developer.kernel.increased-memory-limit") ? "The app asks for it already." : "Your profile doesn’t allow it."
        case .anyDevice, .anyVersion: "The app was made for this already."
        }
    }

    private func toggle(_ title: LocalizedStringKey, _ path: WritableKeyPath<SigningOptions, Bool?>) -> some View {
        Toggle(title, isOn: Binding(get: { options[keyPath: path] == true }, set: { options[keyPath: path] = $0 ? true : nil }))
    }

    private func about(_ option: ExtraOption) -> LocalizedStringKey {
        switch option {
        case .glass:
            app.traits?.insistsOnGlass == true ? "Turn this off to try the flat look from before iOS 26. iOS doesn’t let this app choose that itself, so Pinion says it was built for an earlier one. If something goes wrong, turn it back on." : app.traits?.hasGlass == true ? "Turn this off to go back to the flat look from before iOS 26." : "Gives standard buttons and bars the newer look. The app wasn’t made for it, so some screens may look wrong."
        case .appearance: "Doesn’t help with apps that draw their own colours."
        case .files: "Lets you open the app’s documents in Files, under On My iPhone. Everything the app keeps in that folder shows up, including things it meant to hide."
        case .game: "Tells iOS that it’s a game, so it gets more of the processor while it fills the screen."
        case .links: "Turn this off for a copy, so that links open in the original. Signing in through a website may stop working."
        case .everything: "Gives the app every permission in your profile, whether it asks or not. Only for an app or mod that says it needs one."
        case .fullScreen: "Keeps the app out of split view and windows. Newer apps may ignore it."
        case .duo: options.usesGlass == false ? "Doesn’t work with Liquid Glass off." : "Only for iPhone Duo. Fills the unfolded screen by saying that the app was built for iOS 27.1. That also turns on Liquid Glass, and some older apps won’t open with it."
        case .modsExtensions: "Loads the app’s mods in its widgets, share sheet and so on. Few mods need it."
        case .groups: "Apps and extensions signed by you can share data through these. Turning it off keeps this app to itself, but its widgets may stop working."
        case .profile: "Some apps look for this file to tell that they’ve been signed again. iOS expects it to be there, so if the app won’t install or open, turn this off."
        case .smooth: "Lets the app draw as smoothly as your screen can. It’s mostly for games, and uses more battery."
        case .memory: "Your profile allows it, but the app doesn’t ask. It can stop emulators and other heavy apps from closing."
        case .anyDevice: UIDevice.current.userInterfaceIdiom == .pad ? "The app was made for iPhone. Stretched to this screen, some of it may look odd." : "The app was made for iPad, so some of it may not fit."
        case .anyVersion: "The app was made for a later iOS. It may open, but will close when it needs something that isn’t here."
        }
    }
}

extension ExtraOption {
    @MainActor var title: LocalizedStringKey {
        switch self {
        case .glass: "Liquid Glass"
        case .appearance: "Appearance"
        case .files: "Show in Files"
        case .game: "Game Mode"
        case .links: "Open Its Links"
        case .everything: "Everything Your Profile Allows"
        case .fullScreen: "Only Full Screen"
        case .duo: "Fill the iPhone Duo"
        case .modsExtensions: "Mods in Extensions Too"
        case .groups: "Shared App Groups"
        case .profile: "Remove Provisioning File"
        case .smooth: "120 Hz"
        case .memory: "More Memory"
        case .anyDevice: UIDevice.current.userInterfaceIdiom == .pad ? "Fill the iPad’s Screen" : "Run on iPhone"
        case .anyVersion: "Run on This iOS"
        }
    }
}

extension SigningOptions {
    func isChanged(_ option: ExtraOption) -> Bool {
        switch option {
        case .glass: usesGlass != nil
        case .appearance: appearance != nil
        case .files: sharesFiles == true
        case .game: isGame == true
        case .links: refusesLinks == true
        case .everything: getsEverything == true
        case .fullScreen: isFullScreen == true
        case .duo: fillsDuo == true
        case .modsExtensions: modsExtensions == true
        case .groups: leavesOutGroups == true
        case .profile: leavesOutProfile == true
        case .smooth: isSmooth == true
        case .memory: getsMoreMemory == true
        case .anyDevice: runsOnAnyDevice == true
        case .anyVersion: runsOnAnyVersion == true
        }
    }
}
