<div align="center">

<img src="docs/icon.png" width="128" alt="Pinion's icon: three lavender feathers on a dark background">

# Pinion

**Sign and install apps on your iPhone, with your own certificate or a free Apple Account.**<br>
No computer. No ads. Nothing to buy.

[![Version](https://img.shields.io/github/v/release/cisxxc/pinion?color=9169CC&label=version)](https://github.com/cisxxc/pinion/releases/latest)
![iOS 27 or later](https://img.shields.io/badge/iOS-27%2B-9169CC)
[![GPL-3.0](https://img.shields.io/badge/licence-GPL--3.0-9169CC)](LICENSE)

[**Download**](https://github.com/cisxxc/pinion/releases/latest) · [**Get going**](#get-going) · [**Free accounts**](#no-certificate-use-a-free-apple-account) · [**What it does**](#what-it-does) · [**Apps from GitHub**](#add-an-app-from-github) · [**How fast is it?**](#how-fast-is-it) · [**Source**](#follow-pinion)

<br>

<img src="docs/screens.png" width="860" alt="Four screens in dark mode: the library, signing an app, a source and mods">

<br><br>

## Get going

**Add your certificate once. After that, it's one button.**

<img src="docs/signing.gif" width="280" alt="An app in a source, then in the library, then ready to sign">

**1 · Bring a certificate**<br>
Any Apple developer certificate works: a `.p12` file and its `.mobileprovision`. Pinion doesn't come with one, and works best with one from a paid account.<br>
Don't have one? [Use a free Apple Account](#no-certificate-use-a-free-apple-account).

**2 · Sign Pinion itself, this one time**<br>
Download [`Pinion.ipa`](https://github.com/cisxxc/pinion/releases/latest) and use whichever signer you have now. From then on, Pinion updates itself.<br>
Once it's running, sign it again with itself under **Settings › Certificates › Sign Apps Again**, so that its widget works.

**3 · Follow the two steps on its first screen**<br>
Add your certificate, then allow local installs, so that iOS accepts apps from Pinion.

**4 · Tap + and pick an app**<br>
Any `.ipa` or `.tipa` file works. Then tap **Sign and Install**. That's all there is to it.

<br>

## No certificate? Use a free Apple Account

**Three apps at a time. Each lasts a week, and Pinion can renew them by itself.**

This is new and still being tested, so [say so](https://github.com/cisxxc/pinion/issues) if something doesn't work. **Set It Up Step by Step**, under **Settings › Apple Account**, leads you through it:

**1 · Pair your iPhone with Pinion**<br>
Turn on **Developer Mode**, tap **Pair This iPhone** in Pinion, then choose Pinion at the bottom of Settings › Privacy & Security › Developer Mode. The code comes in a notification.

**2 · Sign in**<br>
Your password goes to Apple and nowhere else, and isn't kept. Apple has no official way for apps to do this, so an account that isn't your main one is the safer choice.

**3 · Add Pinion to WireGuard**<br>
The free WireGuard app lets your iPhone talk to itself, which iOS doesn't let apps do. It only has to be on while something installs, and nothing goes through it but that. **Turn It On by Itself** shows how to have your iPhone do it whenever you open Pinion.

**All three taken?** Under **In Use**, see which apps have them and how long they last, and remove one to make room. Pinion can **keep its data**, and puts it back when you install the app again.

**Every week?** Whenever Pinion is open and can reach your iPhone, apps with less than four days left get another week in a few seconds, without being installed again. The **Renew Apps** action in Shortcuts does it without opening Pinion.

**Want more than three?** **Settings › LiveContainer** gets it, lets it sign, and sends it as many apps as you pick. It counts as one, however many are in it.

**Changing certificates?** Apps from another account are new ones to iOS. Pinion can **bring their data along**, so they start where they left off.

<sub>iOS sets the limit of three, and Apple the one of ten new app IDs a week. Pinion shows how many of each you have left. Each app only takes one, as its widgets and other extensions share it. Pinion counts as one of the three if you installed it with a free account too. Notifications sent over the internet, Siri and iCloud need a paid account. Kept data is what's in the app's own folder: sign-ins and what it shares with its widgets aren't in there.<br>
Pinion asks a server run by the makers of iloader how a Mac introduces itself to Apple. It gets neither your address nor your password, and you can use another one.</sub>

<br>

## Updates find you

**A new version comes out. Pinion downloads it on Wi-Fi and tells you. All that's left is to tap Install.**

Pick from a small **library of sources**, with LiveContainer, emulators, tools and more, or follow any AltStore-style source or **GitHub project** of your own.<br>
Each update keeps the name, icon, certificate, options and mods you chose. **Update All** installs them one after the other.

If an update can suddenly ask for something new, such as your camera, it waits until you've seen that.<br>
And if you don't like it, **go back** to the version before.

<sub>iOS decides when Pinion can check in the background, and stops if you swipe it away in the app switcher. It asks you about every install, and no app can change that.</sub>

<br>

## What it does

<table>
<tr>
<td align="center" valign="top" width="33%"><br><img src="docs/features/sign.svg" width="56" alt=""><br><br><b>Sign</b><br>Pick an app, tap once. Change its name, icon and options if you like.<br><br></td>
<td align="center" valign="top" width="33%"><br><img src="docs/features/updates.svg" width="56" alt=""><br><br><b>Update</b><br>See what changes first, even before downloading. Everything you set stays.<br><br></td>
<td align="center" valign="top" width="33%"><br><img src="docs/features/mods.svg" width="56" alt=""><br><br><b>Mod</b><br>Add tweaks to any app. They stay through every update.<br><br></td>
</tr>
<tr>
<td align="center" valign="top" width="33%"><br><img src="docs/features/certificates.svg" width="56" alt=""><br><br><b>Keep track</b><br>See the days left on each certificate, and re-sign it all in one go.<br><br></td>
<td align="center" valign="top" width="33%"><br><img src="docs/features/backups.svg" width="56" alt=""><br><br><b>Back up</b><br>Everything in one encrypted file, every week if you want.<br><br></td>
<td align="center" valign="top" width="33%"><br><img src="docs/features/glance.svg" width="56" alt=""><br><br><b>Glance</b><br>Updates and days left on your Home Screen, installs in the Dynamic Island.<br><br></td>
</tr>
</table>

**Private.** No Pinion account and no tracking. Certificates only leave Pinion in a backup you make, or when you give one to LiveContainer yourself.

<details>
<summary><b>See everything it does</b></summary>

<br>

**Signing**<br>
Checks for problems before it starts · Shows what's inside an app, and leaves out what you don't want<br>
Liquid Glass, dark mode, Files, 120 Hz, Game Mode and more · Defaults and presets<br>
Duplicates for a second account · PPQ protection · Removes the provisioning file if an app looks for it<br>
Exports signed IPAs, one or many at once

**Certificates**<br>
As many as you like, with several profiles each · Reminders before they end · Checks with Apple whether they're revoked<br>
Signs everything again with a new one · File picker fix · Face ID

**Library and sources**<br>
Sort, pin and group your apps · Sign, update, export or delete several at once<br>
Shows new permissions and trackers before you download an update · Finds sources that broke, moved or went quiet

**Mods**<br>
`.dylib`, `.deb` and `.zip` files · Updates from GitHub · Go back to the version before

**Around your iPhone**<br>
Share a link to Pinion from any app · Widget and Live Activities · Shortcuts · Weekly encrypted backups · Storage and install history<br>
English, العربية, Deutsch, Español, Français, 日本語, Português, Русский and 简体中文

</details>

<sub>**Make it yours:** any accent colour, light or dark mode, and three icons. [Have a look](docs/appearance.png).<br>
A mod can see everything its app can, passwords included. Only add ones you trust, and only sign apps you're allowed to.</sub>

<br>

## Add an app from GitHub

**Plenty of apps are only on GitHub. Pinion follows them there, with no source needed.**

**1 · Open Sources and tap +**<br>
Then choose **GitHub Project**.

**2 · Search for it**<br>
Type a name, such as `LiveContainer`. If you know the project, type `owner/project` or paste its link, and tap ✓.

**3 · Tap the project**<br>
Its app is there with its icon, what it does and what's new. Tap **Get**, and you'll hear about every new release.

<sub>In Safari, you can also share a project's page straight to Pinion. It works for projects that put an `.ipa` or `.tipa` file in their releases. For test versions, turn on **Include Pre-releases** before you add it.</sub>

<br>

## How fast is it?

**A 56 MB app is signed and handed to iOS in 0.8 seconds.**

| App | IPA | Unpack and sign | Hand to iOS | Together |
| :-: | :-: | :-: | :-: | :-: |
| [Feather 2.10.1](https://github.com/claration/Feather) | 13 MB | 0.20 s | 0.19 s | **0.39 s** |
| [Risha 3.8.0](https://github.com/aRamadi/risha) | 18 MB | 0.25 s | 0.18 s | **0.44 s** |
| [RyukSign 4.8.0](https://github.com/faroukbmiled/RyukSign) | 56 MB | 0.43 s | 0.36 s | **0.79 s** |

<sub>Medians of 14 runs with real apps, in a release build in the iPhone simulator on GitHub's M1 Macs.<br>
Downloading the app, and the time iOS takes to install what it's given, come on top. Your iPhone's own times are under **Settings › Last Install**.</sub>

<br>

## Follow Pinion

Pinion checks for its own updates. Other apps that read AltStore sources can follow it with this address:

```
https://raw.githubusercontent.com/cisxxc/pinion/main/source.json
```

<br>

## Links that open Pinion

Put these on a website. Pinion shows what it is and where it's from before it gets anything.

| | |
| :-: | :-: |
| Add a source | `pinion://source?url=https://example.com/apps.json` |
| Get an app from a source | `pinion://install?source=https://example.com/apps.json&app=com.example.app` |
| Get an IPA | `pinion://install?url=https://example.com/App.ipa` |

`feather://` links work too, for sources, apps and certificates. If you also have Feather, iOS decides which of the two opens.

<br>

## If something's wrong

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
Turn on **Compatible Installs** in Settings, and try again.

**The app installs, but won't open**<br>
With a development certificate, turn on **Developer Mode** under Settings › Privacy & Security.

**A free account says that this iPhone can't be reached**<br>
Turn on Pinion in the WireGuard app, go back to Pinion, and tap **Try It** under Settings › Apple Account. Restarting the iPhone helps if Developer Mode was only just turned on.

**Anything else**<br>
Go to **Settings › Report a Problem** and tap **Copy and Open GitHub**. Email addresses, names, passwords, keys and device numbers are left out. It does name your apps, so have a look before you post it.

<br>

## Help translate

The translations haven't been checked by native speakers yet. If something reads oddly, [say so](https://github.com/cisxxc/pinion/issues), or change it in [`Localizable.xcstrings`](App/Shared/Localizable.xcstrings).

<br>

## Made by

<a href="https://github.com/cisxxc"><img src="https://github.com/cisxxc.png?size=144" width="72" alt=""></a>

**[cisxxc](https://github.com/cisxxc)**

Pinion is written in Swift and SwiftUI, with a little Rust. [Here's how it works](docs/development.md), and how to build it.

It learnt from [Feather](https://github.com/claration/Feather), [RyukSign](https://github.com/faroukbmiled/RyukSign), [Risha](https://github.com/aRamadi/risha) and [Zsign](https://github.com/zhlynn/zsign),<br>
and uses [isideload](https://github.com/nab138/isideload) and [idevice](https://github.com/jkcoxson/idevice) for free accounts, [boringtun](https://github.com/cloudflare/boringtun),<br>
[ElleKit](https://github.com/tealbathingsuit/ellekit), [swift-asn1](https://github.com/apple/swift-asn1) and [Zstandard](https://github.com/facebook/zstd).

[GPL-3.0](LICENSE)

</div>
