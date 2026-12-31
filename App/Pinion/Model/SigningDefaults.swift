import Foundation
import PinionSigner
import UIKit

/// How new apps are set up.
enum SigningDefaults {
    /// When a new app gets a bundle ID that isn't in the App Store.
    enum Protection: String, CaseIterable { case off, ifChecked, always }

    static let protectionKey = "protection"
    private static let key = "signingDefaults"

    static var protection: Protection {
        get {
            if let saved = UserDefaults.standard.string(forKey: protectionKey).flatMap(Protection.init) { return saved }
            // This was a switch in 0.10.
            return UserDefaults.standard.object(forKey: "protectsNewApps") as? Bool == false ? .off : .ifChecked
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: protectionKey) }
    }

    static var presets: [SigningPreset] {
        get { UserDefaults.standard.data(forKey: "signingPresets").flatMap { try? JSONDecoder().decode([SigningPreset].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "signingPresets") }
    }

    static var options: SigningOptions {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(SigningOptions.self, from: $0) } ?? .init() }
        set { UserDefaults.standard.set(newValue == .init() ? nil : try? JSONEncoder().encode(newValue), forKey: key) }
    }
}

extension AppModel {
    /// The options that make a difference to an app on this device.
    func extraOptions(for app: AppDetails, with profile: ProvisioningProfile?) -> [ExtraOption] {
        ExtraOption.available(
            for: app, with: profile, osVersion: UIDevice.current.systemVersion,
            isPad: UIDevice.current.userInterfaceIdiom == .pad, isSmoothScreen: Self.isSmoothScreen
        )
    }

    static var isSmoothScreen: Bool {
        let screen = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first?.screen
        // Apps can arrive with nothing on screen, and then it's better to keep the choice.
        return (screen?.maximumFramesPerSecond ?? 120) > 60
    }

    func withDefaults(_ app: LibraryApp) -> SigningOptions {
        let profile = (certificates[app.certificateID] ?? certificates.preferred)?.profile(for: app.options.bundleID(for: app.details.bundleID))
        return app.options.applying(SigningDefaults.options, extraOptions(for: app.details, with: profile), hasExtensions: app.details.extensionCount > 0)
    }

    /// Apps that would be signed differently if they were new. Pinion itself is left alone.
    var appsUnlikeDefaults: [LibraryApp] { library.apps.filter { !isOwn($0) && withDefaults($0) != $0.options } }

    func useDefaultsEverywhere() async {
        // Ones from before 0.10 haven't been looked at closely enough yet.
        for app in library.apps { await library.readTraits(app.id) }
        for app in appsUnlikeDefaults {
            let options = withDefaults(app)
            library.update(app.id) {
                $0.options = options
                // What's installed isn't what's here any more.
                $0.added = .now
            }
        }
    }
}
