title: Change certificates
about: Sign everything again in one go, before the old one runs out.
group: Looking after your apps
words: revoked expired resign move data new certificate blacklist
---
## Know when it's time
Each app in the Library shows the days it has left. **Settings › Certificates › When Apps Expire** lists them all, and Pinion reminds you in time. It can also check with Apple whether a certificate has been revoked.

![When each app stops opening](expiry)

## Sign everything again
1. Add the new certificate
   [The same way as the first](certificate.html).
2. Tap Sign Apps Again
   It's under **Settings › Certificates**.
   ![Certificates, with Sign Apps Again below](certificates 78 51)
3. Choose the certificate and the apps
   Then tap **Start**. Pinion does them one after the other, and itself last.
   ![Choosing what to sign again](resign 87 11.4)

## Take your data along
With a certificate from **another team**, iOS sees each one as a new app that starts empty. Turn on **Bring Their Data Along**, and Pinion copies their files and settings over and removes the old ones. Your iPhone has to be [paired with Pinion](free-account.html) for that.

> Moving data is still being tested, so **don't rely on it for anything you can't lose**. You may have to sign in to the apps again.
careful

To update Pinion itself, always use the certificate it was installed with. To change that one, [export a backup](backup.html) first and import it in the new Pinion.

next: backup
