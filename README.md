# Wings 🪽

[![CI](https://github.com/CodebyCR/Wings/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/CodebyCR/Wings/actions/workflows/ci.yml)
[![Linux](https://github.com/CodebyCR/Wings/actions/workflows/linux.yml/badge.svg?branch=main)](https://github.com/CodebyCR/Wings/actions/workflows/linux.yml)
[![Windows](https://github.com/CodebyCR/Wings/actions/workflows/windows.yml/badge.svg?branch=main)](https://github.com/CodebyCR/Wings/actions/workflows/windows.yml)
[![License](https://img.shields.io/badge/license-Apache%202.0-blue.svg)](LICENSE)

**Desktop apps with a web UI and a Swift core — the idea of [Tauri](https://tauri.app), in Swift.**

Wings puts your HTML/CSS/JS (or Swift compiled to WebAssembly) into the **system webview**
(WKWebView on macOS, WebKitGTK on Linux, WebView2 on Windows — no bundled Chromium) and lets the page call typed Swift commands.

> **Early prototype.** There is no tagged release yet and the API can still change.

```swift
let app = WingsApp(frontend: frontendFolder, options: WindowOptions(title: "My App"))

struct Greet: Codable, Sendable { var name: String }
app.commands.register("greet") { (args: Greet) in "Hello \(args.name)" }

app.emit("tick", Date.now.description)   // Swift → JS event
app.events.listen("saved") { (doc: Doc) in … }   // JS → Swift event
app.commands.registerStream("progress") { (job: Job) in someAsyncSequence }   // AsyncSequence → JS
app.run()
```

Describe the commands once, as a protocol in a module shared by host and frontend (`WingsAPI`):

```swift
@WingsAPI                                     // generates GreeterAPICommands
public protocol GreeterAPI: Sendable {
    func greet(name: String) async throws -> String
}

struct Greeter: GreeterAPI { func greet(name: String) async throws -> String { "Hello \(name)" } }
GreeterAPICommands.register(Greeter(), on: app.commands)                     // host

let api = GreeterAPICommands.Client(Wings.invoker)                           // Swift frontend (WingsClient)
let text = try await api.greet(name: "Chris")
```

JavaScript frontends call the same commands by name: `await wings.invoke("greet", { name: "Chris" })`.
`wings-typegen` turns the shared module into `wings.d.ts`, so TypeScript (or JS with `// @ts-check`) checks
command names, arguments, results and event payloads:

```sh
swift run wings-typegen Sources/MyShared --output Frontend/wings.d.ts
```

```js
const text = await wings.invoke("greet", { name: "Chris" });   // JS → Swift, typed via Codable
wings.listen("tick", (time) => console.log(time));             // events from Swift
await wings.emit("saved", { id: 1 });                          // events to Swift
for await (const step of wings.stream("progress", { id: 1 })) { … }   // break cancels it in Swift
const png = await wings.invokeBinary("thumbnail", file, { size: 256 });   // raw bytes ↔ Blob
```

Binary commands (`app.commands.registerBinary(name) { (args: A, body: BinaryPayload) in … }`) move
bytes over `fetch("wings://ipc/…")` instead of JSON: ~7× faster at 256 KB, ~17× at 32 MB than Base64
in JSON ([measurements](docs/BENCHMARKS.md)). For small payloads plain `invoke` is faster.

Swift handles a window's events one after another, in the order the page sent them: a slow listener holds up
later events, so start long work in a `Task`. Event names use `A-Za-z0-9-/:_` (checked the same way in Swift and JS). Streams are pull based:
each `next()` fetches one element, so Swift never buffers for a slow page; leaving the loop, dropping
the iterator or reloading the page cancels the sequence (`onTermination` runs).

### Windows and menus

```swift
app.openWindow("settings", options: WindowOptions(title: "Settings", width: 480, height: 360,
                                                  minWidth: 400, minHeight: 300, titleBar: .transparent),
               path: "/settings.html")
app.window("settings")?.emit("refresh", data)       // one window; app.emit(…) reaches all of them
app.menus = [AppMenu("File", [.emit("New Note", shortcut: "cmd+n", event: "menu:new-note")])]
```

A window can be limited to the commands and events it needs; calls to anything else are rejected with
`forbidden_command` / `forbidden_event`. Windows opened by its links get the same limits:

```swift
app.openWindow("viewer", options: WindowOptions(title: "Viewer", capabilities: Capabilities(commands: ["loadDocument"], events: [])))
```

Commands and listeners are shared by all windows; a handler finds out who called:

```swift
app.commands.register("closeMe") { @MainActor in app.callingWindow?.close() }   // or CommandContext.current?.windowLabel
```

The menu bar always has the app menu, Edit (so ⌘C/⌘V work in the web view) and Window. Links with
`target="_blank"` to the app's own pages open a new Wings window.

### Plugins: files, dialogs, clipboard, notifications

Pages get these only if the app installs them, and `Capabilities` apply to them like to any other command:

```swift
app.install(
    FileSystemPlugin(folders: [.init("notes", at: notesFolder, access: .readWrite)]),
    DialogPlugin(), ClipboardPlugin(), NotificationPlugin()
)
```

```js
await wings.invoke("fs.writeText", { path: "$notes/todo.md", contents: "…" });
const [path] = await wings.invoke("dialog.open", { filters: [{ name: "Text", extensions: ["md", "txt"] }] });
const text = await wings.invoke("fs.readText", { path });      // picked by the user, so it is open now
const bytes = await wings.invokeBinary("fs.read", undefined, { path });
```

| Plugin | Commands |
|---|---|
| `FileSystemPlugin` | `fs.readText`, `fs.writeText`, `fs.list`, `fs.exists`, `fs.makeDirectory`, `fs.remove`, `fs.rename`; binary: `fs.read`, `fs.write` |
| `DialogPlugin` | `dialog.open` (`multiple`, `folder`, `filters`), `dialog.save`, `dialog.message`, `dialog.confirm` |
| `ClipboardPlugin` | `clipboard.readText`, `clipboard.writeText` |
| `NotificationPlugin` | `notification.show` (on macOS only from a bundled app, `wings bundle`) |

Pages reach only the folders you name and what the user picked in a dialog; `..` and symlinks that lead out are refused
(`forbidden_path`). Swift can use the same dialogs: `await window.chooseFiles(FileDialog(.openFile))`, `await window.show(MessageDialog(title: "Saved"))`.
For TypeScript, copy [`wings-plugins.d.ts`](JavaScript/wings-plugins.d.ts) next to your `wings.d.ts`.

### Tray (macOS, Windows)

```swift
app.tray = Tray(icon: iconFile, tooltip: "My App", items: [
    .action("Show Window") { app.openWindow("main", options: app.options) },   // or brings it to the front
    .separator,
    .action("Quit") { app.quit() },
], keepsAppRunning: true)                                                      // the app stays without windows
```

Linux has no tray (GTK 4 dropped it): `app.isTrayShown` is false there and the app ends with its last window.

## Status

Runs on **macOS** (15+), **Linux** (GTK 4 + WebKitGTK 6.0, e.g. Ubuntu 24.04+) and **Windows**
(Win32 + WebView2, early), Swift 6.2+. On Linux install `libwebkitgtk-6.0-dev`
(SwiftPM warns about "prohibited flag(s)" from its pkg-config file; harmless); on Windows run
`Scripts/windows/fetch-webview2.ps1 -Copy .build/debug` once (WebView2 SDK headers, `WebView2Loader.dll`).

- [x] Typed commands (`Codable` in/out, async, errors as `{ code, message }`)
- [x] Events in both directions, streams (`AsyncSequence` → `for await`) with cancellation
- [x] Binary commands over `wings://ipc` (raw bytes, no Base64)
- [x] `wings://app/` scheme serving the frontend folder (path traversal blocked, `application/wasm` MIME type, byte ranges for audio/video)
- [x] Several windows (options: minimum size, transparent/hidden title bar, transparent background), menus
- [x] Web Inspector toggle, dev mode (Vite, hot reload), page tests in the real webview, CI
- [x] `@WingsAPI` macro: one protocol → command types, host registration, typed Swift client
- [x] Generated TypeScript types (`wings-typegen` → `wings.d.ts`, checked with `tsc`)
- [x] CLI `wings`: `new` (JS or Swift template), `dev`, `types`, `build`, `bundle` (signed `.app`)
- [x] Capabilities: per-window allowlist of commands and events
- [x] Swift SDK for WebAssembly pinned (`.swift-version`), checked in CI
- [x] Swift→Wasm frontend example (ElementaryUI / JavaScriptKit), page-tested in CI
- [x] Shared types between host and Wasm (example)
- [x] Typed Swift client in the Wasm frontend (`WingsClient`: `try await Wings.invoke(…)`, events as `AsyncStream`)
- [x] Host behind a `Platform` protocol; bridge messages over the webview's message handler or `fetch("wings://ipc/")`
- [x] Linux host (GTK 4 + WebKitGTK 6.0): windows, menus, all page specs green under Xvfb
- [x] Windows host (Win32 + WebView2): windows, menus, page specs green on the CI runner and on Windows 11
- [x] CLI on Windows (`wings bundle` makes a folder there)
- [ ] Linux packaging (`wings bundle`), Windows installer
- [x] Plugins: file system (limited to folders), dialogs, clipboard, notifications; tray on macOS and Windows
- [x] Updater for macOS: signed releases (`wings release`), checked, swapped in, relaunched
- [ ] Notarization; updates on Windows

## Layout

| Path | What |
|---|---|
| `Sources/Wings/Bridge` | Platform-independent core: `CommandRegistry`, `Dispatcher`, `EventHub`, `StreamTable`, `BinaryIPC`, wire format, `wings-bridge.js` |
| `Sources/Wings/Host` | Platform-independent app: `WingsApp`, `WingsWindow`, `AppScheme`, `WindowOptions`, the `Platform` protocol |
| `Sources/Wings/Platforms` | Platform hosts: `macOS` (AppKit + WKWebView), `Linux` (GTK 4 + WebKitGTK), `Windows` (Win32 + WebView2 via the C++ layer `CWingsWebView2`) |
| `Sources/WingsDemo` | Demo app with a plain HTML frontend |

## Start a project

You need Swift 6.2 or newer (Xcode 26 on macOS) and the packages listed under [Status](#status). Build the `wings`
command line from a checkout and put it on your `PATH`:

```sh
git clone https://github.com/CodebyCR/Wings.git && cd Wings
swift build --product wings
export PATH="$(swift build --show-bin-path):$PATH"
```

Then, in the folder where your projects live:

```sh
wings new NoteTaker
cd NoteTaker
wings dev                                # live reload: frontend reloads, Swift rebuilds + restarts
wings types                              # wings.d.ts from the shared module
wings build                              # release build (first one ~2 min: compiles swift-syntax)
wings bundle                             # signed dist/NoteTaker.app (Info.plist, icon from wings.json)
```

`wings new` creates a host app, a shared module with an `@WingsAPI` protocol, a JS frontend type-checked
against the generated `wings.d.ts`, page specs and frontend tests with `wings-mocks.js`. Wings comes from
GitHub, or from a local checkout with `--wings-path <folder>`.

To add Wings to an existing package instead:

```swift
dependencies: [.package(url: "https://github.com/CodebyCR/Wings", branch: "main")],
// in the target: .product(name: "Wings", package: "Wings")
```

`wings new NoteTaker --template swift` makes the frontend Swift too (ElementaryUI → WebAssembly, typed calls
through `WingsClient`); `wings dev` and `wings build` build it. If a build fails in `wings dev`, the window keeps the last
working page and shows the compiler's errors over it. It needs [swiftly](https://www.swift.org/swiftly/),
Swift 6.4.3 and the Swift SDK for WebAssembly – `wings dev` tells you what is missing. The first build takes a
few minutes, later changes show up in ~4 s.

## Ship updates (macOS)

`WingsUpdater` updates an app you distribute yourself, as a download from your website or GitHub. It is optional and its
own product: apps that don't add it don't contain it. If you ship through an app store, Homebrew or winget, leave it out
and let them update the app.

```sh
wings update-key                          # once: private key in ~/.config/wings, prints the public one
wings release --notes notes.txt           # dist/release/: the zipped app and a signed update.json
```

```swift
app.install(Updater(feed: URL(string: "https://github.com/you/notes/releases/latest/download/update.json")!, publicKey: "…"))
```

```js
const update = await wings.invoke("update.check");      // { version, notes, canInstall } or null
await wings.invoke("update.download");                  // downloaded and checked; the running app is untouched
await wings.invoke("update.install");                   // replaces the app and starts it again
```

Upload both files of a release to the same place. The app accepts only what your key signed: the version, the app's
identifier and the checksum. Raise `bundle.version` in `wings.json` for each release, and **back up the private key**:
without it you can't update the apps you shipped. Each release covers the Mac's architecture it was built on. Linux can
check for updates (pass `currentVersion` and `identifier`) but not install them; Windows can do neither yet.

## Work on Wings

```sh
swift run WingsDemo                     # opens the demo window
WINGS_SELFTEST=1 swift run WingsDemo    # page tests: runs Tests/PageSpecs/*.js in the real webview, exit 0 = ok
swift test
```

### Testing a frontend without the host

`JavaScript/wings-mocks.js` installs a fake `wings` that behaves like the bridge (same API, errors as
`{ code, message }`, JSON round trips), for unit tests in Node or a browser:

```js
import { mockInvoke, mockEvents, emitFromHost, clearMocks } from "./wings-mocks.js";
mockInvoke({ counterStats: () => ({ lastCount: 0, changes: 0 }) });   // typed with mockInvoke<WingsCommands>
const events = mockEvents();                                           // events.emitted records wings.emit
emitFromHost("counterReset", { previousCount: 3 });                    // reaches wings.listen
```

### Swift → WebAssembly (toolchain check)

The frontend-in-Swift path needs the swift.org toolchain pinned in `.swift-version` and the matching
Swift SDK for WebAssembly (Xcode's Swift can't use it). With [swiftly](https://www.swift.org/swiftly/):

```sh
Scripts/wasm-check.sh --install   # swiftly install + swift sdk install (URL/checksum in Scripts/wasm-sdk.env)
Scripts/wasm-check.sh             # builds Examples/WasmProbe for wasm32 and runs it under Node's WASI
```

Import `FoundationEssentials`, not `Foundation`, in Wasm code: a hello world is 12 MB instead of 51 MB.

### Example: frontend in Swift (ElementaryUI)

`Examples/ElementaryCounter`: a counter written with [ElementaryUI](https://github.com/elementary-swift/elementary-ui),
compiled to WebAssembly (Embedded Swift) and served from `wings://app` by a Wings host. Event payloads and
command results are defined once in `Shared/` and used on both sides (`Codable` on the host; Embedded Swift
has no `Codable`, so the frontend converts to JavaScript objects until
[swift-serialization](https://github.com/swiftlang/swift-serialization) works there).

```sh
Scripts/build-elementary-example.sh                 # Frontend → Host/Sources/ElementaryCounter/Web/app
cd Examples/ElementaryCounter/Host && swift run     # opens the window
```

### Live reload without a dev server

`WINGS_DEV_FRONTEND=<folder>` (debug builds) serves the frontend straight from that folder and reloads the
page when it changes – plain HTML/JS needs nothing else, a Swift frontend is rebuilt on every save:

```sh
WINGS_DEV_FRONTEND=Sources/WingsDemo/Frontend swift run WingsDemo   # JS: save → reloaded in ~0.5 s
Scripts/dev-elementary-example.sh                                  # Swift (Wasm): save → visible in ~3 s
```

### Dev mode (hot reload)

Load the frontend from a dev server instead of the bundled folder. The bridge works the same; the
dev server's origin is allowed in addition to `wings://app`, in debug builds only.

```sh
cd Tools/demo-dev-server && npm install && npm run dev      # Vite on http://localhost:5173
WINGS_DEV_URL=http://localhost:5173 swift run WingsDemo     # from the repo root
```

In code: `WindowOptions(title: "My App", devServerURL: URL(string: "http://localhost:5173"))`;
`WINGS_DEV_URL` overrides it. Release builds ignore both.

## Contributing

Bug reports and ideas are welcome as [issues](https://github.com/CodebyCR/Wings/issues) (many are in German;
English is fine). Changes go through pull requests into `main`; the macOS, Linux and Windows checks have to pass.
How the tests work is described in [`docs/TESTING.md`](docs/TESTING.md), what comes next in [`ROADMAP.md`](ROADMAP.md).

## License

Wings is licensed under the [Apache License 2.0](LICENSE). The WebView2 SDK headers in
`Sources/CWingsWebView2/vendor` are Microsoft's, under the BSD license in
[`LICENSE.txt`](Sources/CWingsWebView2/vendor/LICENSE.txt).
