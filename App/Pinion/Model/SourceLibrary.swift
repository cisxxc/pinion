import Foundation
import PinionSources

/// Sources worth knowing about. None is added until someone chooses it.
///
/// To be listed, a source has to be run by the people who make its apps, offer files that Pinion can sign,
/// and not unlock what an app charges for.
struct SuggestedSource: Identifiable, Hashable, Sendable {
    let name: String
    let about: String
    let address: String
    /// Shown until the source's own icon is there.
    let symbol: String

    var id: String { address }
    var url: URL { SourceAddress(address)?.url ?? URL(string: address)! }

    struct Group: Identifiable, Sendable {
        let name: String
        var note: String?
        let sources: [SuggestedSource]
        var id: String { name }
    }

    static let groups: [Group] = [
        Group(name: String(localized: "Essentials"), sources: [
            SuggestedSource(name: "LiveContainer", about: String(localized: "Runs apps inside one app, so they don’t each need installing."), address: "https://github.com/LiveContainer/LiveContainer/releases/download/1.0/apps.json", symbol: "square.stack.3d.up"),
            SuggestedSource(name: "LiveContainer Nightly", about: String(localized: "The newest changes to LiveContainer, before they’re finished. Expect some bugs."), address: "https://github.com/LiveContainer/LiveContainer/releases/download/nightly/apps_nightly.json", symbol: "moon.stars"),
            SuggestedSource(name: "StikDebug", about: String(localized: "Turns on JIT for apps that need it, such as emulators."), address: "https://stikdebug.xyz/index.json", symbol: "bolt"),
        ]),
        Group(name: String(localized: "Tools"), sources: [
            SuggestedSource(name: "UTM", about: String(localized: "Runs Windows, Linux and other systems in a virtual machine."), address: "https://alt.getutm.app", symbol: "desktopcomputer"),
            SuggestedSource(name: "iSH", about: String(localized: "A Linux command line on your iPhone."), address: "https://ish.app/altstore.json", symbol: "terminal"),
            SuggestedSource(name: "Aidoku", about: String(localized: "A free, open source manga reader."), address: "https://raw.githubusercontent.com/Aidoku/Aidoku/altstore/apps.json", symbol: "book"),
        ]),
        Group(name: String(localized: "Emulators and Games"), sources: [
            SuggestedSource(name: "DolphiniOS", about: String(localized: "Plays GameCube and Wii games."), address: "https://altstore.oatmealdome.me", symbol: "gamecontroller"),
            SuggestedSource(name: "Provenance", about: String(localized: "Plays games from many older consoles."), address: "https://provenance-emu.com/apps.json", symbol: "gamecontroller"),
            SuggestedSource(name: "RetroArch", about: String(localized: "One app for dozens of emulators."), address: "https://buildbot.libretro.com/stable/altstore.json", symbol: "arcade.stick.console"),
            SuggestedSource(name: "Geode", about: String(localized: "Mods for Geometry Dash. You need the game itself."), address: "https://ios-repo.geode-sdk.org/altsource/main.json", symbol: "puzzlepiece.extension"),
        ]),
        Group(name: String(localized: "Modified Apps"), note: String(localized: "Changed versions of well-known apps, by independent developers. They can break the original app’s terms, so think about which account you sign in with."), sources: [
            SuggestedSource(name: "Apollo", about: String(localized: "The Reddit app, kept working by its community."), address: "https://raw.githubusercontent.com/Balackburn/Apollo/refs/heads/main/apps.json", symbol: "bubble.left.and.bubble.right"),
            SuggestedSource(name: "YTKACE", about: String(localized: "YouTube with extra features, from its GitHub releases."), address: "https://github.com/itzzace/ytkace", symbol: "play.rectangle"),
            SuggestedSource(name: "RyukGram", about: String(localized: "Instagram with extra features, by the maker of RyukSign."), address: "https://source.ryuksign.com", symbol: "camera"),
        ]),
        Group(name: String(localized: "Other Signers"), sources: [
            SuggestedSource(name: "Feather", about: String(localized: "The signer whose design inspired Pinion."), address: "https://raw.githubusercontent.com/claration/Feather/refs/heads/main/app-repo.json", symbol: "signature"),
            SuggestedSource(name: "RyukSign", about: String(localized: "A signer based on Feather, with more options."), address: "https://raw.githubusercontent.com/faroukbmiled/RyukSign/refs/heads/main/app-repo.json", symbol: "signature"),
            SuggestedSource(name: "Risha", about: String(localized: "A signer that can also install on Apple TV."), address: "https://raw.githubusercontent.com/aRamadi/risha/refs/heads/main/source.json", symbol: "signature"),
        ]),
    ]
}
