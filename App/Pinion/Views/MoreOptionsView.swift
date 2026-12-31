import PinionSigner
import SwiftUI

/// The options that make a difference to this app on this device, each with what it does.
struct MoreOptionsView: View {
    let app: AppDetails
    let available: [ExtraOption]
    @Binding var options: SigningOptions

    var body: some View {
        Form {
            ForEach(available) { option in
                Section { control(option) } footer: { Text(about(option)) }
            }
        }
        .navigationTitle("More Options")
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
        case .files: toggle("Show in Files", \.sharesFiles)
        case .smooth: toggle("120 Hz", \.isSmooth)
        case .memory: toggle("More Memory", \.getsMoreMemory)
        case .anyDevice: toggle(UIDevice.current.userInterfaceIdiom == .pad ? "Fill the iPad’s Screen" : "Run on iPhone", \.runsOnAnyDevice)
        case .anyVersion: toggle("Run on This iOS", \.runsOnAnyVersion)
        }
    }

    private func toggle(_ title: LocalizedStringKey, _ path: WritableKeyPath<SigningOptions, Bool?>) -> some View {
        Toggle(title, isOn: Binding(get: { options[keyPath: path] == true }, set: { options[keyPath: path] = $0 ? true : nil }))
    }

    private func about(_ option: ExtraOption) -> LocalizedStringKey {
        switch option {
        case .glass:
            app.traits?.hasGlass == true ? "Turn this off to go back to the flat look from before iOS 26." : "Gives standard buttons and bars the newer look. The app wasn’t made for it, so some screens may look wrong."
        case .appearance: "Doesn’t help with apps that draw their own colours."
        case .files: "Lets you open the app’s documents in Files, under On My iPhone. Everything the app keeps in that folder shows up, including things it meant to hide."
        case .smooth: "Lets the app draw as smoothly as your screen can. It’s mostly for games, and uses more battery."
        case .memory: "Your profile allows it, but the app doesn’t ask. It can stop emulators and other heavy apps from closing."
        case .anyDevice: UIDevice.current.userInterfaceIdiom == .pad ? "The app was made for iPhone. Stretched to this screen, some of it may look odd." : "The app was made for iPad, so some of it may not fit."
        case .anyVersion: "The app was made for a later iOS. It may open, but will close when it needs something that isn’t here."
        }
    }
}

extension SigningOptions {
    func isChanged(_ option: ExtraOption) -> Bool {
        switch option {
        case .glass: usesGlass != nil
        case .appearance: appearance != nil
        case .files: sharesFiles == true
        case .smooth: isSmooth == true
        case .memory: getsMoreMemory == true
        case .anyDevice: runsOnAnyDevice == true
        case .anyVersion: runsOnAnyVersion == true
        }
    }
}
