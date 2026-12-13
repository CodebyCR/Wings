# Bestehende Projekte (Recherche, Dezember 2026)

Frage: Gibt es schon ein „Tauri für Swift“? **Nein** – es gibt Bausteine, aber kein Framework, das
Hülle, typisierte Commands, Rechte, Plugins und Bundling verbindet. Versionsangaben stammen aus
Suchergebnissen und Forenbeiträgen, nicht aus jedem Repo einzeln geprüft.

## Swift im Frontend (WebAssembly)
- **ElementaryUI** – SwiftUI-artiges Frontend-Framework auf Embedded Swift + Wasm; `@State`,
  `@Environment`, `@Reactive`; Bundles im kB-Bereich; 0.8 mit Web Components; braucht Swift 6.4;
  als „work in progress“ markiert; erstes Swift-Framework im js-framework-benchmark.
  https://github.com/elementary-swift/elementary-ui ·
  https://forums.swift.org/t/introducing-elementaryui-swift-in-the-browser/83952
- **JavaScriptKit** – Swift↔JS-Interop; **BridgeJS** für typsichere, schnellere Interop (MVP ab 0.44.1,
  0.59 im Sept. 2026). Monatliche Updates: https://forums.swift.org/t/swift-for-wasm-september-2026-updates/89836
- **Swift SDK für WebAssembly** – offiziell seit Swift 6.2.
- **Tokamak** – SwiftUI-kompatibel für Wasm; in aktuellen Quellen nicht mehr sichtbar, wirkt eingeschlafen.

## Native Hülle mit System-Webview
- **SwiftWebview** (zxss702, jakenvac) – Swift-Bindings an die C-Bibliothek `webview`; macOS (WKWebView)
  und Linux (WebKitGTK); Swift-Funktionen an JS bindbar; Windows ungetestet.
  https://github.com/zxss702/SwiftWebview · https://github.com/jakenvac/SwiftWebview
- **Windows-Bindings (RFC)** über WebView2, Swift 6.4, nicht verifiziert:
  https://github.com/webview/webview/issues/1378
- **WKWebViewJavascriptBridge** u. ä. – nur Apple-Plattformen: https://github.com/Lision/WKWebViewJavascriptBridge

## Ohne Web-Stack
- **SwiftCrossUI** – SwiftUI-ähnlich, native Backends (AppKit, GTK, WinUI, Qt), Paketierung via
  Swift Bundler: https://github.com/moreSwift/swift-cross-ui

## Vorbilder in anderen Sprachen
Tauri (Rust), Wails (Go), Electrobun (TypeScript/Bun), Neutralino (JS) – alle mit System-Webview.
Übersicht: https://teamdev.com/mobrowser/blog/top-5-electron-alternatives-in-2026/

## Begriffe richtiggestellt
- **Ultralight** nutzt WebCore (Layout/CSS von WebKit) + JavaScriptCore mit eigenem GPU-Renderer – also
  eine abgespeckte Browser-Engine, nicht „keine“.
- **Tauri** liefert keine Engine mit, sondern nutzt die System-Webview; Electron liefert Chromium mit.
