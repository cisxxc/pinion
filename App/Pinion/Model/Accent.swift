import Foundation

/// A colour for buttons and highlights, kept as the person picked it.
struct Accent: Equatable, Hashable {
    var red, green, blue: Double

    static let lavender = Accent(hex: "B496DC")!

    init(red: Double, green: Double, blue: Double) {
        (self.red, self.green, self.blue) = (min(max(red, 0), 1), min(max(green, 0), 1), min(max(blue, 0), 1))
    }

    init?(hex: String) {
        guard hex.count == 6, let value = Int(hex, radix: 16) else { return nil }
        self.init(red: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }

    var hex: String { String(format: "%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded())) }

    /// Relative luminance, as WCAG defines it.
    var luminance: Double {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// Dark text is easier to read on it than white.
    var needsDarkText: Bool { luminance > 0.36 }

    /// The nearest shade that can be read as text: darker on a white background, or lighter on a black one.
    func readable(inDark isDark: Bool) -> Accent {
        // Darkened by the rule below, Pinion's own colour looks grey, so its light shade is picked by hand.
        if self == .lavender, !isDark { return Accent(hex: "9169CC")! }
        // These give a contrast of 3.5 to 1 against white, and 4 to 1 against the grey of a list in dark mode.
        let limit = isDark ? 0.21 : 0.25
        func isFine(_ colour: Accent) -> Bool { isDark ? colour.luminance >= limit : colour.luminance <= limit }
        guard !isFine(self) else { return self }
        var low = 0.0, high = 1.0
        for _ in 0..<16 {
            let middle = (low + high) / 2
            if isFine(mixed(middle, isDark: isDark)) { high = middle } else { low = middle }
        }
        return mixed(high, isDark: isDark)
    }

    /// Darkening scales the channels, which keeps the hue. Lightening mixes in white.
    private func mixed(_ amount: Double, isDark: Bool) -> Accent {
        func mix(_ value: Double) -> Double { isDark ? value + (1 - value) * amount : value * (1 - amount) }
        return Accent(red: mix(red), green: mix(green), blue: mix(blue))
    }
}
