<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/icon-dark.png">
  <img src="docs/icon-light.png" width="128" alt="Pinion's icon: three white feathers on lavender">
</picture>

# Pinion

**Sign and install apps on your iPhone, with your own certificate.**<br>
No computer. No ads. Nothing to buy.

[![Version](https://img.shields.io/github/v/release/cisxxc/pinion?color=9169CC&label=version)](https://github.com/cisxxc/pinion/releases/latest)
![iOS 27 or later](https://img.shields.io/badge/iOS-27%2B-9169CC)
[![GPL-3.0](https://img.shields.io/badge/licence-GPL--3.0-9169CC)](LICENSE)

[**Download**](https://github.com/cisxxc/pinion/releases/latest) · [**Get going**](#get-going) · [**How fast is it?**](#how-fast-is-it) · [**Source**](#follow-pinion)

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screens-dark.png">
  <img src="docs/screens-light.png" width="860" alt="Four screens: the library, signing an app, a source and mods">
</picture>

<br><br>

## Get going

**Add your certificate once. After that, it's one button.**

<img src="docs/onboarding.gif" width="280" alt="Adding a certificate and its profile, then an app, which is ready to sign">

**1 · Bring a certificate**<br>
Any Apple developer certificate works: a `.p12` file and its `.mobileprovision`.

**2 · Sign Pinion itself, this one time**<br>
Download [`Pinion.ipa`](https://github.com/cisxxc/pinion/releases/latest) and use whichever signer you have now. From then on, Pinion updates itself.

**3 · Follow the two steps on its first screen**<br>
Add your certificate, then allow local installs, so that iOS accepts apps from Pinion.

**4 · Tap + and pick an app**<br>
Then tap **Sign and Install**. That's all there is to it.

<br>

## Updates find you

**A new version comes out. You get one notification. Tap it, then tap Update.**

Follow any AltStore-style source, or a **GitHub project** straight from its releases.<br>
Each update keeps the name, icon, certificate, options and mods you chose. **Update All** installs them one after the other.

<sub>iOS decides when Pinion can check in the background, and stops if you swipe it away in the app switcher.</sub>

<br>

## How fast is it?

**A 56 MB app is signed and handed to iOS in 0.8 seconds.**

| App | IPA | Unpack and sign | Hand to iOS | Together |
| :-: | :-: | :-: | :-: | :-: |
| [Feather 2.10.1](https://github.com/khcrysalis/Feather) | 13 MB | 0.20 s | 0.19 s | **0.39 s** |
| [Risha 3.8.0](https://github.com/aRamadi/risha) | 18 MB | 0.25 s | 0.18 s | **0.44 s** |
| [RyukSign 4.8.0](https://github.com/faroukbmiled/RyukSign) | 56 MB | 0.43 s | 0.36 s | **0.79 s** |

<sub>Medians of 14 runs with real apps, in a release build in the iPhone simulator on GitHub's M1 Macs.<br>
Downloading the app, and the time iOS takes to install what it's given, come on top. Your iPhone's own times are under **Settings › Last Install**.</sub>

<br>

## Make it yours

<img src="docs/appearance.gif" width="280" alt="Changing the accent colour, then switching to dark mode">

Pick any accent colour, light or dark mode, and one of three icons.

<br>

## And the rest

| | |
| :-: | :-: |
| **New certificate?** | Sign everything you've installed again, in one go |
| **Second thoughts** | Go back to the version before an update |
| **Your own icons** | Give any app a different name and icon |
| **Two accounts?** | Duplicate an app, and both copies get its updates |
| **Your defaults** | Choose the options that new apps start with |
| **More options** | Liquid Glass on or off, dark mode, Files, 120 Hz, Game Mode and more, where the app can use them |
| **Look inside** | See an app's mods, extensions and permissions, and leave out what you don't want |
| **What's changed** | Pinion stops an update that can ask for something new, until you've seen it |
| **Ready and waiting** | Updates download ahead on Wi-Fi, so you only tap Install |
| **PPQ protection** | New apps get a bundle ID Apple doesn't know, if your profile lets Apple look |
| **Live Activities** | Downloads and installs on the Lock Screen and in the Dynamic Island |
| **Shortcuts** | Check for updates, or update everything |
| **Mods** | Add `.dylib`, `.deb` or `.zip` files, and choose the apps they go into. They can update themselves from GitHub |
| **Widget** | How long your certificate lasts and what there is to update, on the Home or Lock Screen |
| **Presets** | Your own sets of options, for games or modded apps for example |
| **Several profiles** | Each app and extension gets the one that fits it best |
| **Export** | Save a signed IPA to install in another way |
| **Face ID** | Keeps certificates and backups to yourself |
| **Nine languages** | English, العربية, Deutsch, Español, Français, 日本語, Português, Русский and 简体中文 |
| **Checks first** | Finds encrypted apps, expired certificates and lost permissions before signing |
| **Several certificates** | Each with the days it has left, and a reminder before it ends |
| **Backups** | Everything in one encrypted file, or just your settings to share |
| **File picker fix** | Lets apps open your files, even with a profile made for another app |
| **Private** | No accounts, no tracking. Certificates never leave your phone |

<sub>A mod can see everything its app can, passwords included. Only add ones you trust, and only sign apps you're allowed to.</sub>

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
Open it in the library, turn on **Remove Extensions**, and try again. That leaves out Live Activities, which some profiles don't allow.

**iOS asks to install, but the app never appears**<br>
Turn on **Compatible Installs** in Settings, and try again.

**The app installs, but won't open**<br>
With a development certificate, turn on **Developer Mode** under Settings › Privacy & Security.

**Anything else**<br>
[Open an issue](https://github.com/cisxxc/pinion/issues) with the log from **Settings › Last Install**. It has no passwords or keys in it.

<br>

## Made by

<a href="https://github.com/cisxxc"><img src="https://github.com/cisxxc.png?size=144" width="72" alt=""></a>

**[cisxxc](https://github.com/cisxxc)**

Pinion is written in Swift and SwiftUI. [Here's how it works](docs/development.md), and how to build it.

It learnt from [Feather](https://github.com/khcrysalis/Feather), [RyukSign](https://github.com/faroukbmiled/RyukSign), [Risha](https://github.com/aRamadi/risha) and [Zsign](https://github.com/zhlynn/zsign),<br>
and uses [ElleKit](https://github.com/tealbathingsuit/ellekit), [swift-asn1](https://github.com/apple/swift-asn1) and [Zstandard](https://github.com/facebook/zstd).

[GPL-3.0](LICENSE)

</div>
