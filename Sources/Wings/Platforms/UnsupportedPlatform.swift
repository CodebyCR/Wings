//
//  UnsupportedPlatform.swift
//  Wings
//
//  Stands in where Wings has no host yet (Linux until #17, Windows until #18), so the shared code
//  builds and its tests run there. Running an app explains the situation and exits.
//

import Foundation

@MainActor
final class UnsupportedPlatform: Platform {
    func run(onLaunch: @escaping @MainActor () -> Void) {
        FileHandle.standardError.write(Data("Wings: no window host for this platform yet (macOS only for now).\n".utf8))
        exit(1)
    }

    func makeWindow(options: WindowOptions, setup: WebViewSetup) -> any PlatformWindow {
        preconditionFailure("Wings has no window host for this platform yet.")
    }

    func installMenus(appName: String, menus: [AppMenu], emit: @escaping @MainActor (String) -> Void) {}
    func openExternally(_ url: URL) {}
    func clipboardText() async -> String? { nil }
    func setClipboardText(_ text: String) {}
    func showNotification(_ notification: AppNotification, appName: String) async throws -> Bool { false }
    func setTray(_ tray: Tray?) -> Bool { false }
    var quitsWithLastWindow = true
    func quit() { exit(0) }
    var bundleName: String? { nil }
    func menuInfo() -> [PageTestRunner.MenuInfo] { [] }
    func performMenuItem(_ path: String) throws {
        throw CommandError(code: "no_menu_item", message: "No menus on this platform yet.")
    }
}
