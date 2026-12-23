//
//  MacPlatform.swift
//  Wings
//
//  AppKit: the application object, windows (`MacWindow`), the menu bar and the system browser.
//

#if os(macOS)
import AppKit

@MainActor
final class MacPlatform: Platform {
    private let delegate = AppDelegate()
    private var menuBar: MenuBar?

    func run(onLaunch: @escaping @MainActor () -> Void) {
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        delegate.onLaunch = {
            onLaunch()
            NSApp.activate()
        }
        application.delegate = delegate
        application.run()
    }

    func makeWindow(options: WindowOptions, setup: WebViewSetup) -> any PlatformWindow {
        MacWindow(options: options, setup: setup)
    }

    func installMenus(appName: String, menus: [AppMenu], emit: @escaping @MainActor (String) -> Void) {
        let menuBar = MenuBar(emitToKeyWindow: emit)
        menuBar.install(appName: appName, menus: menus)
        self.menuBar = menuBar
    }

    func openExternally(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func clipboardText() async -> String? {
        NSPasteboard.general.string(forType: .string)
    }

    func setClipboardText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func quit() {
        NSApp.terminate(nil)
    }

    var bundleName: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
    }

    func menuInfo() -> [PageTestRunner.MenuInfo] {
        guard let bar = NSApp.mainMenu else { return [] }
        return bar.items.compactMap { holder in
            guard let menu = holder.submenu else { return nil }
            return PageTestRunner.MenuInfo(title: holder.title, items: menu.items.filter { !$0.isSeparatorItem }.map {
                PageTestRunner.MenuInfo.Item(title: $0.title, key: $0.keyEquivalent, modifiers: Self.describe($0.keyEquivalentModifierMask))
            })
        }
    }

    func performMenuItem(_ path: String) throws {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count == 2,
              let menu = NSApp.mainMenu?.items.first(where: { $0.title == parts[0] })?.submenu,
              let index = menu.items.firstIndex(where: { $0.title == parts[1] }) else {
            throw CommandError(code: "no_menu_item", message: "No menu item '\(path)'.")
        }
        let item = menu.items[index]
        // Standard items (Copy, Paste …) go to the key window's first responder. An app started by the
        // page-test runner stays in the background without a key window, so fall back to the front one.
        if item.target == nil, let action = item.action, NSApp.keyWindow == nil,
           let responder = NSApp.orderedWindows.first?.firstResponder {
            NSApp.sendAction(action, to: responder, from: item)
            return
        }
        menu.performActionForItem(at: index)
    }

    private static func describe(_ flags: NSEvent.ModifierFlags) -> String {
        (flags.contains(.control) ? "ctrl+" : "") + (flags.contains(.option) ? "opt+" : "")
            + (flags.contains(.shift) ? "shift+" : "") + (flags.contains(.command) ? "cmd+" : "")
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    var onLaunch: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        onLaunch?()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
#endif
