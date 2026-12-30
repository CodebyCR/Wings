# Wings – Kontext für die Arbeit an diesem Repo

Desktop-Apps mit Web-UI und Swift-Kern, nach dem Tauri-Prinzip: System-Webview statt mitgeliefertem
Browser, typisierte Commands zwischen Seite und Swift. Ziel und Alleinstellungsmerkmal: **auch das
Frontend in Swift** (WebAssembly, z. B. ElementaryUI), mit geteilten `Codable`-Typen.

- GitHub: https://github.com/CodebyCR/Wings (öffentlich, Apache 2.0), Branch `main` (geschützt: nur per PR, Checks macOS/Linux/Windows müssen grün sein – Job-Namen nicht umbenennen, sie sind als Pflicht-Checks eingetragen)
- Plan und Reihenfolge: [`ROADMAP.md`](ROADMAP.md) – **nächster Schritt: M5 (Plugins & Release)** (M1–M4 erledigt; Windows-Host als Spike: am 17.12.2026 auf Windows 11 geprüft, Offenes auf Karte 112)
- Teststrategie: [`docs/TESTING.md`](docs/TESTING.md)
- Recherche: [`docs/research/tauri.md`](docs/research/tauri.md), [`docs/research/landscape.md`](docs/research/landscape.md)

## Aufgaben verwalten

Die To-Do-Liste lebt an zwei verknüpften Stellen:

1. **Board in Git Cockpit** (Projekt „Wings“, `codebycr/wings`) – Spalten Backlog / To Do / In Progress / Done.
2. **GitHub-Issues** im Repo, Label = Meilenstein (`M1` … `M5`), Titel mit `[M1]`-Präfix.

Jede Karte ist mit ihrem Issue verknüpft. Zugriff über den MCP-Server von Git Cockpit:

```sh
# Binary bauen (einmalig): im Git-Cockpit-Repo
cd <Git-Cockpit>/GitCockpitCore && swift build --product gitcockpit
# MCP auf stdio (JSON-RPC, eine Nachricht pro Zeile); für Issues: GITHUB_TOKEN=$(gh auth token)
.build/out/Products/Debug/gitcockpit mcp
```

Nützliche Tools: `get_project` (`project: "codebycr/wings"`), `add_card`, `update_card`
(`status`: backlog|todo|in_progress|done), `create_issue_from_card` (`labels: ["M1"]`),
`sync_issue_status`. Ohne MCP: `gitcockpit list wings` bzw. `gh issue list`.

Ablauf pro Aufgabe: Karte auf `in_progress` → Branch `issue-<nr>-<kurz>` → umsetzen mit Tests →
PR mit `Closes #<nr>` → nach dem Merge Karte auf `done` (oder `sync_issue_status`).

## Architektur

| Pfad | Inhalt | Regel |
|---|---|---|
| `Sources/WingsShared` | Protokolle `WingsCommand`/`WingsEvent`, `NoOutput`, `WingsCommandRegistering`/`WingsCommandInvoking` – gemeinsamer Vertrag Host ↔ Swift-Frontend | keine Abhängigkeiten, Embedded-tauglich |
| `Sources/WingsCLI` + `Sources/WingsCommandLine` | CLI `wings` (`new`, `dev`, `types`, `build`); Vorlagen in `Templates.swift`, `wings.json` je Projekt | Target heißt nicht `wings` (Kollision mit `Sources/Wings`) |
| `Sources/WingsTypeGen` + `Sources/wings-typegen` | TypeScript-Typen (`wings.d.ts`) aus den Quellen eines Shared-Moduls (SwiftSyntax) | Fixture in `Tests/TypeScriptFixtures`, Typtests in `Tools/typecheck` |
| `Sources/WingsAPI` + `Sources/WingsAPIMacros` | `@WingsAPI`-Makro (swift-syntax) für API-Protokolle in Shared-Modulen | einzige externe Abhängigkeit von Wings |
| `Sources/WingsUpdater` | Produkt `WingsUpdater`: `Updater` (Plugin `update.*`), `MacInstaller` | nur macOS installiert, Linux prüft nur |
| `Sources/WingsUpdateFormat` | `update.json` (Ed25519-Signatur über Version, App-Kennung, Prüfsummen), `AppVersion`; genutzt von CLI und Updater | CryptoKit; unter Linux `swift-crypto`, nur dort im Manifest |
| `Sources/WingsClient` | Produkt `WingsClient` fürs Wasm-Frontend: `Wings.invoke/emit/listen/events`, `JSValueEncoder` | `#if os(WASI)`, JavaScriptKit nur für WASI; auf macOS leer |
| `WingsClient/` | Nur die Wasm-Tests des Clients (eigenes Paket, nutzt das Haupt-Paket per Pfad) | `Scripts/test-wings-client.sh` |
| `Sources/Wings/Bridge` | `CommandRegistry`, `Dispatcher` + `InvokeRequest` (Sicherheitsprüfung), `NavigationPolicy` + `ContentSecurityPolicy`, `DevServer` (Dev-Modus), `EventHub` (Events JS → Swift), `StreamTable` (Streams), `BinaryIPC` (`wings://ipc`: Bridge-Nachrichten per fetch + Binär-Commands), `IPCEndpoint` (Annahme aller Aufrufe, Event-Reihenfolge), `BridgeMessage` (Wire-Format, `BridgeTransport`), `wings-bridge.js` | **plattformunabhängig**: kein AppKit/WebKit |
| `Sources/Wings/Host` | `Platform`/`PlatformWindow`/`PlatformWindowDelegate`/`WebViewSetup` (Naht zum Toolkit), `WingsApp` (App, Fenster-Verwaltung, Test-Hooks), `WingsWindow` (je Fenster Bridge, Scheme, Streams), `AppScheme` (beantwortet alle `wings://`-Requests), `WindowOptions`, `AssetResolver`, `StandardOutput` | **plattformunabhängig**, baut und testet unter Linux |
| `Sources/Wings/Plugins` | `WingsPlugin` (`app.install(…)`), `FileSystemPlugin` + `FileScope`, `DialogPlugin` (auch `WingsWindow.chooseFiles/show`), `ClipboardPlugin`, `NotificationPlugin`; Commands heißen `<plugin>.<aktion>` | plattformunabhängig; das Native steckt in `Platform`/`PlatformWindow` |
| `Sources/Wings/Platforms` | `macOS/` (`MacPlatform`: NSApplication, Menüleiste, Test-Hooks; `MacWindow`: NSWindow + WKWebView + Script-/Scheme-/Navigation-Handler; `MenuBar`), `Linux/` (`LinuxPlatform`: GtkApplication, GMenu-Menüleiste mit Accelerators, Scheme auf WebKits Default-Kontext; `LinuxWindow`: GtkApplicationWindow + WebKitWebView, Scheme-Requests per Web-View geroutet, `decide-policy`, JS über `call_async_javascript_function`), `Windows/` (`WindowsPlatform`: Win32-Loop über die C-API, `StandardMenus` als Win32-Menüs; `WindowsWindow`: WebView2 über `CWingsWebView2`, Scheme-Requests, Navigation, `evaluate` per `postMessage` mit Token), `UnsupportedPlatform` (sonstige Plattformen) | je Plattform nur Bytes und Ereignisse durchreichen |
| `Sources/CWingsWebView2` | Windows: C++ über Win32 + WebView2 (COM, WRL) hinter einer C-API (`CWingsWebView2.h`); SDK-Header eingecheckt in `vendor/` (BSD-3, Version in `vendor/README.md`), `WebView2Loader.dll` wird zur Laufzeit neben der exe geladen (legt die CLI dorthin) | nur unter `_WIN32` kompiliert |
| `Sources/CWebKitGTK`, `Sources/CWingsGTK` | Linux: System-Bibliothek `webkitgtk-6.0` (pkg-config) und C-Glue (Dispatch-Hauptqueue in der GLib-Schleife, `g_signal_connect`); nur Linux | im Manifest nur unter `#if os(Linux)` deklariert, sonst warnt jeder Build wegen der fehlenden `.pc`-Datei |
| `Sources/CWingsSupport` | C-Helfer: `stdout` zeilenweise puffern/flushen (Glibcs `stdout` ist für Swift 6 eine unsichere globale Variable) | |
| `Sources/Wings/Testing` | `PageTestRunner` + `page-test-harness.js` (Seiten-Testläufer) | nur Foundation |
| `Sources/WingsDemo` | Demo-App, Frontend in `Frontend/` | |
| `Tools/demo-dev-server` | Vite für das Demo-Frontend (Dev-Modus), `node_modules` ignoriert | Cache in `node_modules/.vite` |
| `Examples/WasmProbe` | Kleinstes Paket für Swift → Wasm (Codable, async), eigenes `Package.swift` | `Scripts/wasm-check.sh` |
| `Examples/MarkdownViewer` | Beispiel-App wie aus `wings new`, plus `MarkdownCore` (swift-markdown → HTML, offene Datei) | Tests: `swift test`, `WINGS_SELFTEST=1 swift run MarkdownViewer`; CI `examples.yml` |
| `Examples/MarkdownViewer/SwiftFrontend` | dieselbe Seite in Swift (`VIEWER_FRONTEND=swift`), gleiche Seiten-Specs, `style.css` kommt beim Bauen aus `Frontend/` | `Scripts/build-wasm-frontend.sh viewer`, Vergleich: `Scripts/measure-viewer.sh` |
| `Examples/Fractals` | ganz in Swift: `FractalCore` rechnet in der Seite (Wasm) und im Host (`renderFractal`, binär) | `Scripts/build-wasm-frontend.sh fractals` oder `wings build`; Seiten-Specs unter Linux/Windows: `swift-pages.yml` (von Hand) |
| `Sources/Wings/Wings.docc` | Anleitungen für Nutzer (Englisch); `Scripts/build-docs.sh [--preview]`, CI `docs.yml` | Neues Feature: Artikel dort ergänzen, die README verweist nur |
| `Examples/ElementaryCounter` | `Shared` (gemeinsame Typen), `Frontend` (ElementaryUI → Wasm, volles SDK), `Host` (Wings-App, lädt `Web/` oder `WebJS/`), `PageSpecs`, `PageBenchmarks` | `Web/app/` wird erzeugt, nicht eingecheckt |
| `JavaScript/` | `wings-mocks.js` (+ `.d.ts`): Frontends ohne Host testen; Node-Tests (`npm test`, happy-dom) | läuft in CI |
| `Benchmarks/` | Tauris Bench-Szenarien als Wings-Apps + `bench_ipc`; Ergebnisse in `Benchmarks/results/` | eigenes Paket, `.data/` ignoriert |
| `Scripts` | `test-cli.sh`, `check-types.sh`, `dev-elementary-example.sh`, `run-benchmarks.sh`, `wasm-check.sh`, `run-wasi.mjs` (WASI-Laufzeit von Node), `wasm-sdk.env`, `build-elementary-example.sh`, `test-wings-client.sh`, `measure-frontends.sh` | |
| `Tests/PageSpecs` | JS-Specs für die echte Webview (gegen WingsDemo) | Helfer siehe docs/TESTING.md |

Plattform-Naht (#16): `WingsApp`/`WingsWindow` sind plattformneutral und reden nur über `Platform`
(`run`, `makeWindow`, `installMenus`, `openExternally`, …) und `PlatformWindow` (`load`, `runScript`, `evaluate`,
`focus`, …); das Toolkit meldet über `PlatformWindowDelegate` (Seite geladen, Seite weg, neues Fenster gewünscht,
extern öffnen, geschlossen). Jede Entscheidung trifft der gemeinsame Code (`AppScheme`, `NavigationPolicy`,
`Dispatcher`); eine Plattform kopiert nur Requests/Responses und Ereignisse. Fensterlogik ist mit `FakePlatform`
unit-getestet (`WingsAppTests`, läuft auch unter Linux).

**Transport (`BridgeTransport`):** dasselbe Nachrichtenformat über zwei Träger. `.message` (macOS-Standard):
`webkit.messageHandlers.wings.postMessage` mit Antwort – kennt den Frame, ~2× schneller. `.fetch` (Linux/Windows):
`POST wings://ipc/` als „simple request“ (`text/plain`, Key im Body → kein CORS-Preflight), Herkunft aus dem
`Origin`-Header; nur das Bridge-Script im Hauptframe kennt den Key. `WINGS_TRANSPORT=fetch` erzwingt fetch (CI
fährt alle Seiten-Specs auf macOS mit beiden Trägern). Messung: docs/BENCHMARKS.md.

Ablauf eines Aufrufs (`.message`): `wings.invoke(name, args)` → `webkit.messageHandlers.wings.postMessage`
(`WKScriptMessageHandlerWithReply`) → `IPCEndpoint.handleMessage` baut `InvokeRequest` (Herkunft des Frames, Hauptframe, Invoke-Key)
→ `Dispatcher` prüft Hauptframe, Herkunft (`wings://app`) und Schlüssel → `CommandRegistry.invoke` → JSON
`{ok, value}` / `{ok:false, error:{code,message}}` zurück an das Promise.
Nachrichtenarten (`InvokeRequest.Kind`, Feld `kind` im Body): `invoke` (Standard), `emit`, `stream.open`,
`stream.next`, `stream.cancel` – alle durchlaufen dieselben Prüfungen im `Dispatcher`.
Events Swift → JS: `WingsApp.emit` → an **alle** Fenster, `window(label)?.emit` → an eines
(`evaluateJavaScript("window.wings?._emit(…)")`). Nicht kodierbare Payloads: Meldung auf stderr, Event entfällt.
Fenster (#15): `app.openWindow(label, options:, path:)` (gleiches Label → vorhandenes nach vorn; vor `run()`
gepuffert), `app.window(label)`, `app.mainWindow` ("main"), `app.windows`, `app.keyWindow` (Key-Fenster, sonst
vorderstes). Je Fenster eigene Web-View, Dispatcher und Streams; Commands und Listener teilen sich alle.
`WindowOptions`: `minWidth/minHeight`, `titleBar` (`.standard/.transparent/.hidden` → `fullSizeContentView`),
`transparent`. `target="_blank"`/`window.open` auf eigene Seiten → neues Wings-Fenster.
Menüs: `app.menus = [AppMenu(…, [AppMenuItem.emit/.action/.separator])]`, Kürzel als Text (`"cmd+shift+n"`,
`KeyShortcut`); immer dazu App-Menü, Bearbeiten (⌘C/⌘V in der Web-View), Fenster. `.emit` geht an `keyWindow`.
Events JS → Swift: `wings.emit(name, payload)` → `EventHub.deliver` → typisierte Listener; Promise löst nach
den Listenern auf. **Reihenfolge garantiert:** der Host reiht Events beim Eintreffen synchron in eine
`OrderedLane` ein (sonst bekäme jede Nachricht einen eigenen, nebenläufigen Task – das vertauschte ~1/3 der
Events). Folge: ein langsamer Listener hält alle späteren Events des Fensters auf (bewusst, Karte 183) – lange Arbeit
in einen `Task`. Commands (`invoke`) und Streams laufen weiter parallel. Eventnamen: `EventName` (`[A-Za-z0-9-/:_]+`), gleiche Regel im Bridge-Script (Property-Test).
Streams: `registerStream` liefert eine `AsyncSequence`; `wings.stream()` ist ein Async-Iterator, **pull-basiert**
(je `next()` ein Element, eigener Task pro Schritt). Abbruch durch `break`/`return()`, `FinalizationRegistry`
(Iterator ohne Abschluss eingesammelt) oder neues Dokument (`didCommit`, Web-Prozess beendet → `StreamTable.pageGone`).
Jeder Stream gehört der Seite, die ihn angefragt hat (Seitenzähler, beim Eintreffen des Requests gelesen): Neuladen
schließt nur ältere, und ein noch startender Stream einer verschwundenen Seite wird nicht mehr geöffnet.
Gleichzeitige `next()` auf einen Stream: JS reiht sie ein, Swift lehnt sie ab (`stream_busy`) statt zu racen.
Höchstens 256 offene Streams pro Seite (`too_many_streams`).
Binär: `registerBinary` ↔ `wings.invokeBinary(name, body, args)` → `fetch("wings://ipc/<name>", POST)`.
Cross-Origin (Seite auf `wings://app` oder Dev-Server) → CORS: `BinaryIPC.respond` beantwortet Preflights und
setzt `Access-Control-Allow-Origin` nur für erlaubte Herkünfte; Schlüssel im Header `X-Wings-Key`, Argumente
in `X-Wings-Arguments` (URI-kodiert, Header müssen Latin-1 sein). Fehler: JSON `{code,message}`, Status
400/403/404/405/500, Header `X-Wings-Error`. CSP: `connect-src 'self' wings://ipc`. Kein Frame-Check möglich
(Scheme-Handler kennt den Frame nicht) – Schutz über Herkunft + Schlüssel (der nur im Hauptframe-Closure liegt).
Messung: docs/BENCHMARKS.md.
Invoke-Key: pro `WingsApp` zufällig (256 Bit), ins Bridge-Script eingesetzt (`__WINGS_INVOKE_KEY__`), bleibt
in dessen Closure. Abgelehnte Aufrufe: `forbidden_frame`, `forbidden_origin`, `invalid_invoke_key` – geprüft
**vor** der Command-Suche, damit fremde Seiten nicht erfahren, welche Commands es gibt.
Navigation: `NavigationPolicy` – eigene Herkunft bleibt im Fenster; http(s)/mailto/tel aus Hauptframe oder
neuem Fenster (`target="_blank"`) → `WingsApp.openExternally` (Standard: Browser); alles andere abgebrochen,
iframes nur eigene Herkunft oder `about:blank`/`about:srcdoc`. CSP: `ContentSecurityPolicy.default` als Header
jeder `wings://app`-Antwort (`WindowOptions.contentSecurityPolicy`); andere Hosts auf `wings://` → 404.
Dev-Modus: `WindowOptions.devServerURL` oder `WINGS_DEV_URL` → Fenster lädt vom Dev-Server, dessen Herkunft
(exakt Schema/Host/Port) zusätzlich für Dispatcher und Navigation erlaubt; nur im Debug-Build (`#if DEBUG`
in Wings), Release ignoriert sie mit Meldung. CSP gilt dort nicht (Vite liefert die Seite); `csp.js`
überspringt sich (`host.devMode`).
Live Reload (#43): `WINGS_DEV_FRONTEND=<ordner>` (nur Debug-Build, `DevServer.resolveFrontend`) – Host liefert
aus diesem Ordner statt der Bundle-Kopie, `FolderWatcher` (Polling, Entprellung 300 ms) lädt bei Änderungen
neu; Meldungen `Wings: page loaded` / `frontend changed, reloading` (zeilengepuffert). JS-Frontends direkt
(≈0,5 s), Swift-Frontends mit `Scripts/dev-elementary-example.sh` (baut bei jedem Speichern ohne `wasm-opt`,
`WINGS_WASM_OPTIMIZE=0`; Speichern → sichtbar ≈3 s; `--measure` misst eine echte Änderung).
Build-Fehler: `wings dev` schreibt sie nach `app/.build-error.txt` im Frontend-Ordner, der Host zeigt sie als Overlay über
der letzten Seite (`DevBuildError`); der nächste erfolgreiche Build ersetzt `app/` und damit auch die Datei.
Assets: Schema `wings://app/<pfad>` → `AssetResolver` (Pfad-Traversal blockiert, MIME inkl. `application/wasm`, Audio/Video;
bekommt den Pfad schon dekodiert, nie noch einmal dekodieren). `Range` → 206/416 (`ByteRange`, liest nur den Teil).
Aufrufer: `CommandContext.current?.windowLabel` (Task-Local, gesetzt im `Dispatcher` für Commands, Streams, Binär-Commands
und Listener; gilt auch in `@WingsAPI` und `Task {}`, nicht in `Task.detached`), auf dem Main Actor `app.callingWindow`.
Rechte pro Fenster: `WindowOptions.capabilities` (`Capabilities(commands:events:)`, nil = alles; Standard `.all`), geprüft im
`Dispatcher` und in `BinaryIPC.respond` nach Herkunft und Key, vor der Suche: `forbidden_command`/`forbidden_event`. Per Link
geöffnete Fenster erben sie. Der Invoke-Key bleibt für alle Fenster gleich: das Fenster ergibt sich aus der Web-View, nicht
aus dem Key. Seiten teilen sich weiter eine Herkunft (Storage, `BroadcastChannel`). `host.*`-Test-Commands sind immer erlaubt.

Plugins (#19): erst `app.install` registriert Commands. Jeder Pfad einer Seite geht durch `FileScope.resolve` (`$name/…` oder
absolut; `..` abgelehnt, Symlinks per `realpath` aufgelöst, dann Vergleich nach Pfad-Komponenten) – danach nur noch die geprüfte
URL verwenden. Dialog-Auswahl → `FileScope.grant` (lesen/schreiben, bis App-Ende, für alle Fenster). Fehlertexte nennen den Pfad der
Seite, nie den echten. Native Dialoge: macOS als Sheet, GTK `GtkFileDialog`/`GtkAlertDialog` (ab GTK 4.10), Windows `IFileDialog`/
`MessageBoxW` auf eigenem Thread (eigene Nachrichtenschleife, sonst stünde Swifts Main Queue). In Seiten-Specs erscheint kein
Dialog: `host.answerDialogs(…)`. Neue Plugin-Commands auch in `JavaScript/wings-plugins.d.ts` eintragen.
Benachrichtigungen: macOS UserNotifications (nur in einer `.app`, sonst `notifications_unavailable`), Linux direkt per D-Bus
(`org.freedesktop.Notifications`), Windows Toasts über die Windows
Runtime (AUMID `Wings.<exe-Name>`, Name per Registry unter HKCU; keine Verknüpfung nötig, ein Klick tut nichts).
Tray: `app.tray` (`Tray`), macOS `NSStatusItem`, Windows `Shell_NotifyIcon` mit verstecktem Fenster, Linux keins (GTK 4 hat
keins). `keepsAppRunning` wirkt nur, solange das Symbol wirklich da ist – sonst liefe die App unsichtbar weiter.

Updates (#20): `wings update-key` (Schlüssel in `~/.config/wings/update-key`, 0600, wird nie überschrieben; CI: `WINGS_UPDATE_KEY`),
`wings release` → `dist/release/` (Zip + `update.json`). Ablauf im `Updater`: Signatur → App-Kennung → neuer als jetzt → Größe und
SHA-256 → entpacken (`ditto`) → Kennung, Version, Codesignatur und Team des Pakets → `replaceItemAt` → Hilfsprozess öffnet die App,
sobald die alte beendet ist. Geladen und geprüft wird vorher, getauscht erst bei `update.install`: Eine laufende App soll nicht mit
Dateien der neuen Version arbeiten.

## Entscheidungen (mit Grund)

- **macOS 15 Minimum**: `CommandRegistry` nutzt Typed Throws in Funktionstypen; deren Runtime gibt es erst ab macOS 15.
- **Eigenes Schema statt `file://`**: saubere Herkunft für Sicherheitsprüfungen, korrekte MIME-Typen (Wasm-Streaming).
- **Closures zuerst, Makro später** (M3): API erst stabilisieren, dann `@Command` generieren lassen.
- **Swift→Wasm früh prüfen** (M2 vor M3): größtes Risiko; Ergebnis kann die Prioritäten ändern.
- **Tests mit echtem Seiten-JavaScript**: macOS hat keinen WebDriver für WKWebView (Tauri braucht dafür einen
  kommerziellen Treiber), daher ein eingebauter Testläufer über `callAsyncJavaScript` (siehe docs/TESTING.md).

## Befehle

```sh
swift build
swift test
swift run WingsDemo                                  # Fenster öffnen
WINGS_SELFTEST=1 swift run WingsDemo; echo $?        # Seiten-Tests (Tests/PageSpecs), 0 = ok
WINGS_PAGE_TESTS=Tests/PageSpecs/csp.js swift run WingsDemo   # einzelne Spec
(cd Tools/demo-dev-server && npm run dev) &                  # Vite, dann:
WINGS_DEV_URL=http://localhost:5173 swift run WingsDemo      # Dev-Modus; mit WINGS_SELFTEST=1 Seiten-Tests dort
```

CI spart Minuten (macOS zählt ×10 im privaten Repo):
- `.github/workflows/ci.yml` – bei PRs und Pushes auf `main`, **außer** reinen Doku-Änderungen (`**.md`, `docs/`)
  und Änderungen nur am ElementaryUI-Beispiel. Ein macOS-Job mit Build, `swift test` und den
  Seiten-Tests (`WINGS_SELFTEST=1`); der JSON-Bericht liegt als Artefakt `page-test-report` am Lauf. Der Runner
(`macos-26`, neuestes stabiles Xcode) hat ältere Versionen als lokal – Stand 2026-12-14: Xcode 26.6, Swift 6.3.3,
macOS 26.7 – und prüft damit die Untergrenzen mit. Seiten-Tests laufen dort ohne Weiteres (Runner hat eine
GUI-Sitzung). Ein Push auf einen Feature-Branch allein startet keinen Lauf, erst der PR.

Lokal mit `act` (ohne Docker, Schritte laufen direkt auf dem Mac, ~35 s):

```sh
act pull_request -W .github/workflows/ci.yml -P macos-26=-self-hosted --artifact-server-path /tmp/act-artifacts
```

Schritte, die den Host verändern würden (z. B. `setup-xcode` mit `sudo xcode-select`), tragen
`if: ${{ !env.ACT }}`; lokal gilt das aktive Xcode.

Toolchain zum Zeitpunkt des Prototyps: Swift 6.4.2, macOS 27, `swift-tools-version: 6.2`.

**Zwei Toolchains:** Die Host-App baut mit dem `swift` im PATH (Xcode, lokal 6.4.2, CI 6.3.3). Alles für
WebAssembly baut mit der swift.org-Toolchain aus `.swift-version` (6.4.3) über swiftly, weil das Wasm-SDK
exakt zum Compiler passen muss. `~/.swiftly/bin` steht bewusst **nicht** im PATH des Users;
`swiftly run swift …` wählt die Version aus `.swift-version`. SDK-Adresse und Prüfsumme:
`Scripts/wasm-sdk.env` (beim Versionswechsel zusammen mit `.swift-version` ändern).

```sh
Scripts/wasm-check.sh            # baut Examples/WasmProbe nach Wasm und führt es unter Node-WASI aus
Scripts/wasm-check.sh --install  # vorher Toolchain + SDK installieren (Workflow `wasm.yml`)
```

`.github/workflows/wasm.yml` läuft automatisch nur, wenn sich Wasm-Relevantes ändert (`.swift-version`,
`Scripts/wasm-*`, Probe), und prüft dann nur die Probe. Das ElementaryUI-Beispiel (kalter Build auf dem
Runner >15 min) **nur von Hand**: Actions → Wasm → Run workflow → `example`, oder lokal
`act workflow_dispatch -W .github/workflows/wasm.yml --input example=true -P macos-26=-self-hosted`.

Swift-Frontend (#7): `Scripts/build-elementary-example.sh` baut `Examples/ElementaryCounter/Frontend` mit
JavaScriptKits PackageToJS (`swift package --swift-sdk …_wasm-embedded --allow-writing-to-directory <out> js
-c release --output <out>`) nach `Host/Sources/ElementaryCounter/Web/app`. Den WASI-Shim, den PackageToJS
per npm-Namen importiert, holt das Skript per `npm pack` nach `app/vendor/` und biegt den Import um (kein
Bundler, kein CDN, CSP bleibt streng). `Web/main.js` lädt `app/index.js` (kein Inline-Skript wegen CSP).
Host prüfen: `cd Examples/ElementaryCounter/Host && WINGS_PAGE_TESTS=../PageSpecs swift run`.
`wasm-opt` (binaryen, per Homebrew installiert) wendet PackageToJS automatisch an. Stand: volles SDK 5,9 MB
(2 MB gzip), App-Start 33 ms; Embedded 346 KB (113 KB gzip), 3 ms; kalter Build ~3 min, inkrementell ~8 s.
Messen: `Scripts/measure-frontends.sh [--build-times] [RUNS]` (Swift voll, Swift Embedded, JS-Variante
`WebJS/`, Host mit `COUNTER_FRONTEND=js`). Ergebnis und Empfehlung: ROADMAP.md (#10), docs/BENCHMARKS.md.

**`@WingsAPI` (#11, Entscheidung 2026-12-14: API als Protokoll im Shared-Modul):** an einem Protokoll mit
`async throws`-Methoden erzeugt es `<Protokoll>Commands` mit je Methode `<Methode>Command: WingsCommand`
(Parameter = Felder, Ergebnis = `Output`, `Void` → `NoOutput`, Name = Methodenname), `register(_:on:)` (Host,
über `WingsCommandRegistering`, das `CommandRegistry` erfüllt) und `Client` (erfüllt das Protokoll, ruft über
`WingsCommandInvoking`, z. B. `Wings.invoker`). Diagnosen: nur Methoden, `async throws` ohne Typ, nicht generisch,
keine Überladungen/variadischen/Standard-/`inout`-Parameter. Suffix `Command`, damit `func counterStats() ->
CounterStats` sich nicht selbst verdeckt. Codable/register/Client nur außerhalb von Embedded.
swift-syntax `600..<605` (wie ElementaryUI/JavaScriptKit); Host-Builds nutzen SwiftPMs vorgebaute swift-syntax
(kalt 3 s), Wasm-Cross-Builds kompilieren es (wie für ElementaryUI ohnehin).

**CLI (#13, Teil 1):** `wings new <Name> [--template js] [--wings-path <checkout>] [--in <ordner>]` – Projekt
mit Host, `<Name>Shared` (`@WingsAPI`), JS-Frontend (`// @ts-check` gegen erzeugte `wings.d.ts`), Seiten-Spec
und Node-Tests mit `wings-mocks.js` (Kopie in `Sources/WingsCLI/Resources`, Test wacht über Gleichheit).
Wings per GitHub-URL (`branch: "main"`, Repo wird öffentlich) oder lokalem Pfad (Paket-Identität = Ordnername).
`wings.json` beschreibt das Projekt. `wings dev`: App mit `WINGS_DEV_FRONTEND`, beobachtet Shared (→ Typen neu,
Neubau, Neustart) und Host-Quellen (→ Neubau, Neustart); Ctrl-C beendet auch die App. `wings build`: Release.
Ende-zu-Ende: `Scripts/test-cli.sh` (Workflow `cli.yml`, pfadgefiltert, ohne Release-Build; macOS und Windows).
**CLI als fertiges Programm (#77):** `Scripts/package-cli.sh` baut `wings` als einzelne Datei nach `dist/cli/` (macOS universal,
Linux/Windows mit statischer Swift-Laufzeit) und probiert sie aus; `release.yml` hängt sie bei einem Tag an einen
Release-Entwurf. Ressourcen der CLI deshalb mit `.embedInCode`, nie `Bundle.module` (das Bundle fehlt nach der Installation).
**CLI unter Windows (#58):** `run` sucht Programme selbst über `PATH`/`PATHEXT` (kein `/usr/bin/env`; `.cmd` wie
`npm.cmd` startet `CreateProcess` über cmd.exe), `.exe`-Namen und native Pfade (`HostSystem`). `wings dev/build/bundle`
legen `WebView2Loader.dll` neben die exe (`WebView2Loader`: NuGet-Paket per System-`curl.exe`/`tar.exe`, eigenes SHA-256,
Cache `%LOCALAPPDATA%\Wings\webview2-<version>`). Strg-C über `SetConsoleCtrlHandler`. `wings build --debug`: Debug-Build
samt DLL (vor `swift run`). `wings bundle` unter Windows: Ordner `dist/<Name>/` (exe, DLL, `*.resources`), kein Icon/Signieren.
SDK-Version an drei Stellen gleich halten (Unit-Test): `fetch-webview2.ps1`, `WebView2Loader.swift`, `vendor/README.md`.
**Swift-Vorlage (#13 Teil 2):** `--template swift` – Host-Paket (`<Name>Shared` als Bibliotheksprodukt, `Web/` als
Ressource) + `Frontend/`-Paket (ElementaryUI, `WingsClient`, `<Name>Shared` per `path: ".."`) + `.swift-version`.
`wings.json`: `frontend.kind = swift`, `package`, `product`, kein `types`. `WasmFrontend` (CLI) baut wie das
Beispiel-Skript (PackageToJS, WASI-Shim per `npm pack`, atomarer Tausch), prüft swiftly/Toolchain/SDK.
`wings dev`: Frontend ohne `wasm-opt` (Änderung → sichtbar ≈4 s; erster Build ≈3 min), `wings build`: optimiert.
Beide Vorlagen teilen API, DOM-IDs und Seiten-Spec. Lokal: `Scripts/test-cli.sh --swift` (nicht in CI).
**`wings bundle` (#14):** Release-Build → `dist/<displayName|app>.app`: Programm in `Contents/MacOS`, alle
SwiftPM-`*.bundle` nach `Contents/Resources` (SwiftPMs Zugriff sucht dort zuerst – ohne Anpassung, geprüft mit
umbenanntem `.build`), `Info.plist` aus `bundle` in `wings.json` (identifier, displayName, version, build, icon
.icns/.png → `sips` + `iconutil`, minimumSystemVersion, signIdentity, extraInfo), signiert ad hoc oder mit
`--sign <Identität>` (+ Hardened Runtime, Zeitstempel), danach `codesign --verify --deep --strict`.
Notarisierung offen (Karte 76).

**Frontend-Tests ohne Host (#26):** `JavaScript/wings-mocks.js` setzt ein falsches `wings` mit derselben API wie
`wings-bridge.js` (Paritätstest führt die echte Brücke in `vm` aus): `mockInvoke(map | fn)` (+ `calls`),
`mockEvents(hostListeners)` (+ `emitted`), `emitFromHost`, `openMockStreams`, `clearMocks`. Argumente/Ergebnisse
laufen durch JSON wie in echt. Typisiert über `mockInvoke<WingsCommands>` (Typtests in `Tools/typecheck`).
Die JS-Variante des Beispiels ist so in Node getestet (`JavaScript/test/counter-frontend.test.mjs`).

**TypeScript-Typen (#12):** `swift run wings-typegen <shared-quellen> --output wings.d.ts` liest `@WingsAPI`-
Protokolle (→ `WingsCommands`: Name → args/result), `WingsEvent`-Typen (→ `WingsEvents`, Name aus `static let
name`) und die erreichbaren Structs/Enums (CodingKeys, Raw-Value-Enums, Optionals → `?: T | null`, Date → number,
Data/URL/UUID → string). Kein Makro, weil ein Makro die Felder der Ergebnistypen nicht sieht. `wings` ist dann
global typisiert, `invoke` nur mit bekannten Namen. Prüfen: `Scripts/check-types.sh` (Beispiel-`wings.d.ts`
aktuell? Fixture-Typtests mit `@ts-expect-error`, `checkJs` für `WebJS/app.js`; `tsc` 7.0.2 in `Tools/typecheck`),
läuft in CI. Nach Änderungen an `Shared`: `Scripts/check-types.sh --update`.

**Typisierter Client (#9, Entscheidung 2026-12-14): Frontends bauen mit dem _vollen_ Wasm-SDK.** In Embedded
startet ein Swift-`Task` nicht (Karte 49); was den Rückweg zu Embedded blockiert, sammelt Karte 50.
- Vertrag: Typen in einem Shared-Modul erfüllen `WingsCommand` (`Output`, `name`) bzw. `WingsEvent` (`name`).
- Host: `app.commands.register(Cmd.self) { cmd in … }`, `app.events.listen(Ev.self) { ev in … }`, `app.emit(ev)`.
- Frontend: `Wings.installEventLoop()` vor allem anderen; `try await Wings.invoke(cmd)` (typed throws
  `WingsError(code, message)`), `try await Wings.emit(ev)`, `for await ev in Wings.events(Ev.self)`.
- Werte gehen als JS-Objekte über die Brücke: `JSValueEncoder` (eigener) / `JSValueDecoder` (JavaScriptKit).
- `JSPromise`/`JSValue` sind nicht `Sendable`: JS-Arbeit nur in `nonisolated`-Funktionen, raus nur `Sendable`.
- ElementaryUI: Klick-Handler sind synchron → Arbeit in einen `AsyncStream` geben und in `.task { for await … }`
  abarbeiten (kein `Task {}` im Handler, kein `.task(id:)` für Klicks – das verwirft schnelle Klicks).
- Client-Tests laufen in Wasm unter Node: `Scripts/test-wings-client.sh` (umgeht npm in der Plugin-Sandbox).
- `Scripts/build-elementary-example.sh` baut standardmäßig mit dem vollen SDK; Embedded-Probe:
  `WINGS_WASM_FLAVOR=-embedded Scripts/build-elementary-example.sh`.

**Gemeinsame Typen (#8, Entscheidung 2026-12-14):** Embedded Swift hat kein `Codable` (braucht Existentials).
Das neue Codable (swiftlang/swift-serialization 0.0.1) läuft in Embedded-Wasm nur im Debug-Build (Compiler-Fehler,
behoben erst in Swift 6.5) und verlangt auf dem Host macOS 27 – daher vorerst:
- Shared-Paket ohne Abhängigkeiten, schlichte Structs; `Codable` nur unter `#if !hasFeature(Embedded)` (Host).
- Im Frontend Umwandlung Swift ↔ JS-Objekt über JavaScriptKit (`ConvertibleToJSValue`/`ConstructibleFromJSValue`)
  – die Brücke macht daraus JSON. Feldnamen = Codable-JSON des Hosts (Unit-Test im Shared-Paket + Seiten-Spec).
- Umstieg auf `@CommonCodable`, sobald Swift 6.5 mit Wasm-SDK da ist und swift-serialization#7 (Plattformen) gelöst
  ist (Karten 46/47). Bis dahin nichts in die Typen legen, was den Umstieg erschwert.

Benchmarks gegen Tauri (#25): `Scripts/run-benchmarks.sh --tauri <dir>` (hyperfine 2, Tauri lokal gebaut,
Werte in docs/BENCHMARKS.md). Stand: Wings gleich schnell bis 7 % schneller, Binärdatei 675 KB statt 3,3 MB,
App-Prozess ~20 % weniger RSS. Nicht im CI (Minuten).

Größen (ohne Debug-Infos): reine Standardbibliothek 5,7 MB, `FoundationEssentials` 12 MB (3,5 MB gzip),
`Foundation` 51 MB (18 MB gzip, ICU-Daten), Embedded Swift 44 KB. **Frontends nie mit `import Foundation`.**

## Fallstricke

- Aus einem Hintergrundprozess gestartet, holt macOS das Fenster nicht nach vorn (Stage Manager zeigt nur
  ein Vorschaubild; `screencapture -l` liefert dann ~87×107 px). Zum Prüfen die Seiten-Tests verwenden.
- In `main.swift` werden globale Konstanten der Reihe nach initialisiert: eine weiter unten deklarierte
  Konstante ist beim Zugriff von oben noch leer (ein Test-Skript lief so leer). Daher `static let`.
- `window.open` ohne Nutzergeste blockiert WebKit, bevor ein Delegate gefragt wird; in Specs daher ein
  Link mit `target="_blank"`. `file://`-Navigation aus `wings://` verwirft WebKit ebenfalls selbst.
- Mehrere `location`-Zuweisungen direkt hintereinander: nur die letzte erreicht den Navigation-Delegate.
- Eine Spec, die auf ein nie erfüllbares Promise wartet, hängt nicht: WebKit verwirft den
  `callAsyncJavaScript`-Aufruf nach ~3 s („no longer reachable“), der Läufer meldet das als Spec-Fehler.
- Vite legt seinen Cache sonst als `.vite/` im Root an – beim Demo-Frontend landete er so in den
  SwiftPM-Ressourcen. Deshalb `cacheDir` in `vite.config.js`.
- Synthetisiertes `Decodable` ignoriert Standardwerte (`var x: Int = 200` → fehlt der Schlüssel, scheitert
  das Dekodieren). Optionale Argumente als Optional deklarieren.
- WebKit reicht **Blob-Bodies** an eigene Schemes nicht weiter (`httpBody` und Stream leer, egal wie groß);
  ArrayBuffer/typed arrays/Strings kommen an (64 MB getestet). `invokeBinary` wandelt Blobs daher vorher um.
- `performance.now()` ist in WebKit auf 1 ms gerundet: für Messungen Serien von Aufrufen timen.
- SwiftPM-Plugins laufen in einer Sandbox und dürfen nur ins Paket (und nach /tmp) schreiben – Ziel außerhalb
  mit `--allow-writing-to-directory` freigeben.
- `Package.resolved` ist per `.gitignore` ausgeschlossen; Beispiele mit externen Abhängigkeiten brauchen eine
  `!`-Ausnahme.
- `FileManager.homeDirectoryForCurrentUser` ignoriert `$HOME`; wer `HOME` umbiegen können soll (Tests,
  Benchmarks), liest zuerst `ProcessInfo.processInfo.environment["HOME"]`.
- hyperfine 2 startet Befehle ohne Shell (`VAR=… cmd` geht nicht, `--env` oder Variable für hyperfine setzen)
  und hat ein neues JSON-Schema (`results[].measurements[].time_wall_clock.value`, `memory_peak_resident`).
- SwiftPM kopiert Ressourcen ins Bundle; eine laufende App sieht Änderungen im Quellordner nicht → Dev-Modus
  `WINGS_DEV_FRONTEND`. Für Wasm-Debug-Builds (`-c debug`) ist der Build *langsamer* als Release (41 s vs. 2 s).
- Eine App, die im Hintergrund startet (Testprozess), bekommt kein Key-Fenster – `keyWindow` fällt auf das
  vorderste Fenster zurück.
- Glibcs `stdout` ist eine veränderliche C-Globale: Swift 6 verweigert den Zugriff (auch mit
  `@preconcurrency import Glibc` oder `nonisolated(unsafe)`) → `CWingsSupport`.
- Foundation unter Linux hängt an `URL(fileURLWithPath:)` vorhandener Ordner ein „/“ an, macOS nicht.
- Linux lokal: `Scripts/linux/run.sh <befehl>` (Apple `container`, Image aus `Scripts/linux/Dockerfile`:
  Swift 6.4.3 + WebKitGTK 6.0 + Xvfb; `.build-linux` über `/src/.build` gemountet). Seiten-Tests:
  `Scripts/linux/run.sh Scripts/linux/page-tests.sh [spec…]`, Beispiele: `Scripts/linux/example-page-tests.sh <beispiel>`.
  `container run` braucht `--init`: `xvfb-run` als Prozess 1 kann sonst ewig warten. Laufende Container nur gezielt per ID stoppen.
  Hängt jeder Start bei „Starting container“ (auch `alpine`): Ein früherer Container steckt in `open()` auf einem Mount
  vom externen Volume (`sample <pid von container-runtime-linux>` zeigt es) und blockiert den Dienst. Diesen einen Helfer
  beenden und eine Kopie des Repos auf der internen Platte mounten.
- **Linux-Host:** Swifts Main-Actor läuft über die Dispatch-Hauptqueue; GTK hat seine eigene GLib-Schleife →
  `wings_gtk_attach_main_queue` hängt das eventfd der Queue als GLib-Quelle ein (sonst laufen `@MainActor`-Tasks nie).
  Transport `.fetch` (WebKitGTKs Message-Handler nennt keinen Frame/keine Herkunft, Karte 81); `decide-policy`
  kennt keinen Frame → alles als Hauptframe, fremde iframes stoppt die CSP. WebKitGTK blockiert Popups aus
  Skripten → `javascript-can-open-windows-automatically` an (wie WKWebView: Policy entscheidet). Kein Key-Fenster
  ohne Window-Manager (Xvfb) → `frontWindow` merkt das zuletzt geöffnete/fokussierte. Titelleisten-Stile gibt es
  nicht (Standardleiste), `transparent` nur als Web-View-Hintergrund. Container: kein Bubblewrap-Sandbox und kein
  A11y-Bus → `page-tests.sh` setzt `WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS`, `GTK_A11Y=none` (nur für Tests).
- **Windows-Host (#18):** nur über CI (`windows.yml`, `windows-2022`: VS 2022 wie swift.org verlangt; VS 2026s STL
  will Clang 22 → zusätzlich `_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH`). Swifts Hauptqueue läuft im Win32-Loop über
  `MsgWaitForMultipleObjectsEx` auf `_dispatch_get_main_queue_handle_4CF`. Eigenes Scheme per
  `CoreWebView2CustomSchemeRegistration` (secure, Authority, Origins `*` – der Host prüft `Origin` selbst) +
  `WebResourceRequested` mit Deferral. WebView2 fügt Dokumentstart-Skripte auch in iframes ein → Bridge-Script bricht
  in iframes ab. Code aus `ExecuteScript` (Seiten-Specs) ist von der CSP ausgenommen → `csp.js` prüft `eval` nach
  `await sleep(0)`. Abgebrochene iframe-Navigationen zeigen Chromiums Fehlerseite (fremde Herkunft). Edit-Kürzel
  (Strg+C …) behandelt WebView2 selbst, eigene Kürzel über `AcceleratorKeyPressed`. Bearbeiten-Menü per DevTools-Protokoll (`Input.dispatchKeyEvent` mit `commands`):
  `document.execCommand("paste")` aus einem Skript darf in Chromium die Zwischenablage nicht lesen (#56). Iterieren ohne PR (sonst läuft die
  macOS-CI mit): `windows.yml` vorübergehend auf Pushes des Branches auslösen, vor dem PR zurücknehmen.
- Callbacks aus C von fremden Threads (Windows-Dialoge) als Top-Level-Funktionen schreiben: ein Closure in einer
  `@MainActor`-Methode erbt die Isolation, Swift 6 bricht beim Aufruf von einem anderen Thread ab (`0xC000001D`, #71).
  `host.answerDialogs` umgeht den nativen Weg; `Tests/PageSpecs/dialogs.js` geht ihn wirklich.
- WebKits Hilfsprozesse erben stdout des Kindprozesses: der Seiten-Testläufer liest nur bis zur Ergebniszeile,
  nicht bis EOF (sonst hängt er unter Linux).
- Ohne `NSApp.mainMenu` (mit Bearbeiten-Menü) erreichen ⌘C/⌘V/⌘A die Web-View nicht.
- macOS-Dateisystem unterscheidet keine Groß-/Kleinschreibung: ein Target `wings` neben `Wings` landet im
  selben Ordner (`Sources/wings` = `Sources/Wings`).
- WebKits `didFinish` kann vor dem `load`-Event kommen (`readyState` noch `interactive`, Module noch nicht
  ausgeführt). Der Seiten-Testläufer wartet deshalb auf `complete`; `WingsApp.onLoad` tut es nicht.
- SwiftPM lädt über eine Git-URL nur das Paket an der Repo-Wurzel, nicht aus Unterordnern → `WingsClient` ist ein
  Produkt des Haupt-Pakets (Abhängigkeiten mit `condition: .when(platforms: [.wasi])`).
- `eventually()` im Seiten-Testläufer wertet `null` als „noch nicht“ (DOM-Abfragen auf später gerenderte Elemente).
- Release-Builds kompilieren swift-syntax (keine Prebuilts): erster `wings build` ~2 min.
- Node 22: `node --test <ordner>` geht nicht, Glob angeben (`'test/*.test.mjs'`).
- TypeScript: Interfaces (wie die erzeugten `WingsCommands`) erfüllen keine `Record<string, …>`-Bedingung
  (fehlende Indexsignatur) – Bedingungen über die eigenen Schlüssel formulieren (`{ [K in keyof C]: … }`).
- Payloads gehen als JSON-String über die Brücke (`arguments` ist ein String), damit Swift exakt das
  dekodiert, was `JSON.stringify` erzeugt hat, statt WebKits Objekt-Bridging.

## Konventionen

- Code, Kommentare, README, **Commit-Messages und PRs (Titel, Beschreibung, Kommentare): Englisch, ausnahmslos.**
  Roadmap, Doku unter `docs/`, Karten/Issues: Deutsch.
- Auffälligkeiten (Eigenheiten, ungetestete Stellen, Risiken, offene Fragen) sofort als Backlog-Karte
  „Auffälligkeit: …“ auf dem Board festhalten (Beobachtung / Wo / Vorschlag).
- Swift Testing (`@Test`, `#expect`), keine XCTest.
- Jede Änderung an Brücke, Schema oder Sicherheit: Unit-Test **und** ein Fall im Seiten-Testläufer.
