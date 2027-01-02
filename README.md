# Wings 🪽

[![CI](https://github.com/CodebyCR/Wings/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/CodebyCR/Wings/actions/workflows/ci.yml)
[![Linux](https://github.com/CodebyCR/Wings/actions/workflows/linux.yml/badge.svg?branch=main)](https://github.com/CodebyCR/Wings/actions/workflows/linux.yml)
[![Windows](https://github.com/CodebyCR/Wings/actions/workflows/windows.yml/badge.svg?branch=main)](https://github.com/CodebyCR/Wings/actions/workflows/windows.yml)
[![License](https://img.shields.io/badge/license-Apache%202.0-blue.svg)](LICENSE)

**Desktop apps with a web UI and a Swift core — the idea of [Tauri](https://tauri.app), in Swift.**

Wings puts your HTML/CSS/JS (or Swift compiled to WebAssembly) into the **system webview**
(WKWebView on macOS, WebKitGTK on Linux, WebView2 on Windows — no bundled Chromium) and lets the page call typed Swift commands.

> **Early.** Until 1.0 a minor version may change the API; see the [changelog](CHANGELOG.md).

```swift
let app = WingsApp(frontend: frontendFolder, options: WindowOptions(title: "My App"))

struct Greet: Codable, Sendable { var name: String }
app.commands.register("greet") { (args: Greet) in "Hello \(args.name)" }

app.emit("tick", Date.now.description)   // Swift → JS event
app.events.listen("saved") { (doc: Doc) in … }   // JS → Swift event
app.commands.registerStream("progress") { (job: Job) in someAsyncSequence }   // AsyncSequence → JS
app.run()
```

Describe the commands once, as a protocol in a module shared by host and frontend, and Wings generates the registration,
a typed Swift client and `wings.d.ts` for TypeScript:

```swift
@WingsAPI
public protocol GreeterAPI: Sendable {
    func greet(name: String) async throws -> String
}
```

```js
const text = await wings.invoke("greet", { name: "Chris" });          // JS → Swift, typed via Codable
wings.listen("tick", (time) => console.log(time));                    // events from Swift
await wings.emit("saved", { id: 1 });                                 // events to Swift
for await (const step of wings.stream("progress", { id: 1 })) { … }   // break cancels it in Swift
```

## Documentation

Install the command line on macOS or Linux with `brew install codebycr/tap/wings`; for apt and Windows see
[Getting started](Sources/Wings/Wings.docc/GettingStarted.md#install-the-command-line).

| Guide | |
|---|---|
| [Getting started](Sources/Wings/Wings.docc/GettingStarted.md) | Install the command line, create a project, add a command |
| [Commands and events](Sources/Wings/Wings.docc/CommandsAndEvents.md) | Commands, errors, events, streams, binary data |
| [Windows, menus and tray](Sources/Wings/Wings.docc/WindowsMenusAndTray.md) | More windows, your own menus, running in the tray |
| [Plugins](Sources/Wings/Wings.docc/Plugins.md) | Files, dialogs, clipboard, notifications, your own plugins |
| [Security](Sources/Wings/Wings.docc/Security.md) | What pages may do and how to limit a window |
| [Frontends in Swift](Sources/Wings/Wings.docc/SwiftFrontends.md) | Swift → WebAssembly with ElementaryUI |
| [Testing](Sources/Wings/Wings.docc/Testing.md) | Page specs in the real web view, mocks for unit tests |
| [Ship your app](Sources/Wings/Wings.docc/Shipping.md) | Bundle, sign, updates |

`Scripts/build-docs.sh --preview` shows them with the API reference in the browser (macOS).
[`Examples/MarkdownViewer`](Examples/MarkdownViewer) is a small, complete app.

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
- [x] Web Inspector (off in release builds by default), dev mode (Vite, hot reload), page tests in the real webview, CI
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

You need Swift 6.2 or newer (Xcode 26 on macOS) and the packages listed under [Status](#status).

```sh
git clone https://github.com/CodebyCR/Wings.git && cd Wings
swift build --product wings
export PATH="$(swift build --show-bin-path):$PATH"

cd .. && wings new NoteTaker && cd NoteTaker     # --template swift for a frontend in Swift
wings dev                                         # live reload
```

[Getting started](Sources/Wings/Wings.docc/GettingStarted.md) goes on from here.

## Work on Wings

```sh
swift run WingsDemo                     # opens the demo window
WINGS_SELFTEST=1 swift run WingsDemo    # page tests: runs Tests/PageSpecs/*.js in the real webview, exit 0 = ok
swift test
```

### Swift → WebAssembly (toolchain check)

The frontend-in-Swift path needs the swift.org toolchain pinned in `.swift-version` and the matching
Swift SDK for WebAssembly (Xcode's Swift can't use it). This works on macOS and Linux; on Windows, linking
WebAssembly still fails in the Swift toolchain. With [swiftly](https://www.swift.org/swiftly/):

```sh
Scripts/wasm-check.sh --install   # swiftly install + swift sdk install (URL/checksum in Scripts/wasm-sdk.env)
Scripts/wasm-check.sh             # builds Examples/WasmProbe for wasm32 and runs it under Node's WASI
```

Import `FoundationEssentials`, not `Foundation`, in Wasm code: a hello world is 12 MB instead of 51 MB.

### Examples

`Examples/MarkdownViewer`: a JavaScript frontend and a Swift core that renders Markdown files and follows changes on disk.

```sh
cd Examples/MarkdownViewer && swift run MarkdownViewer ../../README.md
```

Its page exists a second time in Swift; the [example's README](Examples/MarkdownViewer/README.md) compares the two.

`Examples/Fractals`: written entirely in Swift. One renderer runs in the page as WebAssembly and in the host as native code.

```sh
Scripts/build-wasm-frontend.sh fractals
cd Examples/Fractals && swift run -c release Fractals
```

`Examples/ElementaryCounter`: a counter written with [ElementaryUI](https://github.com/elementary-swift/elementary-ui),
compiled to WebAssembly and served from `wings://app` by a Wings host. Event payloads and command results are defined
once in `Shared/` and used on both sides.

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

Bug reports and ideas are welcome as [issues](https://github.com/CodebyCR/Wings/issues) in English.
[`CONTRIBUTING.md`](CONTRIBUTING.md) explains the setup and how pull requests work.
How the tests work is described in [`docs/TESTING.md`](docs/TESTING.md), what comes next in [`ROADMAP.md`](ROADMAP.md).

## License

Wings is licensed under the [Apache License 2.0](LICENSE). The WebView2 SDK headers in
`Sources/CWingsWebView2/vendor` are Microsoft's, under the BSD license in
[`LICENSE.txt`](Sources/CWingsWebView2/vendor/LICENSE.txt).
