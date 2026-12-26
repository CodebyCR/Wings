# Wings – Roadmap

Ziel: Desktop-Apps mit Web-UI und Swift-Kern, nach dem Tauri-Prinzip (System-Webview, typisierte
Commands). Das Alleinstellungsmerkmal gegenüber Tauri/Wails: **Frontend und Backend in Swift**,
das Frontend als WebAssembly, mit geteilten `Codable`-Typen.

Die Aufgaben stehen als Karten auf dem Board des Projekts in Git Cockpit (und als GitHub-Issues).
Diese Datei erklärt die Reihenfolge und die Entscheidungen dahinter. Kontext für die Arbeit: `CLAUDE.md`,
Teststrategie: `docs/TESTING.md`, Recherche: `docs/research/`.

## Reihenfolge und warum

1. **Fundament (M1)** – Was jede weitere Schicht voraussetzt: Sicherheit der Brücke, Dev-Server-Modus,
   CI. Sicherheit zuerst, weil sich die Brücken-API danach schwer ändern lässt.
2. **Swift-Frontend (M2)** – Das größte Risiko und der eigentliche Grund für das Projekt. Früh prüfen,
   ob ElementaryUI/JavaScriptKit + Swift SDK für Wasm im Alltag tragen (Build-Zeiten, Bundle-Größe,
   Debugging). Wenn nicht, ändert das die Prioritäten für alles Weitere.
3. **Entwicklerkomfort (M3)** – `@Command`-Makro, generierte TypeScript-Typen, CLI und `.app`-Bundling.
   Erst nach M2, weil das Makro auch den Swift-Client im Frontend erzeugen soll.
4. **Plattformübergreifend (M4)** – Host-Protokoll herausziehen, dann Linux (WebKitGTK), dann Windows
   (WebView2). Linux vor Windows: gleiche Engine-Familie (WebKit), einfacher in CI.
5. **Plugins & Release (M5)** – Dialoge, Dateisystem, Tray, Updater, Doku, Beispiel-App, 0.1.

## Leitplanken

- **Core bleibt plattformunabhängig.** `Sources/Wings/Bridge` importiert weder AppKit noch WebKit.
- **Nur registrierte Commands sind erreichbar**, und nur von der eigenen Herkunft (`wings://app`).
  Kein generischer „rufe beliebiges Swift“-Pfad, kein Zugriff aus fremden Seiten oder iframes.
- **Kein mitgelieferter Browser.** Immer die System-Webview; Unterschiede zwischen Engines werden
  dokumentiert statt versteckt.
- **Jede Brücken-Änderung bekommt einen Seiten-Test** (`Tests/PageSpecs`), der echtes Seiten-JavaScript
  ausführt (`WINGS_SELFTEST=1`), nicht nur Unit-Tests.

## Meilensteine

### M1 – Fundament
Reihenfolge innerhalb von M1 (Abhängigkeiten zuerst):

1. #22 Test-Grundlage: `InvokeRequest` + Dispatcher mit Herkunft und Invoke-Key
2. #1 Brücke absichern: Herkunft prüfen, fremde Navigation sperren, CSP
3. #23 Property-Tests für Escaping mit JavaScriptCore
4. #24 Seiten-Testläufer: JS-Specs in der echten Webview
5. #5 CI mit GitHub Actions (führt Unit-, Property- und Seiten-Tests aus)
6. #2 Dev-Modus: Frontend von Dev-Server laden
7. #3 Events JS → Swift und Streams
8. #4 Binärdaten über `wings://ipc/`

**Stand 2026-12-14: M1 erledigt.** Ergebnis der Messung zu #4: binär ab ~256 KB 7–17× schneller als
JSON/Base64 (docs/BENCHMARKS.md).

### M2 – Swift-Frontend mit WebAssembly
- Swift SDK für Wasm einrichten, Toolchain-Versionen festhalten
- Vorlage: ElementaryUI-Frontend, das in den Frontend-Ordner gebaut wird
- Geteilte Typen: ein Target, das für Host und Wasm kompiliert (Codable-Modelle)
- Typisierter Swift-Client im Frontend (`try await Wings.invoke(Greet(name:))`)
- Benchmarks (#25): Start, Größe, Speicher, IPC-Durchsatz – **erledigt:** gegen lokal gebautes Tauri gleich
  schnell bis 7 % schneller, 1/5 der Binärgröße, ~20 % weniger RSS (docs/BENCHMARKS.md)
- Messen: Bundle-Größe, Startzeit, Build-Zeit – Entscheidung, ob der Weg trägt (#10)

**Ergebnis #10 (2026-12-14, Zahlen in docs/BENCHMARKS.md): Swift→Wasm trägt – mit Einschränkungen.**
- Funktional vollständig: Swift-Frontend (ElementaryUI) mit typisierten Aufrufen in beide Richtungen,
  gemeinsame Typen, gleiche Seiten-Specs wie das JS-Frontend.
- Kosten für eine Desktop-App vertretbar: 2 MB gzip werden von Platte geladen, nicht übers Netz; 33 ms App-Start
  liegen unter der Wahrnehmungsschwelle. Embedded (113 KB, 3 ms) ist das Ziel, aber noch blockiert (Karte 50).
- Schwach: Dev-Loop (kalt ~3 min, inkrementell ~8 s, kein Hot Reload), Reibung mit Swift-6-Concurrency,
  junges Ökosystem.

**Empfehlung für die Prioritäten:**
1. JS-Frontends bleiben der Standardweg (Vorlage, Doku, Beispiele); Swift-Frontends sind die gleichwertige
   Option, die Wings von Tauri/Wails unterscheidet – kein Entweder-oder.
2. M3 früh: Dev-Loop für Swift-Frontends (`wings dev`: beobachten, neu bauen, Seite neu laden) – der größte
   Schmerz im Alltag.
3. `@Command`-Makro (#11) erzeugt `WingsCommand`-Typen und TypeScript-Typen aus derselben Quelle – bedient beide Wege.
4. Embedded erneut prüfen, sobald Swift 6.5 mit Wasm-SDK erscheint (Karte 50, `Scripts/measure-frontends.sh`).

### M3 – Entwicklerkomfort
- **Dev-Loop für Swift-Frontends (#43, erledigt):** `WINGS_DEV_FRONTEND` + `Scripts/dev-elementary-example.sh`,
  Speichern → sichtbar ≈3 s (vorher ≈8–11 s bzw. manuell). Wandert später in `wings dev` (#13).
- `@Command`-Makro für Funktionen, `@Commands` für Typen → **umgesetzt als `@WingsAPI` (#11):** API als Protokoll
  im Shared-Modul; erzeugt Command-Typen, Host-Registrierung und Swift-Client aus einer Quelle
- `wings-mocks.js` zum Testen von Frontends ohne Host (#26) → **erledigt:** gleiche API wie die Brücke
  (Paritätstest), typisiert mit den erzeugten Typen, JS-Variante des Beispiels in Node getestet
- TypeScript-Typen (`wings.d.ts`) aus den Command-Signaturen generieren → **erledigt (#12):** `wings-typegen` liest
  das Shared-Modul (dieselbe Quelle wie `@WingsAPI`), geprüft mit `tsc`
- CLI `wings`: `new`, `dev`, `build` → **erledigt (#13):** `new` mit JS- oder Swift-Vorlage (ElementaryUI +
  WingsClient), `dev` (Live Reload, bei Swift-Frontends Wasm-Neubau in ≈3 s), `types`, `build`
- `.app`-Bundling (Info.plist, Icon, Signieren; Notarisierung später) → **erledigt (#14):** `wings bundle`
- Mehrere Fenster, Fensteroptionen (Titelleiste, Mindestgröße, Transparenz), Menüs → **erledigt (#15)**

**Stand 2026-12-14: M3 erledigt.**

### M4 – Plattformübergreifend
- Host-Protokoll aus dem macOS-Host herausziehen → **erledigt (#16)**: `Platform`/`PlatformWindow`, neutraler
  `WingsApp`/`WingsWindow`/`AppScheme`, Transport austauschbar (`.message` auf macOS, `.fetch` für Linux/Windows –
  „fetch überall“ verworfen: auf macOS 2,3× langsamer, siehe docs/BENCHMARKS.md); Kern baut und testet unter Linux (CI)
- Linux-Host mit WebKitGTK (inkl. CI im Container) → **erledigt (#17)**: GTK 4 + WebKitGTK 6.0, Transport fetch,
  Menüs (GMenu), alle 43 Seiten-Specs grün unter Xvfb (lokal Apple `container`, CI `linux.yml`)
- Windows-Host mit WebView2 → **erledigt als Spike (#18)**: Win32 + WebView2 über eine C++-Schicht, Transport fetch,
  Menüs; Seiten-Specs grün auf dem GitHub-Runner (`grayscale` der Demo noch ohne Bildbibliothek). Am 17.12.2026 auf
  Windows 11 (Build 26100) geprüft: alle Specs grün, Fenster, Menüs und Kürzel von Hand ok; Offenes auf Karte 112.

**Stand 2026-12-15: M4 erledigt (macOS, Linux, Windows).**

### M5 – Plugins & Release
- Plugins: Dialoge, Dateisystem (auf erlaubte Ordner begrenzt), Zwischenablage, Benachrichtigungen, Tray
  (macOS/Windows) → **erledigt (#19)**; Tray unter Linux bewusst nicht (GTK 4 hat keins)
- Updater → **erledigt für macOS (#20)**: eigener signierter Feed statt Sparkle (keine Abhängigkeit, später auch für Windows);
  offen: Windows
- Doku-Seite (DocC, `Scripts/build-docs.sh`) und Beispiel-App (`Examples/MarkdownViewer`) → **erledigt (#21)**
- Release 0.1: vorbereitet, Ablauf in `docs/RELEASING.md`; CLI über Homebrew (`CodebyCR/homebrew-tap`) und apt (`CodebyCR/apt`) → **erledigt**; offen: winget (#77)
