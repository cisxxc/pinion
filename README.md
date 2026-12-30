# Pinion

Signs and installs iOS apps on the phone itself, with your own developer certificate. For iOS 27 and later.

It keeps a library of your apps, checks for problems before signing, and can hold several certificates. It also follows sources, and tells you when an app has an update. Mods come next.

## Try it

You need a Mac with Xcode 27, an iPhone on iOS 27 with Developer Mode on, and a `.p12` certificate with its `.mobileprovision`.

1. Open `App/Pinion.xcodeproj`, choose your team under **Signing & Capabilities**, and run it on your iPhone. Or download `Pinion.ipa` from the newest run under **Actions › Check**, and sign it with a signer you already have. It's unsigned, as GitHub doesn't have your certificate.
2. In Pinion, tap **Add your certificate**, choose the `.p12` and the profile, and type the password.
3. Tap **Allow local installs**, then **Download Certificate**, and allow it in Safari. In Settings, install it under **Profile Downloaded**, then switch it on under **General › About › Certificate Trust Settings**.
4. Tap **+**, choose an `.ipa` that isn't encrypted, and tap **Sign and Install**.

Files can also be sent to Pinion from the Files app: hold one, tap **Share**, and choose Pinion.

If iOS asks to install but the app never arrives, turn on **Compatible Installs** in Settings and try again.

To test the signer without the install step, sign on the Mac:

```bash
swift run -c release pinion sign --ipa App.ipa --p12 cert.p12 --profile cert.mobileprovision --out Signed.ipa
unzip -q Signed.ipa -d Signed
xcrun devicectl device install app --device "<your iPhone's name>" Signed/Payload/*.app
```

## Sources and updates

Under **Sources**, add the address of any AltStore-style source, or of a GitHub repository that has an IPA in its releases. Apps downloaded from there are followed: when there's a newer version, Pinion lists it in the library and sends one notification. Updating keeps the name, bundle ID, certificate and other options you chose.

An app you imported from a file isn't followed until you pick a source for it under **Updates** in its signing sheet, because different variants of an app often share a bundle ID.

iOS decides when Pinion can check in the background, and doesn't let it at all after you swipe it away in the app switcher.

## How it's laid out

| Folder | What it does |
| --- | --- |
| `Sources/PinionArchive` | Unpacks IPAs and hashes files on the way, and serves an app as an IPA without writing one |
| `Sources/PinionSigner` | Reads binaries, certificates and profiles, and writes signatures |
| `Sources/PinionInstall` | The local certificate and the server that hands apps to iOS |
| `Sources/PinionSources` | Reads sources and GitHub releases, compares versions and finds updates |
| `Sources/pinion` | A command line tool, for testing on a Mac |
| `App` | The iPhone app |
| `design` | The script that draws the app icons |

The only dependency is Apple's [swift-asn1](https://github.com/apple/swift-asn1). On Linux, the tests also use [swift-crypto](https://github.com/apple/swift-crypto).

## Checks

```bash
swift test
KEEP=/tmp/pinion scripts/check-signature.sh   # signs an app and has Apple's codesign check it
scripts/check-app.sh /tmp/pinion              # runs the app in a simulator, against a source of its own
```

GitHub runs all three and builds an unsigned `Pinion.ipa` when code reaches `main`, or from **Actions › Check › Run workflow**. A run takes about 6 minutes of Mac time from your monthly allowance.

It can use your own Mac instead, for free, by choosing `my-mac` there. That needs GitHub's runner app: open **Settings › Actions › Runners › New self-hosted runner**, choose **macOS** and **ARM64**, and run the commands it shows. Keep the repository private while it's connected, as a runner does whatever the repository's workflows say.

## Limits for now

- RSA certificates only, which is what Apple issues for iPhone apps
- Apps under 4 GB
- The local certificate is made on the phone, only works for `localhost`, and its key stays in the keychain

## Licence

[GPL-3.0](LICENSE). The approach was learnt from [Feather](https://github.com/khcrysalis/Feather), [Risha](https://github.com/aRamadi/risha), [RyukSign](https://github.com/faroukbmiled/RyukSign) and [Zsign](https://github.com/zhlynn/zsign).
