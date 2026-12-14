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
- Geplant (M1): Eventnamen-Regel (#3).

## Ebene 2 – Property-Tests
Zufällige Eingaben statt Einzelfälle, wo Escaping Sicherheit bedeutet:
- Payloads und Eventnamen → erzeugtes JavaScript in `JSContext` (JavaScriptCore) ausführen, Wert
  zurücklesen, Gleichheit prüfen. Pflicht-Zeichen: `"`, `\`, `'`, U+2028/U+2029, `</script>`, NUL, Emoji.
- Kein Zusatz-Framework nötig: eigener Generator mit festem Seed (reproduzierbar), Seed im Fehlertext.
- Umgesetzt in `EscapingPropertyTests` (je 500 Fälle, SplitMix64): `eventScript` (Name + strukturierte
  Payload, String-Payload skalargenau), Antwortformat (`ok`/`error` per `JSON.parse`), Invoke-Key im
  Bridge-Script (kommt unverändert in `postMessage` an, nicht über `window.wings` lesbar).
- Anderer Seed: `WINGS_PROPERTY_SEED=123 swift test --filter Escaping`. Gegenprobe: ein absichtlich
  unescapter Eventname fällt sofort mit Seed und Fallnummer auf.

## Ebene 3 – Seiten-Tests in der echten Webview
macOS bietet keinen WebDriver für WKWebView. Deshalb läuft der Test **in** der App:
- Heute: `WINGS_SELFTEST=1 swift run WingsDemo` – führt JavaScript in der Seite aus
  (`WingsApp.evaluate`, intern `callAsyncJavaScript`), gibt `SELFTEST OK {json}` aus, Exit-Code 0/1.
  Prüft u. a.: direkte `postMessage`-Aufrufe ohne/mit falschem Invoke-Key, Aufrufe aus einem iframe
  (`forbidden_frame`), fremde iframes bleiben leer, Navigation nach außen landet bei `openExternally`
  (im Test aufgezeichnet statt Browser), CSP blockiert `eval` und Inline-Skripte.
- Ausbau (M1 #5): Spec-Dateien (`Tests/PageSpecs/*.js`), je Spec eine frische App-Instanz,
  Helfer `eventually()` für asynchrone Effekte, JSON-Bericht, Zeitlimit pro Spec. Läuft in CI.
- Später (M4): auf Linux/Windows dieselben Specs zusätzlich über WebDriver
  (`WebKitWebDriver` bzw. `msedgedriver`).

## Ebene 4 – Benchmarks (nach M2)
Szenarien wie bei Tauri: `helloworld`, `cpu_intensive`, `files_transfer`. Messen: Startzeit bis
`didFinish`, Binärgröße, maximaler RSS (`/usr/bin/time -l`), IPC-Rundreisen pro Sekunde, Durchsatz
großer Payloads (JSON vs. `wings://ipc/`). Ergebnisse als JSON versionieren, Vergleich mit Tauri.

## Frontend-Tests (M3)
`wings-mocks.js` nach Tauris `mockIPC`: `mockInvoke(handler)`, `mockEvents()`, `clearMocks()` –
damit lassen sich Frontends im Browser oder in Node testen, ohne Host.

## Konventionen
- Swift Testing (`@Suite`, `@Test`, `#expect`, `#require`), parametrisierte Tests für Tabellen.
- Regressionen bekommen einen benannten Test mit dem Fehlerbild im Namen (wie `empty_path_request`).
- Tests dürfen kein Fenster nach vorn holen müssen; UI-Prüfungen nur über Ebene 3.
