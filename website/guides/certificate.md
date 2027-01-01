title: Use your own certificate
about: Add a .p12 file and its profile, and let your iPhone accept apps from Pinion.
group: Getting started
words: p12 mobileprovision developer enterprise local installs trust
---
## You need
- Your certificate, which is a `.p12` file, and its password
- The `.mobileprovision` file that came with it
- Both saved in the Files app on your iPhone

## Add the certificate
1. Open Certificates
   In Pinion, go to **Settings** and tap **Certificates**.
   ![Settings, with Certificates at the top of Signing](settings 66 40)
2. Tap the plus
   It's at the top right. If you don't have any certificates yet, you can also tap **Add Certificate**.
   ![The list of certificates](certificates 90 9.7)
3. Choose both files
   Tap **Certificate** and pick the `.p12`, then tap **Profile** and pick the `.mobileprovision`. Type the password, and tap the tick.
   ![The form for a new certificate, with a place for each file and the password](new-certificate 56 61.8)

The days that are left show up next to it. New apps are signed with the certificate that has a tick.

## Let your iPhone accept apps from Pinion
You only do this once. iOS only installs apps from servers that it trusts, so Pinion makes a certificate for the small server inside it. It's made on your iPhone and only works for your iPhone's own address.

1. Open Local Installs
   Go to **Settings › Installing › Local Installs**, and tap **Download Certificate**. iOS asks if that's all right. Tap **Allow**.
   ![Local Installs, before it's set up](local-before 80 20.2)
2. Install the profile
   Leave Pinion and open the iPhone's own **Settings** app. Tap **Profile Downloaded** near the top, then **Install**.
3. Trust it
   Still in the **Settings** app, go to **General › About › Certificate Trust Settings**, and turn on **Pinion Local Authority**.
4. Go back to Pinion
   It now says that local installs are allowed.
   ![Local Installs, when it's done](local)

> If an app installs but won't open, your certificate may be one for development. Those need **Developer Mode**, which is in the iPhone's settings under **Privacy & Security**.

next: sign
