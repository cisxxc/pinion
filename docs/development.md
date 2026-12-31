# Working on Pinion

You need a Mac with Xcode 27. Open `App/Pinion.xcodeproj`, choose your team under **Signing & Capabilities**, and run it on your iPhone. A free Apple account is enough for that, though iOS then only keeps the app going for 7 days.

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
| `App` | The iPhone app, its two extensions, and the file picker fix it adds to other apps. `PinionLive` draws the widget and Live Activity, and `PinionShare` is in the share sheet |
| `design` | The script that draws the app icons |

It depends on Apple's [swift-asn1](https://github.com/apple/swift-asn1), and has copies of ElleKit and of the decoder from [zstd](https://github.com/facebook/zstd). On Linux, the tests also use [swift-crypto](https://github.com/apple/swift-crypto).

## Checks

```bash
swift test
KEEP=/tmp/pinion scripts/check-signature.sh   # signs an app and has Apple's codesign check it
scripts/check-app.sh /tmp/pinion              # runs the app in a simulator: mods, updates, and a full backup and restore
```

GitHub only runs the first of these, and only publishes if it passes. Run the other two on your Mac before a release.

## Releasing

Change `MARKETING_VERSION` for all three targets, push to `main`, and run **Actions › Publish** with a few words about what's new. It runs the tests, builds an unsigned `Pinion.ipa`, releases it, and adds it to `source.json`, which is Pinion's own source.

Its log also lists text in the app that has no translation, under *pieces of text*. Translations are in `App/Shared/Localizable.xcstrings`. Text with a number of days in it needs its plural forms there too, as languages have between one and six of them.

## How some of it works

- **Signing:** all in Swift. Files are hashed while they're unpacked, and never twice. The signed app is handed over straight from its folder, without packing an IPA first.
- **Installing:** iOS fetches the app from a small server inside Pinion. It only trusts servers with a certificate, so Pinion makes one on the phone. It only works for `localhost`, and its key stays in the keychain.
- **GitHub projects:** releases don't have icons, so Pinion reads the one inside the newest IPA. It asks for the file list at the end, `Info.plist` and the icon, and nothing else. That and the project's description are kept for two weeks. Release notes are turned from Markdown into plain text in `ReleaseNotes.swift`.
- **Share sheet:** `App/PinionShare` takes a link, leaves it in the keychain, and opens `pinion://share?text=…`. If iOS doesn't let it, Pinion finds the link the next time it's opened. Files don't need it, as iOS offers to open those in Pinion by itself.
- **Comparing versions:** `RemoteApp` reads the list of files, `Info.plist` and the extensions of an IPA that's still on a server. It can't see permissions, which are in the executable, so those are compared after downloading.
- **Source health:** a source has to fail for two days before it's mentioned, and nothing counts while there's no connection. Moves are only suggested when the server says they're permanent, or when a project on GitHub has another name now.
- **Source library:** the suggestions are in `App/Pinion/Model/SourceLibrary.swift`. A source belongs there if it's run by the people who make its apps, has files that can be signed (not AltStore PAL packages), and doesn't unlock what an app charges for.
- **Mods:** everything a mod uses is pointed at the app's own `Frameworks` folder. Mods that change methods get [ElleKit](https://github.com/tealbathingsuit/ellekit), which `scripts/build-ellekit.sh` builds from its source.
- **Widget:** the app leaves what it shows in the keychain. An extension that Pinion signs can read its app's, whatever the profile allows, unlike an app group.
- **Backups:** AES-GCM, with a key made from the password by 600,000 rounds of PBKDF2.

## Things to keep to

- Rows in lists use `AdaptiveRow` and `oneLine()`, so that they still work with the biggest text sizes.
- Icons of library apps come from `IconCache`. Reading them from disk while a list scrolls makes it stutter.
- Anything that can't be undone asks first, or needs more than one swipe.

## Limits for now

- RSA certificates only, which is what Apple issues for iPhone apps
- Apps under 4 GB
