# Pinion

Signs and installs iOS apps on the phone itself, with your own developer certificate. For iOS 27 and later.

**Phase 0 is done**: a signer written in Swift makes apps that iOS installs and opens. The app is one plain screen for now. Updates, mods and the real design come later.

## Try it

You need a Mac with Xcode 27, an iPhone on iOS 27 with Developer Mode on, and a `.p12` certificate with its `.mobileprovision`.

1. Open `App/Pinion.xcodeproj`, choose your team under **Signing & Capabilities**, and run it on your iPhone. Or sign the unsigned `Pinion.ipa` with a signer you already have.
2. In Pinion, choose the `.p12`, the profile and type the password.
3. Tap **Download local certificate** and allow it in Safari. In Settings, install it under **Profile Downloaded**, then switch it on under **General › About › Certificate Trust Settings**.
4. Choose an `.ipa` that isn't encrypted, and tap **Sign and install**.

If iOS asks to install but the app never arrives, turn on **Compatible install** and try again.

To test the signer without the install step, sign on the Mac:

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
| `Sources/pinion` | A command line tool, for testing on a Mac |
| `App` | The iPhone app |

The only dependency is Apple's [swift-asn1](https://github.com/apple/swift-asn1). On Linux, the tests also use [swift-crypto](https://github.com/apple/swift-crypto).

## Checks

```bash
swift test
KEEP=/tmp/pinion scripts/check-signature.sh   # signs an app and has Apple's codesign check it
scripts/check-app.sh /tmp/pinion              # runs the app in a simulator
```

Every push runs all three on your own Mac, and builds an unsigned `Pinion.ipa`. That needs GitHub's runner app, set up once:

1. On GitHub, open **Settings › Actions › Runners › New self-hosted runner** and choose **macOS**, **ARM64**.
2. Run the commands it shows in Terminal, and accept the defaults.
3. Start it with `./run.sh` whenever you want checks to run. They wait until it's on.

Keep the repository private while it's connected, as a runner does whatever the repository's workflows say. Without it, use **Actions › Check › Run workflow** and choose `github`, which takes about 6 minutes from your monthly allowance.

## Limits for now

- RSA certificates only, which is what Apple issues for iPhone apps
- Apps under 4 GB
- The local certificate is made on the phone, only works for `localhost`, and its key stays in the keychain

## Licence

[GPL-3.0](LICENSE). The approach was learnt from [Feather](https://github.com/khcrysalis/Feather), [Risha](https://github.com/aRamadi/risha), [RyukSign](https://github.com/faroukbmiled/RyukSign) and [Zsign](https://github.com/zhlynn/zsign).
