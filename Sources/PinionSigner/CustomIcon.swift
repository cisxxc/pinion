import Foundation

/// An icon to give an app instead of its own.
public struct CustomIcon: Sendable {
    /// The sizes in pixels that iOS wants, by file name.
    public static let sizes: [(name: String, pixels: Int)] = [
        ("PinionIcon60x60@2x.png", 120), ("PinionIcon60x60@3x.png", 180),
        ("PinionIcon76x76@2x~ipad.png", 152), ("PinionIcon83.5x83.5@2x~ipad.png", 167),
    ]

    let files: [String: Data]

    /// - Parameter render: Makes a PNG of the icon in a size.
    public init(render: (Int) -> Data) {
        files = Dictionary(uniqueKeysWithValues: Self.sizes.map { ($0.name, render($0.pixels)) })
    }

    /// Points an Info.plist at these files. Icons to switch to inside the app stay.
    static func use(in info: inout [String: Any]) {
        for (key, names) in [("CFBundleIcons", ["PinionIcon60x60"]), ("CFBundleIcons~ipad", ["PinionIcon60x60", "PinionIcon76x76", "PinionIcon83.5x83.5"])] {
            var icons = info[key] as? [String: Any] ?? [:]
            // Without a name, as that would be looked up in the app's asset catalogue first.
            icons["CFBundlePrimaryIcon"] = ["CFBundleIconFiles": names]
            info[key] = icons
        }
        for key in ["CFBundleIconFile", "CFBundleIconFiles", "CFBundleIconName"] { info[key] = nil }
    }
}
