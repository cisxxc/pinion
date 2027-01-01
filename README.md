<p align="center"><img src="docs/hero.webp" alt="Pinion: the apps you want, on the iPhone you own. Three screens show a source, the library and mods."></p>

<h3 align="center">Sign, install and update apps, right on your iPhone.</h3>

<p align="center">
Bring your own certificate, or sign in with a free Apple Account.<br>
No ads. No tracking. Nothing to buy, ever.
</p>

<p align="center">
<a href="https://github.com/cisxxc/pinion/releases/latest"><img src="https://img.shields.io/github/v/release/cisxxc/pinion?style=for-the-badge&color=9169CC&labelColor=1C1922&label=Download" alt="Download the latest version"></a>
<a href="https://cisxxc.github.io/pinion/"><img src="https://img.shields.io/badge/Website-Guides-9169CC?style=for-the-badge&labelColor=1C1922" alt="Website, with guides"></a>
<img src="https://img.shields.io/badge/iOS-27%2B-9169CC?style=for-the-badge&labelColor=1C1922" alt="For iOS 27 or later">
<a href="LICENSE"><img src="https://img.shields.io/badge/Open_source-GPL--3.0-9169CC?style=for-the-badge&labelColor=1C1922" alt="Open source, GPL-3.0"></a>
</p>

<p align="center">
<a href="#why-pinion">Why Pinion</a> · <a href="#get-started">Get started</a> · <a href="https://cisxxc.github.io/pinion/guides/">Guides</a> · <a href="#free-apple-accounts">Free accounts</a> · <a href="#everything-it-does">Everything it does</a> · <a href="#help">Help</a>
</p>

<br>

## Why Pinion?

**Most signing apps make you pick a side. Pinion doesn't.**

Most are built around either a certificate or a free Apple Account. Pinion is built for both, so if you start with a free account and get a certificate later, your library, sources and mods are already there.

It also looks after your apps once they're installed. It tells you about updates, keeps your mods in place, renews what's about to run out, and takes your data along when you change certificates.

| | Pinion | Others |
| :-- | :-: | :-: |
| Updates your mods from GitHub | ✅ | – |
| Brings data along to a new certificate | ✅ | – |
| Can back itself up every week, encrypted | ✅ | – |
| Adds mods to apps | ✅ | Most |
| Works with certificates and free Apple Accounts | ✅ | Some |
| Follows GitHub projects for updates | ✅ | Some |
| Tells you about updates while it's closed | ✅ | Some |
| Renews free apps by itself | ✅ | Some |
| Keeps an app's data when you make room | ✅ | Some |

<sub>Compared with four popular signing apps, from their code and documentation on 31 December 2026. A dash means that it wasn't found in any of them.</sub>

<br>

## Updates come to you

<img src="docs/updates.webp" alt="An update for an app called Reader, with what's new in it, next to a list of apps in a source">

Pinion downloads new versions on Wi-Fi and tells you when they're ready. You tap **Install**. The name, icon, options and mods you chose all stay.

- **From anywhere.** Use the built-in library of sources, any AltStore-style source, or a GitHub project.
- **No surprises.** If an update can suddenly ask for your camera, it waits until you've seen that.
- **A way back.** Don't like the new version? Go back to the one before.

<br>

## Mods that stay put

<img src="docs/mods.webp" alt="A mod called Night Reader that's used in the app Reader, with the app's name and bundle ID below">

Add a `.dylib`, `.deb` or `.zip` to an app once. It's there again after every update, and Pinion can get new versions of the mod from GitHub too.

Change the name and icon, turn on Liquid Glass or 120 Hz, leave out what you don't want, or install a second copy for another account.

<br>

## Always know what's running out

<img src="docs/expiry.webp" alt="Three installed apps with the days they have left: 21, 329 and 329">

See the days left on every app and certificate, in Pinion or on your Home Screen. You get a reminder in time, and Pinion can check with Apple whether a certificate has been revoked.

Got a new one? **Sign everything again in one go**, and take your apps' data with you.

<br>

## Private from the start

- **No Pinion account, no analytics, no ads.**
- **Certificates stay on your iPhone**, unless you put them in a backup or give one to LiveContainer yourself.
- **Your Apple password goes to Apple** and nowhere else, and isn't kept.
- **All of the code is here**, for anyone to read.

<br>

## Get started

<p align="center"><img src="docs/signing.gif" width="240" alt="An app in a source, then in the library, then ready to sign"></p>

**1. Install Pinion, this one time**<br>
Download [`Pinion.ipa`](https://github.com/cisxxc/pinion/releases/latest) and install it with the signer you have now, or from a computer with a tool such as [iloader](https://github.com/nab138/iloader). After that, Pinion updates itself.

**2. Choose how to sign**<br>
Add a `.p12` file with its `.mobileprovision`, then allow local installs. Or [use a free Apple Account](#free-apple-accounts).

**3. Tap + and pick an app**<br>
Choose an `.ipa` or `.tipa` file, or get one from a source.

**4. Tap Sign and Install**<br>
That's all there is to it.

**Want to see each step?** [The guides on the website](https://cisxxc.github.io/pinion/guides/) have pictures of where to tap.

<sub>Did you use another signer? Sign Pinion again with itself under <b>Settings › Certificates › Sign Apps Again</b>, so that its widget works.</sub>

### Add an app from GitHub

In **Sources**, tap **+** and choose **GitHub Project**. Search for a name such as `LiveContainer`, or paste a link, then tap **Get**. You'll hear about every new release.

<sub>It works for projects that put an <code>.ipa</code> or <code>.tipa</code> file in their releases. You can also share a project's page from Safari to Pinion.</sub>

<br>

## Free Apple Accounts

**Three apps at a time, for a week each. Pinion can renew them by itself.**

Open **Settings › Apple Account › Set It Up Step by Step**, and Pinion leads you through it. [The guide](https://cisxxc.github.io/pinion/guides/free-account.html) shows every step:

1. **Pair your iPhone with Pinion.** No computer or pairing file needed.
2. **Sign in.** Apple has no official way for apps to do this, so an account that isn't your main one is the safer choice.
3. **Add Pinion to the free WireGuard app.** This lets your iPhone talk to itself, and nothing else goes through it. It can turn on whenever you open Pinion.

> [!IMPORTANT]
> **You need to be on Wi-Fi** to pair, and to install, renew or remove apps with a free account. Mobile data doesn't work, even with WireGuard on. Pinion warns you before it starts.

**All three taken?** Remove one and keep its data. Pinion puts it back when you install the app again.

**Want more than three?** Send apps to LiveContainer from Pinion. It counts as one, however many are in it.

<details>
<summary><b>The small print</b></summary>

<br>

- Free accounts are the newest part of Pinion and still being tested. If something doesn't work, [say so](https://github.com/cisxxc/pinion/issues).
- iOS sets the limit of three apps, and Apple the one of ten new app IDs a week. Pinion shows how many of each you have left. Each app only takes one ID, as its extensions share it.
- Pinion counts as one of the three if you installed it with a free account too.
- Apps are renewed when Pinion is open and can reach your iPhone, or with the **Renew Apps** action in Shortcuts.
- Notifications sent over the internet, Siri and iCloud need a paid account.
- Keeping and moving data is still being tested too, so don't rely on it for anything you can't lose.
- Kept data is what's in the app's own folder. Sign-ins, and what it shares with its widgets, aren't in there.
- Pinion asks a server run by the makers of iloader how a Mac introduces itself to Apple. It gets neither your email address nor your password, and you can use another one.

</details>

<br>

## Everything it does

<table>
<tr>
<td align="center" valign="top" width="33%"><br><img src="docs/features/sign.svg" width="56" alt=""><br><br><b>Sign</b><br>Checks for problems before it starts, and says how to fix them.<br><br></td>
<td align="center" valign="top" width="33%"><br><img src="docs/features/updates.svg" width="56" alt=""><br><br><b>Update</b><br>One app, or all of them, one after the other.<br><br></td>
<td align="center" valign="top" width="33%"><br><img src="docs/features/mods.svg" width="56" alt=""><br><br><b>Mod</b><br>Add tweaks to any app, and go back if one breaks.<br><br></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><br><img src="docs/features/certificates.svg" width="56" alt=""><br><br><b>Keep track</b><br>As many certificates as you like, with reminders.<br><br></td>
<td align="center" valign="top" width="33%"><br><img src="docs/features/backups.svg" width="56" alt=""><br><br><b>Back up</b><br>Everything in one encrypted file.<br><br></td>
<td align="center" valign="top" width="33%"><br><img src="docs/features/glance.svg" width="56" alt=""><br><br><b>Glance</b><br>A Home Screen widget, and installs in the Dynamic Island.<br><br></td>
</tr>
</table>

<details>
<summary><b>See the full list</b></summary>

<br>

**Signing**
- Shows what's inside an app, and leaves out what you don't want
- Liquid Glass, dark mode, Files, 120 Hz, Game Mode and more
- Defaults and presets
- Duplicates for a second account
- PPQ protection, and removes the provisioning file if an app looks for it
- Exports signed IPAs, one or many at once

**Certificates**
- Several profiles for each
- File picker fix
- Face ID

**Library and sources**
- Sort, pin and group your apps
- Sign, update, export or delete several at once
- Shows new permissions and trackers before you download an update
- Finds sources that broke, moved or went quiet

**Around your iPhone**
- Share a link to Pinion from any app
- Shortcuts
- Storage and install history
- [Any accent colour](docs/appearance.png), light or dark mode, and three icons
- English, العربية, Deutsch, Español, Français, 日本語, Português, Русский and 简体中文

</details>

<sub>A mod can see everything its app can, passwords included. Only add ones you trust, and only sign apps you're allowed to. iOS asks you about installs with a certificate, and decides when Pinion can check for updates in the background.</sub>

<br>

## Help

The website has [guides for everything](https://cisxxc.github.io/pinion/guides/), and [what to do when something isn't working](https://cisxxc.github.io/pinion/help.html).

<details>
<summary><b>Something isn't working</b></summary>

<br>

**A free account says that this iPhone can't be reached**<br>
Connect to Wi-Fi, turn on Pinion in the WireGuard app, go back to Pinion, and tap **Try It** under Settings › VPN Connection. The steps to set WireGuard up again are there too. Restarting the iPhone helps if Developer Mode was only just turned on.

**Pinion won't install after an update**<br>
Open it in the library, turn on **Remove Extensions**, and try again. That leaves out the widget, Live Activities and sharing links to Pinion, which some profiles don't allow.

**The widget stays empty**<br>
Sign Pinion again with itself: **Settings › Certificates › Sign Apps Again**.

**A source stopped working**<br>
Tap the stethoscope on the Sources tab. Pinion says what's wrong, and can look for a new address.

**An app crashes since a mod was updated**<br>
Open the mod, tap **Go Back**, and install the app again.

**An app crashes after you changed its options**<br>
Open it in the library, undo what you changed under **More Options** or **Look Inside**, and install it again. Its data stays.

**iOS asks to install, but the app never appears**<br>
Turn on **Compatible Installs** under Settings › Installing, and try again.

**The app installs, but won't open**<br>
With a development certificate, turn on **Developer Mode** under Settings › Privacy & Security.

</details>

<details>
<summary><b>Get betas</b></summary>

<br>

Go to **Settings › Pinion** and choose **Beta** under **Versions to Get**. New things come there first, and more goes wrong in them, so export a backup before you update. You can go back to **Stable** in the same place.

[Here's what to try](docs/testing.md), and how to tell how it went.

To follow the betas in another app, use this address:

```
https://raw.githubusercontent.com/cisxxc/pinion/stable/beta.json
```

</details>

<details>
<summary><b>Follow Pinion in another app</b></summary>

<br>

Pinion checks for its own updates. Other apps that read AltStore sources can follow it with this address:

```
https://raw.githubusercontent.com/cisxxc/pinion/stable/source.json
```

</details>

<details>
<summary><b>Links that open Pinion</b></summary>

<br>

Put these on a website. Pinion shows what it is and where it's from before it gets anything.

| | |
| :-- | :-- |
| Add a source | `pinion://source?url=https://example.com/apps.json` |
| Get an app from a source | `pinion://install?source=https://example.com/apps.json&app=com.example.app` |
| Get an IPA | `pinion://install?url=https://example.com/App.ipa` |

`feather://` links work too, for sources, apps and certificates. If another app on your iPhone opens them too, iOS decides which one does.

</details>

**Still stuck?** Go to **Settings › Help › Report a Problem** and tap **Copy and Open GitHub**. Email addresses, names, passwords, keys and device numbers are left out. It does name your apps, so have a look before you post it.

**Speak another language?** The translations haven't been checked by native speakers yet. If something reads oddly, [say so](https://github.com/cisxxc/pinion/issues), or change it in [`Localizable.xcstrings`](App/Shared/Localizable.xcstrings).

<br>

---

<p align="center">
<a href="https://github.com/cisxxc"><img src="https://github.com/cisxxc.png?size=144" width="64" alt=""></a><br>
Made by <a href="https://github.com/cisxxc"><b>cisxxc</b></a> in Swift and SwiftUI, with a little Rust. <a href="docs/development.md">Here's how it works</a>.
</p>

<p align="center"><sub>
It uses <a href="https://github.com/nab138/isideload">isideload</a>, <a href="https://github.com/jkcoxson/idevice">idevice</a>, <a href="https://github.com/cloudflare/boringtun">boringtun</a>, <a href="https://github.com/tealbathingsuit/ellekit">ElleKit</a>, <a href="https://github.com/apple/swift-asn1">swift-asn1</a> and <a href="https://github.com/facebook/zstd">Zstandard</a>. <a href="docs/development.md#thanks">Thanks to everyone it learnt from</a>.<br>
<a href="LICENSE">GPL-3.0</a>
</sub></p>
