# Working on Pinion

You need a Mac with Xcode 27. Run `scripts/get-core.sh` once, which gets the part that's written in Rust. Open `App/Pinion.xcodeproj`, choose your team under **Signing & Capabilities**, and run it on your iPhone. A free Apple account is enough for that, though iOS then only keeps the app going for 7 days.

To sign on the Mac instead, without the app:

```bash
swift run -c release pinion sign --ipa App.ipa --p12 cert.p12 --profile cert.mobileprovision --out Signed.ipa
unzip -q Signed.ipa -d Signed
xcrun devicectl device install app --device "<your iPhone's name>" Signed/Payload/*.app
```

## How it's laid out

| Folder | What it does |
| --- | --- |
| `Sources/PinionArchive` | Unpacks IPAs and hashes files on the way, and serves an app as an IPA without writing one |
| `Sources/PinionSigner` | Reads binaries, certificates and profiles, and writes signatures |
| `Sources/PinionInstall` | The local certificate and the server that hands apps to iOS |
| `Sources/PinionSources` | Reads sources and GitHub releases, compares versions and finds updates |
| `Sources/PinionBackup` | Encrypts backups with a password |
| `Sources/pinion` | A command line tool, for testing on a Mac |
| `Core` | Rust, for what free accounts need: signing in to Apple, pairing, and installing the way a Mac does |
| `App` | The iPhone app, its two extensions, and the file picker fix it adds to other apps. `PinionLive` draws the widget and Live Activity, and `PinionShare` is in the share sheet |
| `design` | The script that draws the app icons |

It depends on Apple's [swift-asn1](https://github.com/apple/swift-asn1), and has copies of ElleKit and of the decoder from [zstd](https://github.com/facebook/zstd). On Linux, the tests also use [swift-crypto](https://github.com/apple/swift-crypto).

## Checks

```bash
swift test
KEEP=/tmp/pinion scripts/check-signature.sh   # signs an app and has Apple's codesign check it
scripts/check-app.sh /tmp/pinion              # runs the app in a simulator: mods, updates, and a full backup and restore
```

GitHub runs the first of these for every push that changes Pinion, and only publishes if it passes. **Actions › Check** runs the other two, opens the app in a simulator, and goes from stable to this version and back, without releasing anything. Every beta has to pass it. It builds the app once for all of that, and keeps the stable version's build for the next time. If a job is cancelled after 15 minutes, GitHub had no Mac free: run the failed jobs again.

## Releasing

Change `MARKETING_VERSION` for all three targets, push, and run **Actions › Publish** with a few words about what's new. It runs the tests, builds an unsigned `Pinion.ipa`, releases it, and adds it to `source.json`, which is Pinion's own source.

There are two branches, and where **Publish** is run from decides who gets the result:

| Branch | Becomes | Source |
| :-- | :-- | :-- |
| `beta` | A pre-release, such as 0.20.0 beta 1 | `beta.json` |
| `stable` | A stable version | `source.json` and `beta.json` |

New work goes to `beta`, with the next version in `MARKETING_VERSION`. Every run there makes the next beta of it. When it's good, **Actions › Promote** brings `beta` into `stable`, and **Publish** from `stable` releases it to everyone. A fix that can't wait goes to `stable` with a version in between, and then into `beta` as well, where `MARKETING_VERSION` stays the higher one. Both sources are only ever changed on `stable`, so leave them alone on `beta`.

**Going back.** A beta's version is always higher than the stable one's, and a fix for `stable` stays below the beta's, or Pinion wouldn't offer the way back. **Publish** refuses anything else. After a stable version it brings `stable` into `beta`, and raises the version there if it was the same.

**What's saved.** The stable version reads what a beta has saved, so only ever add fields, and make them optional. Never rename one, take one away or change what kind it is. Set new ones in `writeSaved` in `SelfCheck.swift` too: **Check** saves one of everything with this version, and opens that with the stable one. If a list can't be read after all, Pinion keeps the file, and goes back to the copy it made when the version changed (`SavedLists.swift`).

**A bad version.** Run **Actions › Withdraw** from `stable` with its tag, such as `v0.22.0`. It's taken off both sources, so nobody else is offered it, but whoever has it keeps it. Then publish a fix with a higher version.

All betas of a version have the same number in the app as the final one, as iOS only takes numbers there. The build number tells them apart, and is the number of the **Publish** run.

Its log also lists text in the app that has no translation, under *pieces of text*. Translations are in `App/Shared/Localizable.xcstrings`. Text with a number of days in it needs its plural forms there too, as languages have between one and six of them.

When something in `Core` changes, run **Actions › Core** with the next number, and put that and the two checksums from its log into `scripts/get-core.sh`. It's built separately because that takes minutes, and publishing shouldn't. Keep the release that it makes: every build gets the core from there.

## How some of it works

- **Signing:** all in Swift. Files are hashed while they're unpacked, and never twice. The signed app is handed over straight from its folder, without packing an IPA first.
- **Installing:** iOS fetches the app from a small server inside Pinion. It only trusts servers with a certificate, so Pinion makes one on the phone. It only works for `localhost`, and its key stays in the keychain.
- **Apple Accounts:** `Core/src/account.rs` signs in with [isideload](https://github.com/nab138/isideload), and gets a certificate, app IDs and profiles. The signing itself stays in Swift. Bundle IDs get the team's ID at the end, as Apple only gives an account ones that nobody else has. Extensions are signed with their app's ID and profile, so that an app takes one of the ten a week. With **One App ID for Each App** off, they get IDs of their own while there are any left.
- **Installing with a free account:** iOS doesn't take those apps from a server, so `Core/src/device.rs` does what a Mac does, with [idevice](https://github.com/jkcoxson/idevice). From iOS 27 an iPhone can start pairing by itself, and Pinion plays the Mac that it pairs with. It plays silence while that goes on, or iOS would stop it as soon as Settings is opened.
- **Renewing:** an app opens for as long as there's a profile for it on the iPhone, not just the one inside it. So another week only takes a new profile, through `misagent`. It has to be for the certificate that the app was signed with and allow at least as much as the old one, and otherwise the app is installed again.
- **Keeping data:** `Core/src/data.rs` copies `Documents` and `Library` out through `house_arrest`, which iOS allows for apps that were signed for development. It's put back right after the next install, before anyone can open the app. Moving an app to another certificate is the same thing with another bundle ID or team. When iOS does the installing, `Moving.swift` looks at what's installed until the app is there.
- **LiveContainer:** gets a copy of the IPA in its own `Documents/Pinion`, and a `livecontainer://install` link to it. Without the connection it gets the address that the app was downloaded from.
- **Reaching the iPhone:** iOS turns away connections from an app to its own iPhone. `Core/src/loopback.rs` is a WireGuard peer on `127.0.0.1:51821`, which sends every packet for `10.7.0.1` straight back with its addresses swapped, so that it seems to come from elsewhere. iOS takes sockets away from apps that it puts to sleep, so it opens a new one with the same keys when that happens.
- **GitHub projects:** releases don't have icons, so Pinion reads the one inside the newest IPA. It asks for the file list at the end, `Info.plist` and the icon, and nothing else. That and the project's description are kept for two weeks. Release notes are turned from Markdown into plain text in `ReleaseNotes.swift`.
- **Share sheet:** `App/PinionShare` takes a link, leaves it in the keychain, and opens `pinion://share?text=…`. If iOS doesn't let it, Pinion finds the link the next time it's opened. Files don't need it, as iOS offers to open those in Pinion by itself.
- **Comparing versions:** `RemoteApp` reads the list of files, `Info.plist` and the extensions of an IPA that's still on a server. It can't see permissions, which are in the executable, so those are compared after downloading.
- **Source health:** a source has to fail for two days before it's mentioned, and nothing counts while there's no connection. Moves are only suggested when the server says they're permanent, or when a project on GitHub has another name now.
- **Source library:** the suggestions are in `App/Pinion/Model/SourceLibrary.swift`. A source belongs there if it's run by the people who make its apps, has files that can be signed (not AltStore PAL packages), and doesn't unlock what an app charges for.
- **Mods:** everything a mod uses is pointed at the app's own `Frameworks` folder. Mods that change methods get [ElleKit](https://github.com/tealbathingsuit/ellekit), which `scripts/build-ellekit.sh` builds from its source on a Mac.
- **Widget:** the app leaves what it shows in the keychain. An extension that Pinion signs can read its app's, whatever the profile allows, unlike an app group.
- **Backups:** AES-GCM, with a key made from the password by 600,000 rounds of PBKDF2.

## Things to keep to

- Rows in lists use `AdaptiveRow` and `oneLine()`, so that they still work with the biggest text sizes.
- Icons of library apps come from `IconCache`. Reading them from disk while a list scrolls makes it stutter.
- Secrets go through `Keychain`, which keeps them in the group named after Pinion's own identifier. The default group depends on who signed the app, so an update by another tool would lose them.
- Anything that can't be undone asks first, or needs more than one swipe.

## Limits for now

- Free accounts can't be tested on GitHub or in a simulator, as they need a real iPhone and a real account
- RSA certificates only, which is what Apple issues for iPhone apps
- Apps under 4 GB

## Thanks

Pinion learnt from [Feather](https://github.com/claration/Feather), [RyukSign](https://github.com/faroukbmiled/RyukSign), [Risha](https://github.com/aRamadi/risha) and [Zsign](https://github.com/zhlynn/zsign).
