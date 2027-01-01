import SwiftUI

struct AppearanceView: View {
    @State private var appearance = Appearance.shared
    @State private var problem: String?

    var body: some View {
        Form {
            Section("Mode") {
                Picker("Mode", selection: $appearance.mode) {
                    ForEach(Appearance.Mode.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 12)], spacing: 12) {
                    ForEach(Appearance.presets, id: \.accent) { preset in
                        swatch(preset.name, preset.accent)
                    }
                }
                .padding(.vertical, 6)
                ColorPicker("Custom Colour", selection: custom, supportsOpacity: false)
                if appearance.accent != .lavender {
                    Button("Reset to Lavender") { appearance.accent = .lavender }
                }
            } header: {
                Text("Accent Colour")
            } footer: {
                Text("If a colour would be hard to read, Pinion uses a slightly darker or lighter shade of it.")
            }
            Section {
                HStack(alignment: .top) {
                    ForEach(Appearance.Icon.allCases) { icon in
                        Button { use(icon) } label: { choice(icon) }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(appearance.icon == icon ? .isSelected : [])
                    }
                }
                .padding(.vertical, 6)
            } header: {
                Text("App Icon")
            } footer: {
                if let problem {
                    Text(problem).foregroundStyle(.red)
                } else {
                    Text("Each icon has light, dark and tinted versions. To have them change with dark mode, hold your Home Screen, tap Edit, then Customise, and choose Auto.")
                }
            }
            Section {
                Button { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } } label: { Label("Language", systemImage: "character.bubble") }.tint(.primary)
            }
        }
        .navigationTitle("Appearance and Language")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var custom: Binding<Color> {
        Binding {
            Color(red: appearance.accent.red, green: appearance.accent.green, blue: appearance.accent.blue)
        } set: { colour in
            let parts = colour.resolve(in: EnvironmentValues())
            appearance.accent = Accent(red: Double(parts.red), green: Double(parts.green), blue: Double(parts.blue))
        }
    }

    private func swatch(_ name: LocalizedStringKey, _ accent: Accent) -> some View {
        let isChosen = appearance.accent == accent
        return Button { appearance.accent = accent } label: {
            Circle()
                .fill(Color(red: accent.red, green: accent.green, blue: accent.blue))
                .overlay {
                    if isChosen {
                        Image(systemName: "checkmark").font(.headline).foregroundStyle(accent.needsDarkText ? .black : .white)
                    }
                }
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(name))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func choice(_ icon: Appearance.Icon) -> some View {
        let isChosen = appearance.icon == icon
        return VStack(spacing: 8) {
            Image("Preview\(icon.rawValue)")
                .resizable()
                .frame(width: 68, height: 68)
                .clipShape(.rect(cornerRadius: 16, style: .continuous))
                .padding(4)
                .overlay {
                    if isChosen { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.pinion, lineWidth: 3) }
                }
            Text(icon.name).font(.footnote).foregroundStyle(isChosen ? Color.pinion : .secondary)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
    }

    private func use(_ icon: Appearance.Icon) {
        Task {
            do {
                try await appearance.use(icon)
                problem = nil
            } catch {
                problem = String(localized: "iOS couldn’t change the icon: \(error.said)")
            }
        }
    }
}
