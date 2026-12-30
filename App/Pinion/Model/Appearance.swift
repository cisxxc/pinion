import Observation
import SwiftUI

/// How Pinion looks. There's one for the whole app, as colours are needed everywhere.
@MainActor @Observable
final class Appearance {
    enum Mode: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: Self { self }
        var name: LocalizedStringKey {
            switch self {
            case .system: "Automatic"
            case .light: "Light"
            case .dark: "Dark"
            }
        }
        var style: UIUserInterfaceStyle {
            switch self {
            case .system: .unspecified
            case .light: .light
            case .dark: .dark
            }
        }
    }

    enum Icon: String, CaseIterable, Identifiable {
        case wing = "AppIcon", turbine = "Turbine", letter = "Letter"
        var id: Self { self }
        var name: LocalizedStringKey {
            switch self {
            case .wing: "Wing"
            case .turbine: "Turbine"
            case .letter: "Letter"
            }
        }
    }

    static let shared = Appearance()

    static let presets: [(name: LocalizedStringKey, accent: Accent)] = [
        ("Lavender", .lavender), ("Blue", Accent(hex: "0A84FF")!), ("Teal", Accent(hex: "30B0C7")!),
        ("Green", Accent(hex: "34C759")!), ("Yellow", Accent(hex: "FFCC00")!), ("Orange", Accent(hex: "FF9500")!),
        ("Red", Accent(hex: "FF453A")!), ("Pink", Accent(hex: "FF6FA5")!), ("Graphite", Accent(hex: "8E8E93")!),
    ]

    var mode: Mode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: "appearanceMode")
            apply()
        }
    }

    var accent: Accent {
        didSet {
            UserDefaults.standard.set(accent.hex, forKey: "accent")
            apply()
        }
    }

    private(set) var icon: Icon

    private init() {
        mode = UserDefaults.standard.string(forKey: "appearanceMode").flatMap(Mode.init) ?? .system
        accent = UserDefaults.standard.string(forKey: "accent").flatMap(Accent.init) ?? .lavender
        icon = UIApplication.shared.alternateIconName.flatMap(Icon.init) ?? .wing
    }

    func use(_ icon: Icon) async throws {
        guard icon != self.icon else { return }
        try await UIApplication.shared.setAlternateIconName(icon == .wing ? nil : icon.rawValue)
        self.icon = icon
    }

    /// Set on the windows themselves, so that sheets, alerts and the file picker follow too.
    func apply() {
        let tint = Self.dynamic(accent) { $0 }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                window.overrideUserInterfaceStyle = mode.style
                window.tintColor = tint
            }
        }
    }

    var colour: Color { Color(uiColor: Self.dynamic(accent) { $0 }) }
    /// For text on top of the accent colour.
    var onColour: Color {
        Color(uiColor: Self.dynamic(accent) { $0.needsDarkText ? Accent(red: 0, green: 0, blue: 0) : Accent(red: 1, green: 1, blue: 1) })
    }

    /// iOS asks for the colour from whichever thread it's drawing on, so none of this may expect the main one.
    private nonisolated static func dynamic(_ accent: Accent, _ change: @escaping @Sendable (Accent) -> Accent) -> UIColor {
        UIColor { @Sendable traits in
            let shown = change(accent.readable(inDark: traits.userInterfaceStyle == .dark))
            return UIColor(red: shown.red, green: shown.green, blue: shown.blue, alpha: 1)
        }
    }
}

extension Color {
    /// The colour chosen in Settings. `accentColor` is always the one Pinion comes with.
    @MainActor static var pinion: Color { Appearance.shared.colour }
    @MainActor static var onPinion: Color { Appearance.shared.onColour }
}
