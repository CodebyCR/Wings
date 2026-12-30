//
//  WindowsPlatform.swift
//  Wings
//
//  Windows: Win32 windows with Microsoft Edge WebView2 through the C API of CWingsWebView2 (COM stays in
//  C++). The message loop also runs Swift's main queue. Menus come from `StandardMenus`.
//

#if os(Windows)
import CWingsWebView2
import Foundation

@MainActor
final class WindowsPlatform: Platform {
    private(set) var windows: [WindowsWindow] = []
    /// The window most recently activated or opened (a CI session may never give a window focus).
    weak var frontWindow: WindowsWindow?
    private var bar: [AppMenu] = []
    /// Menu command id → action (ids start at 1; 0 means separator in the C API).
    private var trayActions: [Int32: @MainActor () -> Void] = [:]
    private var commands: [Int32: @MainActor () -> Void] = [:]

    func run(onLaunch: @escaping @MainActor () -> Void) {
        var error: UnsafeMutablePointer<CChar>?
        if wings_win_init(WingsApp.scheme, &error) != 0 {
            let message = error.map { String(cString: $0) } ?? "unknown error"
            wings_win_free(error)
            FileHandle.standardError.write(Data("Wings: \(message)\n".utf8))
            return
        }
        wings_win_menus_set_handler(Unmanaged.passUnretained(self).toOpaque()) { context, command in
            let platform = Unmanaged<WindowsPlatform>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated { platform.commands[command]?() }
        }
        onLaunch()
        if windows.isEmpty { return }
        wings_win_run()
    }

    func makeWindow(options: WindowOptions, setup: WebViewSetup) -> any PlatformWindow {
        let window = WindowsWindow(platform: self, options: options, setup: setup)
        windows.append(window)
        frontWindow = window
        return window
    }

    func windowClosed(_ window: WindowsWindow) {
        windows.removeAll { $0 === window }
        if frontWindow === window { frontWindow = windows.last }
    }

    var targetWindow: WindowsWindow? {
        windows.first(where: \.isKey) ?? frontWindow
    }

    func openExternally(_ url: URL) {
        wings_win_open_url(url.absoluteString)
    }

    func clipboardText() async -> String? {
        guard let raw = wings_win_clipboard_read() else { return nil }
        defer { wings_win_free(raw) }
        return String(cString: raw)
    }

    func setClipboardText(_ text: String) {
        wings_win_clipboard_write(text)
    }

    func showNotification(_ notification: AppNotification, appName: String) async throws -> Bool {
        wings_win_notify(appName, notification.title, notification.body ?? "") != 0
    }

    var quitsWithLastWindow = true {
        didSet { wings_win_set_quits_with_last_window(quitsWithLastWindow ? 1 : 0) }
    }

    func setTray(_ tray: Tray?) -> Bool {
        trayActions = [:]
        wings_win_tray_menu_reset()
        guard let tray else {
            wings_win_tray_remove()
            return false
        }
        for item in tray.items {
            guard case .action(let run) = item.kind else {
                wings_win_tray_menu_add("", 0)
                continue
            }
            let id = Int32(trayActions.count + 1)
            trayActions[id] = run
            wings_win_tray_menu_add(item.title, id)
        }
        wings_win_tray_set_handler(Unmanaged.passUnretained(self).toOpaque()) { context, command in
            let platform = Unmanaged<WindowsPlatform>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated { platform.trayActions[command]?() }
        }
        return wings_win_tray_show(tray.icon?.nativePath, tray.tooltip ?? tray.title ?? "") != 0
    }

    func quit() {
        for window in windows { window.close() }
        wings_win_quit()
    }

    var bundleName: String? { nil }

    func closeNativeDialog(ok: Bool) -> Bool {
        wings_win_close_dialog(ok ? 1 : 0) != 0
    }

    // MARK: Menus

    func installMenus(appName: String, menus: [AppMenu], emit: @escaping @MainActor (String) -> Void) {
        bar = StandardMenus.build(appName: appName, menus: menus, emit: emit, actions: StandardMenuActions(
            quit: { [weak self] in self?.quit() },
            // Editor commands for the menu items; the keys themselves stay with WebView2 (see below).
            editingCommand: { [weak self] command in self?.targetWindow?.editingCommand(command) },
            minimize: { [weak self] in self?.targetWindow?.minimize() },
            close: { [weak self] in self?.targetWindow?.close() }
        ))
        commands = [:]
        wings_win_menus_reset()
        var next: Int32 = 1
        for menu in bar {
            wings_win_menus_add_menu(menu.title)
            for item in menu.items {
                guard case .action(let run) = item.kind else {
                    if case .separator = item.kind { wings_win_menus_add_separator() }
                    continue
                }
                commands[next] = run
                let label = item.shortcut.map { "\(item.title)\t\($0.windowsLabel)" } ?? item.title
                // Edit keys (Ctrl+C …) are handled by WebView2 itself; only the label is shown.
                let handlesKey = menu.title != StandardMenus.editTitle
                let key = handlesKey ? item.shortcut?.windowsVirtualKey ?? 0 : 0
                let modifiers = item.shortcut.map { ($0.command || $0.control ? 1 : 0) | ($0.shift ? 2 : 0) | ($0.option ? 4 : 0) } ?? 0
                wings_win_menus_add_item(label, next, key, Int32(modifiers))
                next += 1
            }
        }
    }

    func menuInfo() -> [PageTestRunner.MenuInfo] {
        StandardMenus.info(bar)
    }

    func performMenuItem(_ path: String) throws {
        guard let action = StandardMenus.action(in: bar, path: path) else {
            throw CommandError(code: "no_menu_item", message: "No menu item '\(path)'.")
        }
        action()
    }
}
#endif
