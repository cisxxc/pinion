title: Use a free Apple Account
about: No certificate needed. Pinion asks Apple for one, and leads you through the setup.
group: Getting started
words: apple id icloud wireguard vpn pairing developer mode sign in free
---
## You need
- An Apple Account. Apple has no official way for apps to sign in like this, so **one that isn't your main one is the safer choice**
- Wi-Fi. Mobile data doesn't work for this, even with the VPN on
- About ten minutes. Your iPhone restarts once

> Free accounts are the newest part of Pinion, and still being tested. Apple lets you have **three apps at a time, for a week each**. Pinion can renew them for you, and counts as one of the three if you installed it with a free account too.

## Set it up
In Pinion, go to **Settings › Apple Account** and tap **Set It Up Step by Step**. It shows you these steps one at a time, and **Continue** lights up once each one works.

1. Turn on Developer Mode
   Open the iPhone's own **Settings** app and go to **Privacy & Security › Developer Mode**. Turn it on and let your iPhone restart. Unlock it, tap **Turn On**, then open Pinion again and tap **I've Turned It On**.
   ![Step 1: Turn On Developer Mode](guide-0 78 61.6)
2. Pair your iPhone
   Tap **Pair This iPhone**. Pinion now waits, so go to **Developer Mode** in the Settings app again. At the bottom, tap **Pair with Pinion**.
   ![Step 2: Pair This iPhone](guide-1 78 43)
3. Type in the code
   Pinion sends a notification with a code. Type it in where the Settings app asks for it. If Pinion isn't in the list there, allow **Local Network** for it in the Settings app.
   ![The code that Pinion shows while it's pairing](guide-code)
4. Sign in
   Tap **Sign In** and use the Apple Account you chose. Apple may send you a code as well. Your password goes to Apple and nowhere else, and Pinion doesn't keep it.
   ![Signing in with an email address and password](sign-in 78 61.6)
5. Wait for the certificate
   Apple gives your account a certificate, which takes a few seconds. Then tap **Continue**.
   ![Step 3, once the account has a certificate](guide-2 84 86)
6. Add Pinion to WireGuard
   Get the free **WireGuard** app from the App Store. Then tap **Add Pinion to WireGuard** and choose **WireGuard** in the share sheet. Turn on **Pinion** there and come back.
   ![Step 4: Let Pinion Reach This iPhone](guide-3 84 51.6)
7. Let the VPN turn on by itself
   This is up to you, but it saves opening WireGuard each time. [Here's how](shortcuts.html).
   ![Step 5: Turn the VPN On by Itself](guide-4)

## Install your first app
Pick an app in the library and tap **Sign and Install**. The first time, iOS doesn't trust your account yet. Open the iPhone's **Settings** app, go to **General › VPN & Device Management**, tap your account and trust it.

## What the VPN does
iOS doesn't let an app talk to the iPhone that it's on, except through a VPN. This one starts and ends on your iPhone. Nothing else goes through it, so the rest of your connections stay as they are.

If you ever delete it from WireGuard, set it up again under **Settings › VPN Connection**.

next: renew
