import PinionSigner
import SwiftUI

struct SigningDefaultsView: View {
    @Environment(AppModel.self) private var model
    @State private var options = SigningDefaults.options
    @State private var protection = SigningDefaults.protection
    @State private var presets = SigningDefaults.presets
    @State private var isAsking = false
    @State private var isWorking = false

    var body: some View {
        Form {
            Section {
                Picker("Certificate", selection: Binding(get: { model.certificates.preferred?.id }, set: { id in
                    if let certificate = model.certificates[id] { model.certificates.prefer(certificate) }
                })) {
                    if model.certificates.all.isEmpty { Text("None yet").tag(UUID?.none) }
                    ForEach(model.certificates.all) { Text($0.profile.name).tag(Optional($0.id)) }
                }
                Picker("PPQ Protection", selection: $protection) {
                    Text("Off").tag(SigningDefaults.Protection.off)
                    Text("If the Profile Asks").tag(SigningDefaults.Protection.ifChecked)
                    Text("Always").tag(SigningDefaults.Protection.always)
                }
            } header: {
                Text("New Apps")
            } footer: {
                Text("These are where new apps start, and you can still change each one. PPQ Protection gives an app a bundle ID that isn’t in the App Store. It makes it less likely that Apple notices what you sign, but can’t rule it out.")
            }

            OptionSections(options: $options)

            Section {
                ForEach($presets) { $preset in
                    NavigationLink { PresetView(preset: $preset) } label: { Text(preset.name) }
                }
                .onDelete { presets.remove(atOffsets: $0) }
                Button("Add Preset", systemImage: "plus") { presets.append(SigningPreset(name: String(localized: "New Preset"), options: options)) }
            } header: {
                Text("Presets")
            } footer: {
                Text("Named sets of options, for games or modded apps for example. Use them under More Options when you sign an app.")
            }

            Section {
                Button("Use for Apps You Have") { isAsking = true }.disabled(isWorking || options == .init())
                Button("Reset", role: .destructive) { (options, protection) = (.init(), .ifChecked) }
                    .disabled(options == .init() && protection == .ifChecked)
            } footer: {
                Text("Apps you have only change if you tap the first button. PPQ Protection never does, as they’d install again beside themselves.")
            }
        }
        .navigationTitle("Signing Defaults")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: options) { SigningDefaults.options = options }
        .onChange(of: presets) { SigningDefaults.presets = presets }
        .onChange(of: protection) { SigningDefaults.protection = protection }
        .confirmationDialog("Use these for the apps you have?", isPresented: $isAsking, titleVisibility: .visible) {
            Button("Change Them") {
                isWorking = true
                Task {
                    await model.useDefaultsEverywhere()
                    isWorking = false
                    model.page = .library
                }
            }
        } message: {
            Text("Whatever you’ve set here replaces what those apps have now. Installed apps then wait in the library, to be installed again with one button. They keep their data.")
        }
    }
}

struct PresetView: View {
    @Binding var preset: SigningPreset

    var body: some View {
        Form {
            Section("Name") { TextField("Name", text: $preset.name) }
            OptionSections(options: $preset.options)
        }
        .navigationTitle(preset.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The options that make sense for more than one app.
private struct OptionSections: View {
    @Binding var options: SigningOptions

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    var body: some View {
        Group {
                Section {
                    Picker("Liquid Glass", selection: $options.usesGlass) {
                        Text("Up to the App").tag(Bool?.none)
                        Text("On").tag(Optional(true))
                        Text("Off").tag(Optional(false))
                    }
                    Picker("Appearance", selection: $options.appearance) {
                        Text("Up to the App").tag(String?.none)
                        Text("Always Light").tag(Optional("Light"))
                        Text("Always Dark").tag(Optional("Dark"))
                    }
                    if AppModel.isSmoothScreen, !isPad { toggle(.smooth, \.isSmooth) }
                    if isPad { toggle(.fullScreen, \.isFullScreen) }
                } header: {
                    Text("Look")
                } footer: {
                    Text("Turning Liquid Glass on or off doesn’t suit every app. If one looks wrong or won’t open, change it for that app.")
                }

                Section {
                    toggle(.files, \.sharesFiles)
                    toggle(.game, \.isGame)
                    toggle(.memory, \.getsMoreMemory)
                    toggle(.anyDevice, \.runsOnAnyDevice)
                } header: {
                    Text("What Apps Can Do")
                } footer: {
                    Text("More Memory only works if your profile allows it.")
                }

                Section {
                    Toggle("Remove Extensions", isOn: $options.removesExtensions)
                    toggle(.modsExtensions, \.modsExtensions)
                    inverted(.groups, \.leavesOutGroups)
                } header: {
                    Text("Extensions")
                } footer: {
                    Text("Extensions are widgets, share sheets and the like. Remove them if your profile is made for one app and iOS often refuses to install.")
                }

                Section {
                    toggle(.profile, \.leavesOutProfile)
                } footer: {
                    Text("Hides from apps that they’ve been signed again. It’s best left off here and turned on for the apps that need it, as iOS expects the file to be there and may refuse to install or open them without it.")
                }
        }
    }

    private func toggle(_ option: ExtraOption, _ path: WritableKeyPath<SigningOptions, Bool?>) -> some View {
        Toggle(option.title, isOn: Binding(get: { options[keyPath: path] == true }, set: { options[keyPath: path] = $0 ? true : nil }))
    }

    /// For options that say what's left out.
    private func inverted(_ option: ExtraOption, _ path: WritableKeyPath<SigningOptions, Bool?>) -> some View {
        Toggle(option.title, isOn: Binding(get: { options[keyPath: path] != true }, set: { options[keyPath: path] = $0 ? nil : true }))
    }
}
