# Teststrategie

Abgeleitet aus der Analyse von Tauri ([`research/tauri.md`](research/tauri.md)). Vier Ebenen, von schnell
zu realistisch. Jede Änderung an Brücke, Schema oder Sicherheit braucht Ebene 1 **und** Ebene 3.

## Ebene 1 – Unit-Tests (Swift Testing, `swift test`)
Plattformunabhängiger Kern ohne Fenster:
- `CommandRegistry`: Typen, Fehlercodes (`unknown_command`, `invalid_arguments`, `command_failed`, eigene).
- `BridgeMessage`: Antwortformat, Event-Skripte.
- `AssetResolver`: Pfad-Traversal (auch kodiert), leerer Pfad, Ordner ohne `index.html`, MIME-Typen.
- `Dispatcher` mit `InvokeRequest` inkl. Herkunft, Hauptframe und Invoke-Key (`DispatcherTests`) –
  Tabellen-Tests für erlaubte/abgelehnte Herkünfte (nach Tauris `windows_custom_protocol_rejects_spoofed_domain`),
  Subframes, fehlende/falsche Schlüssel, Prüfung vor der Command-Suche.
- `NavigationPolicy` (`NavigationPolicyTests`, nach Tauris `created_window_navigation_is_scoped`) und
  die Direktiven der Standard-CSP.
- App und Fenster auf einer Fake-Plattform (`WingsAppTests`): Fenster beim Start und gepuffert davor, Labels,
  gleicher Key/eigener Endpunkt je Fenster, Events an alle/eines, Menü-Events ans Key-/vorderste Fenster,
  Meldungen der Webview (geladen, extern, neues Fenster, geschlossen).
- Dateien über `wings://app` (`AppSchemeTests`): Dekodieren des Pfads, `Range` (206/416/ignoriert).
- Rechte pro Fenster (`CapabilitiesTests`): Commands, Streams, Binär-Commands, Events.
- Plugins (`PluginTests`): Pfade auf echten Dateien (`FileScope`: `..`, Symlinks, Nachbarordner), Commands und Dialoge auf der
  Fake-Plattform. Die nativen Dialoge selbst prüft nur unter Windows ein Test
  (`dialogs.js`, #71); auf macOS und Linux nach Änderungen von Hand öffnen. Gleiches gilt für
  Benachrichtigungen (unter Windows zeigt `notifications.js`
  eine echte, ob sie in der Mitteilungszentrale bleibt, prüft kein Test) und das Tray-Menü.
- Updater (`WingsUpdaterTests`): Signatur, Versionen, Feed aus einem Ordner; auf macOS Packen und Ersetzen echter, winziger
  App-Bundles. Neustart und Download über HTTP prüft kein Test: nach Änderungen zwei Versionen mit `wings release` bauen, den
  Ordner mit `python3 -m http.server` ausliefern und die ältere App starten (`http://localhost` ist als Feed erlaubt).
- Aufrufer (`CommandContextTests`): welches Fenster ruft, auf allen vier Wegen.
- Streams über ein Neuladen hinweg (`StreamPageTests`).
- Bridge über fetch (`BridgeOverFetchTests`): Command-Aufruf, Key/Herkunft/Format, Routing, Events in
  Ankunftsreihenfolge, `WINGS_TRANSPORT`.
- **Linux:** Alles bis auf die JavaScriptCore-Tests läuft auch unter Linux (CI `linux.yml`; lokal
  `Scripts/linux/run.sh swift test` mit Apple `container`).
- Events und Streams (`EventsAndStreamsTests`): typisierte Listener, Abmelden, Dekodierfehler, Namensregel;
  Streams bis zum Ende, Abbruch beendet die Sequenz (`onTermination` = cancelled), auch mitten im Warten,
  `cancelAll`, Fehler schließen den Stream, gleichzeitiges `next` → `stream_busy`, Limit; alle Nachrichtenarten
  durchlaufen Herkunfts- und Schlüsselprüfung.

## Ebene 2 – Property-Tests
Zufällige Eingaben statt Einzelfälle, wo Escaping Sicherheit bedeutet:
- Payloads und Eventnamen → erzeugtes JavaScript in `JSContext` (JavaScriptCore) ausführen, Wert
  zurücklesen, Gleichheit prüfen. Pflicht-Zeichen: `"`, `\`, `'`, U+2028/U+2029, `</script>`, NUL, Emoji.
- Kein Zusatz-Framework nötig: eigener Generator mit festem Seed (reproduzierbar), Seed im Fehlertext.
- Umgesetzt in `EscapingPropertyTests` (je 500 Fälle, SplitMix64): Eventnamen-Regel in JS (Bridge-Script)
  und Swift (`EventName`) entscheiden gleich; `eventScript` (Name + strukturierte
  Payload, String-Payload skalargenau), Antwortformat (`ok`/`error` per `JSON.parse`), Invoke-Key im
  Bridge-Script (kommt unverändert in `postMessage` an, nicht über `window.wings` lesbar).
- Anderer Seed: `WINGS_PROPERTY_SEED=123 swift test --filter Escaping`. Gegenprobe: ein absichtlich
  unescapter Eventname fällt sofort mit Seed und Fallnummer auf.

## Ebene 3 – Seiten-Tests in der echten Webview
macOS bietet keinen WebDriver für WKWebView. Deshalb läuft der Test **in** der App:
Seiten-Testläufer (`PageTestRunner`), in jede Wings-App über `WingsApp.run()` eingebaut:

```sh
WINGS_SELFTEST=1 swift run WingsDemo                       # alle Specs in Tests/PageSpecs
WINGS_PAGE_TESTS=Tests/PageSpecs/csp.js swift run WingsDemo # einzelne Dateien/Ordner, kommagetrennt
WINGS_PAGE_REPORT=report.json WINGS_PAGE_TIMEOUT=30 …      # JSON-Bericht, Sekunden pro Spec
WINGS_TRANSPORT=fetch WINGS_SELFTEST=1 swift run WingsDemo # dieselben Specs über fetch (wie Linux/Windows)
Scripts/linux/run.sh Scripts/linux/page-tests.sh           # alle Specs unter Linux (WebKitGTK, Xvfb)
Scripts/linux/run.sh Scripts/linux/example-page-tests.sh fractals # Beispiele: counter|viewer|viewer-js|fractals
```

Unter Linux laufen alle Specs in WebKitGTK unter Xvfb, unter Windows in WebView2 auf dem GitHub-Runner
(`windows.yml`; lokal: `Scripts/windows/fetch-webview2.ps1 -Copy .build/debug`, dann
`$env:WINGS_SELFTEST=1; .build/debug/WingsDemo.exe`). `host.platform` („macos“, „linux“, „windows“) trennt
Prüfungen, die nur ein Toolkit kann (Titelleisten-Stile gibt es nur auf macOS).

Die in Swift geschriebenen Seiten der Beispiele prüft der Workflow `swift-pages.yml` unter Linux und Windows. Er startet von
Hand (Actions → Swift pages → Run workflow) oder wenn ein PR ihn oder seine Skripte ändert. Lokal vorher bauen:
`Scripts/build-wasm-frontend.sh counter|viewer|fractals`; eine auf macOS gebaute Seite genügt. Unter Windows:
`Scripts/windows/example-page-tests.ps1 <beispiel>`.

- **Frische App pro Spec:** Der Läufer startet die App je Spec als Kindprozess (`WINGS_PAGE_SPEC=<datei>`),
  Zeitlimit pro Spec (Standard 30 s, danach `terminate`/`SIGKILL`), Exit-Code 0 nur wenn alles grün.
- **Spec-Format:** einfaches JavaScript, läuft als Rumpf einer async-Funktion in der Seite
  (`callAsyncJavaScript`, nicht von der CSP betroffen). Helfer: `test(name, fn, {timeout})` (Standard 10 s),
  `expect(label, actual, expected)`, `assert`, `rejects(promise)`, `eventually(fn, {timeout, interval})`,
  `sleep`, `host.openedExternally()` (im Test aufgezeichnete Links statt Browser), `host.devMode`,
  `host.windows()`, `host.evaluateIn(label, script)`, `host.focus(label)`, `host.menus()`, `host.performMenu("Menü/Eintrag")`,
  `host.answerDialogs({ paths: ["$notes/a.md"] }, { ok: true }, {})` (Antworten der nächsten Dialoge; ohne: abgebrochen).
  `{ native: true }` zeigt den echten Dialog, `host.closeDialog(ok)` drückt darin OK oder Abbrechen (nur Windows).
  Überspringen: `test(name, fn, { skip: "Grund" })` – zählt im Bericht als `skipped`, nicht als bestanden.
- **Dev-Modus:** dieselben Specs mit `WINGS_DEV_URL=http://localhost:5173` gegen Vite; `csp.js` überspringt
  sich dort (Stand #2: 10 bestanden, 3 übersprungen).
- **Specs heute:** `plugins.js` (Dateien, Dialoge, Zwischenablage), `dialogs.js` (native Windows-Dialoge), `assets.js` (Range-Anfragen), `bridge.js` (Rundreisen, Fehlercodes, Events, API), `security.js` (Invoke-Key, iframes,
  Navigation), `csp.js` (`eval`, Inline-Skripte, Violation-Event), `events.js` (JS → Swift, Namensregel),
  `binary.js` (alle Body-Arten, 32 MB, Bild verarbeiten, Fehlercodes, Schlüssel), Reihenfolge von 200 schnellen Events in `events.js`,
  `windows.js` (Fenster öffnen mit Optionen, gezielte und Broadcast-Events, Menüs und Kürzel, Menü-Events ans
  vorderste Fenster, Copy/Paste über das Bearbeiten-Menü, Links mit `target="_blank"`, Transparenz, Schließen), `streams.js` (bis zum Ende, `break`/Exception schließen in Swift – geprüft mit `host.openStreams()`,
  Fehler mittendrin und beim Start, parallel, `next()` ohne `await`).
- **Neuladen** beendet den Spec-Kontext, deshalb lädt `windows.js` das **zweite** Fenster neu und prüft Streams
  (`host.openStreams(label)`) und Bridge von außen. Abbruch per `FinalizationRegistry`: GC lässt sich in der Webview
  nicht erzwingen, darum läuft das echte Bridge-Script in Node mit `--expose-gc` (`JavaScript/test/wings-bridge.test.mjs`).
- Fehler ohne Ergebnis werden als Spec-Fehler gemeldet: Syntaxfehler, Absturz, Zeitlimit, Spec ohne Tests,
  ein nie erfüllbares Promise (WebKit verwirft den Aufruf nach ~3 s).
- Fensterlose Teile (Spec-Suche, Ergebniszeile, Bericht) in `PageTestRunnerTests`; `wings://ipc` (CORS,
  Herkunft, Schlüssel, Statuscodes) in `BinaryIPCTests`.
- In CI (`.github/workflows/ci.yml`) auf `macos-26`; Bericht als Artefakt `page-test-report`.
  Lokal derselbe Workflow mit `act` (Befehl in CLAUDE.md).
- Später (M4): auf Linux/Windows dieselben Specs zusätzlich über WebDriver
  (`WebKitWebDriver` bzw. `msedgedriver`).

## Ebene 4 – Benchmarks
Gegen Tauri: `Scripts/run-benchmarks.sh` (Tauris drei Szenarien nachgebaut in `Benchmarks/`, hyperfine wie Tauri,
JSON in `Benchmarks/results/`). Erste Messung (IPC-Durchsatz binär vs. JSON/Base64) in [`BENCHMARKS.md`](BENCHMARKS.md), Spec in
`Tests/PageBenchmarks` (nicht in der Standard-Suite, Release-Build). Tests dürfen Werte zurückgeben; sie
erscheinen im Bericht als `result`. Geplant (nach M2, #25):
Szenarien wie bei Tauri: `helloworld`, `cpu_intensive`, `files_transfer`. Messen: Startzeit bis
`didFinish`, Binärgröße, maximaler RSS (`/usr/bin/time -l`), IPC-Rundreisen pro Sekunde, Durchsatz
großer Payloads (JSON vs. `wings://ipc/`). Ergebnisse als JSON versionieren, Vergleich mit Tauri.

## Wasm-Toolchain (M2)
`Scripts/wasm-check.sh` baut `Examples/WasmProbe` mit dem Swift SDK für WebAssembly und führt es unter der
WASI-Laufzeit von Node aus (`Scripts/run-wasi.mjs`): Codable-Rundreise, async, Unicode. Workflow `wasm.yml`
installiert Toolchain (swiftly, `.swift-version`) und SDK (`Scripts/wasm-sdk.env`), mit Cache. Nur von Hand
(Input `example`) baut er zusätzlich das ElementaryUI-Beispiel und führt `Examples/ElementaryCounter/PageSpecs`
in der echten Webview aus (Swift-Frontend lädt von `wings://app`, Klicks ändern Swift-State, Brücke und CSP
aktiv). Lokal: `Scripts/build-elementary-example.sh`, dann im Host `WINGS_PAGE_TESTS=../PageSpecs swift run`.

## `@WingsAPI`
`WingsAPIMacroTests` (Expansion und Diagnosen, `SwiftSyntaxMacrosGenericTestSupport` unter Swift Testing) und
`WingsAPITests` (echtes Protokoll, Registrierung an der `CommandRegistry`, erzeugter `Client` über JSON wie die
Brücke, JS-Aufruf per Name, Fehlercodes). Ende-zu-Ende im ElementaryCounter-Beispiel (`CounterAPI`).

## TypeScript-Typen
`TypeScriptGeneratorTests` (Fixture `Tests/TypeScriptFixtures/NotesShared`, nur erreichbare Typen, Warnungen) und
`Scripts/check-types.sh` (in CI): Beispiel-`wings.d.ts` aktuell, `tsc` über `Tools/typecheck/notes.type-test.ts`
(korrekte Nutzung kompiliert, `@ts-expect-error`-Zeilen müssen scheitern) und `checkJs` über `WebJS/app.js`.

## Live Reload
`DevFrontendTests`: Ordner-Schnappschüsse (neu, geändert, gelöscht), eine Serie von Änderungen ergibt genau ein
Neuladen nach der Entprellung, ohne Änderung keins, Auflösung von `WINGS_DEV_FRONTEND` (nur Debug-Build).
Ende-zu-Ende: `Scripts/dev-elementary-example.sh --measure` (echte Änderung → neue Seite, Zeit wird ausgegeben).

## WingsClient in WebAssembly
`Scripts/test-wings-client.sh` führt die Swift-Tests von `WingsClient` (z. B. `JSValueEncoder`: exaktes JSON in
der echten JS-Engine, Rundreise über `JSValueDecoder`) als Wasm unter Node aus. Typisierte Host-API:
`TypedAPITests`. Ende-zu-Ende: Specs des ElementaryCounter-Beispiels (Fehlercode, Reihenfolge, typisierte
Rückgabe, Host-Event per `Wings.events`).

## CLI (#13)
`WingsCLITests` (Namen, Vorlage ohne offene Platzhalter, GitHub-/Pfad-Abhängigkeit, Mocks-Kopie = Original,
`wings.json`, `types` schreibt nur bei Änderungen) und `Scripts/test-cli.sh` (Workflow `cli.yml`): frisches
Projekt aus der Vorlage → Build → Seiten-Specs in der Webview → `tsc` über `app.js` → Node-Tests ohne Host →
`wings types` aktuell → `wings bundle` + `codesign --verify` + Seiten-Specs aus der `.app` (in CI übersprungen).
`AppBundlerTests`: Info.plist (Standards, Einstellungen, extraInfo), Iconset-Größen, PNG → `.icns`. Swift-Vorlage lokal: `Scripts/test-cli.sh --swift`
(braucht swiftly + Wasm-SDK, kalt ≈5 min). Der Seiten-Testläufer wartet seit #13 auf
`document.readyState === "complete"`, und `eventually()` wertet `null` als „noch nicht da“.

## Frontend-Tests ohne Host (M3, #26)
`JavaScript/wings-mocks.js` nach Tauris `mockIPC`: `mockInvoke(handler)`, `mockEvents()`, `emitFromHost()`,
`clearMocks()`. Tests (`cd JavaScript && npm test`, in CI): Verhalten der Mocks inkl. Parität mit der echten
`wings-bridge.js` (in `vm` ausgeführt), und die JS-Variante des ElementaryCounter in happy-dom gegen einen
gemockten Host – dieselben Abläufe wie die Seiten-Specs. Typen: `Tools/typecheck/mocks.type-test.ts`.

## Konventionen
- Swift Testing (`@Suite`, `@Test`, `#expect`, `#require`), parametrisierte Tests für Tabellen.
- Regressionen bekommen einen benannten Test mit dem Fehlerbild im Namen (wie `empty_path_request`).
- Tests dürfen kein Fenster nach vorn holen müssen; UI-Prüfungen nur über Ebene 3.
