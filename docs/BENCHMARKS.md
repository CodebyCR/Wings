# Messungen

## IPC: binär (`wings://ipc`) gegen JSON + Base64 (#4)

Rundreise von N Bytes Seite → Swift → Seite, inklusive Kodieren/Dekodieren in JS. Binär:
`wings.invokeBinary("echoBytes", bytes)` → `Blob` → `arrayBuffer()`. JSON: Base64 in JS,
`wings.invoke("echoBase64", { data })`, Base64 zurück. Median aus 3 Serien, je Serie
`min(200, max(3, 16 MB / N))` Aufrufe (WebKit rundet `performance.now()` auf 1 ms).

```sh
WINGS_PAGE_TESTS=Tests/PageBenchmarks swift run -c release WingsDemo
```

Stand 2026-12-14 – Apple M4, macOS 27.2, Swift 6.4.2, Release-Build:

| Größe | binär | JSON + Base64 | Faktor | binär (Rundreise) |
|---|---|---|---|---|
| 16 KB | 0,25 ms | 0,27 ms | 1,1× | 63 MB/s |
| 256 KB | 0,38 ms | 2,78 ms | 7,4× | 667 MB/s |
| 1 MB | 0,88 ms | 11,3 ms | 12,9× | 1,1 GB/s |
| 8 MB | 5,7 ms | 91,7 ms | 16,2× | 1,4 GB/s |
| 32 MB | 22,3 ms | 391 ms | 17,5× | 1,4 GB/s |

Kleine Aufrufe: `invoke` 0,064 ms, `invokeBinary` 0,12 ms (fetch + CORS kosten etwas mehr).

**Folgerung:** Unter ~16 KB ist es egal; ab einigen hundert KB `invokeBinary` verwenden, für
gewöhnliche Commands mit kleinen Daten bleibt `invoke` schneller. 64 MB in einem Aufruf getestet.

## Bridge-Transport: Message-Handler gegen fetch (#16)

Kleine Aufrufe, Seite → Swift → Seite, gleiche Arbeit auf beiden Wegen (Herkunfts- und Key-Prüfung im
`Dispatcher`). Median aus 5 Serien à 1.000 Aufrufen, drei Läufe; parallel: 5.000 gleichzeitige Aufrufe.

```sh
WINGS_PAGE_TESTS=Tests/PageBenchmarks/transport.js swift run -c release WingsDemo
```

Stand 2026-12-14 – Apple M4, macOS 27.2, Release-Build:

| | Message-Handler (`.message`) | fetch `wings://ipc/` (`.fetch`) |
|---|---|---|
| ein Aufruf nach dem anderen | 0,067–0,070 ms | 0,12–0,15 ms |
| parallel | 119.000–132.000/s | ~21.000/s |
| `emit` (geordnet, 5.000 gleichzeitig) | ~44.000/s | ~14.400/s |

Zum Vergleich kostet ein `fetch` einer statischen Datei der eigenen Herkunft 0,115 ms. Die Untergrenze liegt also
im Custom-Scheme-Weg von WebKit, der CORS-Anteil ist klein (~0,03 ms; dank „simple request“ ohne Preflight).

**Folgerung:** Auf macOS bleibt `.message` Standard, `.fetch` ist der Weg für Webviews ohne Nachricht-mit-Antwort
oder ohne Frame-Herkunft (WebView2, ggf. WebKitGTK). Für normale Apps sind beide schnell genug; der Unterschied
zählt erst bei Tausenden Aufrufen oder Events pro Sekunde.

## Swift→Wasm gegen JavaScript: trägt das Swift-Frontend? (#10)

Derselbe Zähler (ElementaryCounter) in drei Varianten. Swift-Varianten mit `wasm-opt` (binaryen 134),
Release-Build, Swift 6.4.3, ElementaryUI 0.10.0, JavaScriptKit 0.65.0. JS- und volle Swift-Variante bestehen
dieselben Seiten-Specs (`Examples/ElementaryCounter/PageSpecs`).

```sh
Scripts/measure-frontends.sh [--build-times] [RUNS]
```

Stand 2026-12-14, Apple M4, macOS 27.2, je 9 frische App-Starts:

| Variante | Größe roh | gzip | brotli | App-Start (Modul → bereit) | kalter Build | inkrementell |
|---|---|---|---|---|---|---|
| Swift, volles SDK (mit WingsClient, wie ausgeliefert) | 5,9 MB | 2,0 MB | 1,5 MB | 33 ms | 196 s | 8 s |
| Swift, Embedded (Zähler ohne Host-Aufrufe) | 346 KB | 113 KB | 93 KB | 3 ms | 182 s | – |
| JavaScript (gleiche Funktion) | 2 KB | 1 KB | <1 KB | 0 ms | – | – |

- **`wasm-opt` ist Pflicht:** Das volle SDK schrumpft damit von 18,5 MB auf 5,9 MB, Embedded von 5,6 MB auf 346 KB.
  ElementaryUIs „kB-Bundles“ gelten nur mit `wasm-opt` und Embedded.
- **Startzeit:** „Navigation → bereit“ schwankt systembedingt zweigeteilt (≈2 oder ≈40 ms vor dem ersten
  eigenen Skript, vermutlich vorgewärmter WebContent-Prozess). Verglichen wird daher die App-Zeit ab Modulstart.
  Das Laden der `.wasm` vor dem Modulstart ist bei Swift (volles SDK) zusätzlich ~40 ms (DOMContentLoaded 44 ms).
- **Build:** Kalt dominiert swift-syntax (Makros von ElementaryUI), danach Sekunden. JS braucht keinen Build.
- **Nicht gemessen:** Speicher (WebContent-Prozess nicht sauber zuzuordnen), IPC-Aufwand aus Swift
  (`JSValueEncoder`/`JSValueDecoder`) – gehört in #25.

### Debugging-Erfahrung (aus der Arbeit an M2)
- **Compilerfehler statt Laufzeitfehler, aber zäh:** Swift 6 lehnt viele naheliegende Muster ab (`JSPromise`/`JSValue`
  nicht `Sendable`, `Task {}` in ElementaryUI-Klick-Handlern). Lösungen existieren (`nonisolated`, `AsyncStream`
  + `.task`), sind aber nicht offensichtlich.
- **Stille Fehler in Embedded:** Ein `Task` startet einfach nicht – kein Fehler, keine Meldung (Karte 49).
- **Laufzeitabstürze nur als Wasm-Stack:** z. B. `$e10NewCodable21GrowableEncodingBytesVwxx` (Endlos-Rekursion,
  Compilerfehler) – mit Funktionsnamen lesbar, aber ohne Quellzeilen. Quellcode-Debugging von Swift im
  Web Inspector wurde nicht geprüft.
- **Dev-Loop:** Kein Hot Reload für Swift; Änderung → ~8 s Build → Seite neu laden. JS mit Vite: sofort.
- **Ökosystem jung:** ElementaryUI 0.10, swift-serialization 0.0.1, Embedded-Async ungeklärt; mehrere Umwege
  (WASI-Shim, Plugin-Sandbox, `Package.resolved`) waren nötig (Karten 39–53).

## Wings gegen Tauri (#25)

Tauris eigene Benchmarks (`bench/tests` in tauri-apps/tauri) als Wings-Apps nachgebaut (`Benchmarks/`): jede
App beendet sich selbst, gemessen wird Start → Ende mit hyperfine, gleiche Parameter wie Tauri
(`--warmup 3 --prepare "sleep 1"`). Tauri lokal gebaut (Commit f5702ed, Tauri 2.13.1 – derselbe Commit wie
Tauris veröffentlichte Ergebnisse), beide auf derselben Maschine.

```sh
Scripts/run-benchmarks.sh [--tauri <ordner mit tauris bench_*-binaries>] [--runs N]   # → Benchmarks/results/<datum>.json
```

Stand 2026-12-14, Apple M4, macOS 27.2, 10 Läufe je App:

| Szenario | Wings | Tauri | |
|---|---|---|---|
| hello_world (Seite lädt, Command beendet die App) | 0,212 s ± 0,004 | 0,227 s ± 0,005 | Wings 7 % schneller |
| cpu_intensive (Web-Worker zählt Primzahlen bis 10⁷) | 1,218 s ± 0,016 | 1,223 s ± 0,019 | gleich (JS-Engine) |
| 3mb_transfer (Command liest 3 MB, rohe Bytes zur Seite) | 0,252 s ± 0,003 | 0,265 s ± 0,006 | Wings 5 % schneller |
| Binärgröße (ausführbare Datei) | 675 KB (+ 1–4 KB Ressourcen) | 3,3 MB | Wings ≈ 1/5 |
| Speicher, Spitzen-RSS des App-Prozesses | 83–89 MB | 104–111 MB | Wings ≈ −20 % |

Wings-spezifisch (`bench_ipc`, Median aus 5 Läufen): Start → `didFinish` 195 ms; `invoke` nacheinander
14.300/s (≈ 70 µs Rundreise), mit 64 gleichzeitig 100.000/s; `emit` 44.000/s (geordnet, siehe Event-Reihenfolge).

Einordnung:
- Beide nutzen dieselbe System-Webview (WKWebView); Unterschiede kommen aus dem Host. Seiten- und JS-Last
  (cpu_intensive) ist erwartungsgemäß gleich.
- Tauris CI baut mit Rust nightly und `-Z build-std` (Binärgröße dort 2,87 MB); hier stabiles Rust 1.100, daher
  3,3 MB. Wings' 675 KB enthalten Wings selbst; Swift-Runtime und Foundation liefert macOS.
- **Speicher ohne WebKit-Hilfsprozesse:** WebContent/Networking/GPU laufen als eigene XPC-Prozesse und sind in
  keiner der beiden Zahlen enthalten (Tauri misst unter macOS gar keinen Speicher).
- Wings' Inline-Skripte stehen wegen der CSP in eigenen Dateien; sonst sind Seiten und Abläufe identisch.
