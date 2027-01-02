title: Build and release Pinion
about: How a change gets from the code to everyone's iPhone.
group: For developers
words: github actions workflow publish promote check core branch beta stable build contribute
---
You need a Mac with Xcode 27. Run `scripts/get-core.sh` once, open `App/Pinion.xcodeproj`, choose your team, and run it on your iPhone.

## Where things go
| Branch | What it's for | Who gets it |
| `beta` | New work | People who chose betas |
| `stable` | Finished versions | Everyone |

## From a change to a release
All of these are on GitHub, under **Actions**.

1. Make the change on `beta`
   Set `MARKETING_VERSION` to the next version, if it isn't already. Every beta of a version has the same number, and the build number tells them apart.
2. Push it
   **Tests** runs by itself. For a bigger change, run **Check** too: it opens the app in a simulator, without releasing anything.
3. Run Publish from `beta`
   Say what's new in a few words. It runs the tests and **Check**, builds `Pinion.ipa`, and makes a pre-release such as *0.20.0 beta 3*. Only people who chose betas are offered it.
4. Run Promote
   When the beta is good, this brings `beta` into `stable`.
5. Run Publish from `stable`
   Now everyone gets it, people with betas included. `beta` moves on to the next version by itself.

## A fix that can't wait
Make it on `stable` with a version in between, such as 0.19.3, and run **Publish** from there. Then merge `stable` into `beta`, where `MARKETING_VERSION` stays the higher one. **Publish** tries that merge for you, and says so if it can't.

## A version that turns out to be bad
Run **Withdraw** from `stable` with its tag, such as `v0.22.0`. Nobody else is offered it then. Whoever has it keeps it until there's a newer one, so publish a fix soon.

## When something in Core changes
`Core` is the part in Rust. Run **Core** with the next number, and put that and the two checksums from its log into `scripts/get-core.sh`. Don't delete the `core-` release that `scripts/get-core.sh` uses, as nothing can be built without it.

[How the parts of Pinion work](https://github.com/cisxxc/pinion/blob/stable/docs/development.md) has the rest.

next: links
