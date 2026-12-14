# Tauri – Aufbau und Tests (Analyse für Wings)

Quelle: `github.com/tauri-apps/tauri`, Stand `f5702ed` (13.12.2026), gelesen im Quellcode.
Pfade unten beziehen sich auf dieses Repo.

## Aufbau in einem Satz

`tao` (Fenster) + `wry` (System-Webview) hinter einem **Runtime-Trait** (`crates/tauri-runtime`), darauf
der Kern (`crates/tauri`): IPC mit `#[tauri::command]`, Events, Channels, eigene URL-Schemata,
Rechte (ACL/Capabilities), Plugins; dazu CLI, Bundler, Codegen und Makros als eigene Crates.

Für Wings wichtig: **Das Runtime-Trait ist der Schlüssel zur Testbarkeit.** Es gibt eine echte
Implementierung (`tauri-runtime-wry`) und eine `MockRuntime` für Tests.

## Wie Tauri testet

### 1. Mock-Runtime und IPC-Helfer (`crates/tauri/src/test/`)
- `MockRuntime` (~1450 Zeilen) implementiert Fenster/Webview/Event-Loop ohne echtes UI.
- `mock_builder()`, `mock_context(noop_assets())`, `mock_app()` bauen eine vollständige App ohne Fenster.
- `get_ipc_response(&webview, InvokeRequest{cmd, url, body, headers, invoke_key, …})` und
  `assert_ipc_response(…, Ok("pong"))` schicken eine IPC-Nachricht **inklusive Herkunfts-URL** durch den
  echten Dispatch-Pfad und prüfen die Antwort.
- Feste Test-Konstante `INVOKE_KEY`: Jede Seite bekommt einen geheimen Schlüssel injiziert; IPC ohne
  passenden Schlüssel wird abgelehnt (`webview/mod.rs`: `request.invoke_key != expected`).

### 2. Sicherheits-Unit-Tests direkt neben dem Code (`#[cfg(test)]`)
- `webview/mod.rs`
  - `remote_origin_blocked_for_custom_commands_without_app_manifest`: Command von `https://evil.com`
    abgelehnt, von `tauri://localhost` nicht (und die Fehlermeldung unterscheidet sich).
  - `windows_custom_protocol_rejects_spoofed_domain`: `http://myproto.localhost/` lokal;
    `https://myproto.localhost/`, `http://myproto.evil.com/`, `http://notregistered.localhost/` **nicht**.
  - `created_window_navigation_is_scoped`: `about:blank` und erlaubte Muster ja, `https://evil.com/` nein.
- `ipc/authority.rs`: Glob-Muster für Fenster/Webviews/Remote-Domains, „deny schlägt allow“,
  Deny nur im eigenen Ausführungskontext, Ablehnung abhängig von der Herkunft.
- `protocol/asset.rs`: `multi_range_request` (HTTP-Range mit mehreren Bereichen),
  `empty_path_request` (Regression: leerer Pfad führte zu Panic → jetzt 403).
- `scope/fs.rs`: `path_is_escaped` (Glob-Zeichen im Pfad werden wörtlich genommen), Windows-Wurzeln.
- `event/mod.rs`: `test_illegal_event_name` – Eventnamen nur `[A-Za-z0-9-/:_]`.

### 3. Property-Tests (`ipc/format_callback.rs`, quickcheck)
Beliebige Strings werden in JavaScript-Aufrufe serialisiert; geprüft wird, dass das Ergebnis genau dem
erwarteten, korrekt escapten Aufruf entspricht. Schützt vor Injection über Payloads.

### 4. Lebenszyklus und Nebenläufigkeit
- `ipc/channel.rs`: Channel-IDs pro Webview getrennt, keine Daten nach dem Schließen einer Webview,
  Aufräumen nur der Einträge der geschlossenen Webview.
- `event/listener.rs`: Listener werden beim Schließen entfernt, `once` übersteht wiederholtes Emit,
  `event_no_deadlocks`.
- `assert_send/assert_sync` für zentrale Typen.

### 5. Snapshot-Tests für Rechte (`crates/tests/acl`)
Fixtures je Szenario (`fixtures/capabilities/<name>/cap.toml` + `required-plugins.json`,
Plugin-Rechte als TOML). Der Test löst die Rechte auf und vergleicht das Ergebnis per `insta`
mit gespeicherten Snapshots; plattformabhängige Fälle haben Snapshots je OS.
Szenarien: basic-ping, file-explorer, file-explorer-remote, multiwindow, multiwebview, scope, scope-extended,
platform-specific-permissions.

### 6. Ende-zu-Ende (`packages/api-e2e`)
- WebdriverIO, eine Spec-Datei pro API-Modul, gegen die echte Beispiel-App.
- Helfer `tauri(fn)`: serialisiert eine Funktion, führt sie über die Script-Injektion des Treibers in der
  Seite aus (CSP-frei) und gibt das JSON-Ergebnis zurück. Kein `eval` im App-Code.
- `eventually(...)`: Wiederholen bis eine Bedingung gilt (asynchrone UI-Effekte).
- Jede Spec-Datei bekommt eine frische App-Instanz (Isolation).
- **macOS hat keinen WebDriver für WKWebView** – Tauri nutzt dafür den CrabNebula-Treiber
  (Plugin `tauri-plugin-automation` + kommerzieller Backend-Dienst mit API-Key).
  Linux: `WebKitWebDriver` (webkit2gtk-driver), Windows: `msedgedriver`, Mobile: Appium.

### 7. Frontend-Mocks (`packages/api/src/mocks.ts`)
`mockIPC(cb)`, `mockWindows(...)`, `mockConvertFileSrc(os)`, `clearMocks()` – Frontends lassen sich ohne
Rust-Backend in einem normalen Testrunner testen; `mockIPC` emuliert auch das Event-System.

### 8. Prozess-Tests (`crates/tests/restart`)
Test-Binary bauen, starten, Ausgabe mit Erwartung vergleichen (z. B. Neustart über Symlinks).

### 9. Benchmarks (`bench/`)
Drei Beispiel-Apps: `helloworld`, `cpu_intensive`, `files_transfer`. Gemessen: Ausführungszeit,
Binärgröße, maximaler Speicher (`mprof`), Thread-Anzahl und Syscalls (`strace`). Ergebnisse als JSON in
einem eigenen Repo (`tauri-apps/benchmark_results`), Verlauf über Zeit.

### 10. CI (`.github/workflows`)
Getrennte Workflows: `test-core` (Matrix Windows/Linux/macOS testen, iOS/Android nur bauen; jeweils
`--no-default-features` und `--all-features`), `test-api-e2e`, `bench`, `audit` (Abhängigkeiten),
`fmt`, `lint-rust`, `lint-js`, `check-generated-files`, `supply-chain`. Dazu externe Sicherheitsaudits
(`audits/`, Radically Open Security v1/v2).

## Was Wings übernimmt

| Tauri | Wings | Wann |
|---|---|---|
| Runtime-Trait + `MockRuntime`, `assert_ipc_response` | `InvokeRequest` (Command, Args, **Herkunft**, Frame, Schlüssel) durch einen reinen `Dispatcher`; `MockHost` für App-Tests ohne Fenster | M1 (Kern), M4 (volles Host-Protokoll) |
| Invoke-Key | Pro Seitenladen zufälliger Schlüssel, nur ins Bridge-Script injiziert, bei jedem `invoke` geprüft | M1 #1 |
| Herkunfts- und Spoofing-Tests | Tabelle: `wings://app/` ja; `wings://evil/`, `https://app.wings…`, `http://localhost` (außer Dev-Modus), iframes nein | M1 #1 |
| Navigation-Scope-Test | `about:blank` + eigene Herkunft ja, alles andere → im Browser öffnen | M1 #1 |
| `empty_path_request`, Range-Requests | `AssetResolver`: leerer Pfad, Schema ohne Pfad, kodierte `..`, Symlinks raus aus dem Root; später `Range` für Audio/Video | M1 #1, M1 #4 |
| Eventnamen-Validierung | Gleiche Regel `[A-Za-z0-9-/:_]`, in Swift **und** im Bridge-Script | M1 #3 |
| Property-Tests (quickcheck) | Zufällige Strings (inkl. U+2028/2029, `</script>`, Quotes, Emojis) → `eventScript` in **JavaScriptCore (`JSContext`)** ausführen und Rundreise prüfen | M1 #1/#3 |
| Lebenszyklus-Tests | Streams/Listener beim Schließen aufräumen, IDs pro Fenster | M1 #3, M3 (Fenster) |
| ACL-Snapshots | Capabilities als Fixtures (JSON) + Snapshot der aufgelösten Rechte | sobald Capabilities existieren |
| E2E mit `tauri(fn)` + `eventually` | Eingebauter **Seiten-Testläufer** (`PageTestRunner`, umgesetzt in #24): Spec-Dateien laufen in der echten Webview über `callAsyncJavaScript`, Ergebnis als JSON, frische App pro Spec. Auf macOS ohne WebDriver; Linux/Windows später zusätzlich WebDriver | M1 #5 (CI), M4 |
| `mockIPC` & Co. | `wings-mocks.js`: `mockInvoke`, `mockEvents`, `clearMocks` für Frontend-Tests ohne Host | M3 |
| Benchmarks | Gleiche drei Szenarien; Startzeit, Binärgröße, RSS-Speicher (`/usr/bin/time -l`), IPC-Durchsatz; Vergleich mit Tauri | nach M2 |
| CI-Aufteilung | Workflows `test` (macOS, später Linux), `lint` (swift-format), `selftest`, `bench` | M1 #5 |

Bewusst **nicht** übernommen: kommerzieller macOS-WebDriver; TOML-Rechteformat (Swift-Typen statt
Konfigurationsdateien, siehe Roadmap); Mobile-Ziele vorerst.
