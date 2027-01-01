title: Links that open Pinion
about: For your own website or project, so that people can add a source or app with one tap.
group: For developers
words: url scheme pinion:// feather:// source button website deep link
---
Pinion shows people what it is and where it's from before it gets anything.

## Add a source
```
pinion://source?url=https://example.com/apps.json
```

## Get an app from a source
```
pinion://install?source=https://example.com/apps.json&app=com.example.app
```

## Get an app from a file
```
pinion://install?url=https://example.com/App.ipa
```

## For shortcuts
```
pinion://open
pinion://renew
```
`pinion://renew` opens Pinion and renews apps from a free account.

`feather://` links for sources, apps and certificates work too. If another app on someone's iPhone opens them as well, iOS decides which one does.

## Follow Pinion in another app
These are AltStore-style sources.
```
https://raw.githubusercontent.com/cisxxc/pinion/stable/source.json
https://raw.githubusercontent.com/cisxxc/pinion/stable/beta.json
```

next: releasing
