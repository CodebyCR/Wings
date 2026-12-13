# Wings – Roadmap

Ziel: Desktop-Apps mit Web-UI und Swift-Kern, nach dem Tauri-Prinzip (System-Webview, typisierte
Commands). Das Alleinstellungsmerkmal gegenüber Tauri/Wails: **Frontend und Backend in Swift**,
das Frontend als WebAssembly, mit geteilten `Codable`-Typen.

Die Aufgaben stehen als Karten auf dem Board des Projekts in Git Cockpit (und als GitHub-Issues).
Diese Datei erklärt die Reihenfolge und die Entscheidungen dahinter.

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
- **Jede Brücken-Änderung bekommt einen Selbsttest**, der echtes Seiten-JavaScript ausführt
  (`WINGS_SELFTEST`), nicht nur Unit-Tests.

## Meilensteine

### M1 – Fundament
- Sicherheit der Brücke: Herkunft prüfen, Navigation auf fremde Seiten sperren, CSP-Vorgabe
- Dev-Modus: Frontend von einem Dev-Server (z. B. Vite) laden, Reload bei Änderungen
- Events JS → Swift (`wings.emit`) und Streams (AsyncSequence → JS)
- Binärdaten effizient übertragen (über `wings://ipc/` statt Base64 in JSON)
- CI mit GitHub Actions (macOS: Build, Tests, Selbsttest)

### M2 – Swift-Frontend mit WebAssembly
- Swift SDK für Wasm einrichten, Toolchain-Versionen festhalten
- Vorlage: ElementaryUI-Frontend, das in den Frontend-Ordner gebaut wird
- Geteilte Typen: ein Target, das für Host und Wasm kompiliert (Codable-Modelle)
- Typisierter Swift-Client im Frontend (`try await Wings.invoke(Greet(name:))`)
- Messen: Bundle-Größe, Startzeit, Build-Zeit – Entscheidung, ob der Weg trägt

### M3 – Entwicklerkomfort
- `@Command`-Makro für Funktionen, `@Commands` für Typen
- TypeScript-Typen (`wings.d.ts`) aus den Command-Signaturen generieren
- CLI `wings`: `new`, `dev`, `build`
- `.app`-Bundling (Info.plist, Icon, Signieren; Notarisierung später)
- Mehrere Fenster, Fensteroptionen (Titelleiste, Mindestgröße, Transparenz), Menüs

### M4 – Plattformübergreifend
- Host-Protokoll aus dem macOS-Host herausziehen
- Linux-Host mit WebKitGTK (inkl. CI im Container)
- Windows-Host mit WebView2

### M5 – Plugins & Release
- Plugins: Dialoge, Dateisystem (auf erlaubte Ordner begrenzt), Zwischenablage, Benachrichtigungen, Tray
- Updater
- Doku-Seite und Beispiel-App (z. B. Markdown-Viewer)
- Release 0.1
