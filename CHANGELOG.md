# Changelog

Versions follow [Semantic Versioning](https://semver.org). Until 1.0 a minor version (0.2) may change the API.

## 0.1.3 – 2027-01-02

- **Fixed**: on Windows, if the newest Visual Studio instance has no C++ tools, `wings dev`, `build` and `bundle`
  also work outside the Visual Studio environment; `wings` loads it from an instance that has them.
- **Changed**: on Windows, `wings dev` and `build` say that Swift frontends can't be built there yet, instead of
  asking for swiftly.

## 0.1.2 – 2026-12-30

- **Added**: the example `Fractals`, written entirely in Swift, and a Swift page for the example `MarkdownViewer`.
- **Added**: install the `wings` command line with Homebrew: `brew install codebycr/tap/wings`.
- **Added**: an [apt repository](https://github.com/CodebyCR/apt) for Debian and Ubuntu with the `wings` command line.
- **Fixed**: page tests on Windows find the specs in a folder given with `..` (`WINGS_PAGE_TESTS=../PageSpecs`).
- **Fixed**: notifications on Windows are toasts and stay in the notification center. Wings names the program for
  them under `HKCU\Software\Classes\AppUserModelId`.
- **Known issue**: on Windows, if the newest Visual Studio instance has no C++ tools, the 0.1.1 fix is only enough in
  the Visual Studio environment (`vcvars64.bat`).

## 0.1.1 – 2026-12-24

- **Added**: ready-made `wings` programs for macOS, Linux and Windows, attached to the release.
- **Fixed**: `wings dev`, `build` and `bundle` work on Windows when the newest Visual Studio instance has no C++ tools (SQL Server Management Studio).
- **Changed**: the Web Inspector is off by default in release builds. Pass `developerTools: true` in `WindowOptions` to keep it.

## 0.1.0 – 2026-12-23

The first release.

- **Hosts**: macOS (WKWebView), Linux (GTK 4, WebKitGTK 6.0) and Windows (WebView2, early).
- **Bridge**: typed commands, events in both directions, streams, binary data.
- **`@WingsAPI`**: one protocol generates the registration, a typed Swift client and TypeScript types.
- **Windows and menus**: several windows with their own limits (`Capabilities`), menus, a tray icon on macOS and Windows.
- **Plugins**: files, dialogs, clipboard, notifications.
- **`wings` command line**: `new`, `dev`, `types`, `build`, `bundle`; `update-key` and `release` for updates.
- **`WingsUpdater`**: signed updates for downloaded apps on macOS.
- **Frontends in Swift**: compiled to WebAssembly, with a typed client.
- **Testing**: page specs in the real web view, `wings-mocks.js` without the app.

Known gaps: no Linux package or Windows installer, no notarization, no updates on Windows, no tray on Linux.
Notifications on Windows 11 usually disappear without staying in the notification center.
