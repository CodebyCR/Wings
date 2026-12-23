# Ship your app

Build an app to give to others, and update it later.

## Bundle it

Set the identifier, version and icon in `wings.json`, then:

```sh
wings bundle                                                   # macOS: dist/NoteTaker.app, Windows: dist/NoteTaker/
wings bundle --sign "Developer ID Application: …"              # macOS, to run on other Macs
```

Without `--sign` the app is signed ad hoc and meant for your own Mac. Wings doesn't notarize apps yet; use Apple's `notarytool`
for that. There is no Linux package and no Windows installer yet.

## Update it (macOS)

`WingsUpdater` is for apps people download from your website or GitHub. It is a product of its own: apps that don't add it don't
contain it. If you ship through an app store or a package manager, let that update the app.

```sh
wings update-key                          # once: a private key in ~/.config/wings, prints the public one
wings release --notes notes.txt           # dist/release/: the zipped app and a signed update.json
```

> Important: Back up the private key. Without it you can't update the apps you shipped.

```swift
import WingsUpdater

let feed = URL(string: "https://github.com/you/notes/releases/latest/download/update.json")!
app.install(Updater(feed: feed, publicKey: "…"))
```

```js
const update = await wings.invoke("update.check");      // { version, notes, canInstall } or null
await wings.invoke("update.download");                  // checked; the running app is untouched
await wings.invoke("update.install");                   // replaces the app and starts it again
```

For each release, raise `bundle.version` in `wings.json` and upload both files to the same place. The app accepts only what your
key signed, and only a newer version of itself.

A release covers the architecture of the Mac that built it. On Linux the app can check for updates (pass `currentVersion` and
`identifier`) but not install them. Windows can do neither yet.
