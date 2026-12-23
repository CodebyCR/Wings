//
//  MenuBar+macOS.swift
//  Wings
//
//  Builds the menu bar: the app menu, the app's own menus (`WingsApp.menus`), Edit and Window.
//  The Edit menu matters beyond its looks: AppKit routes ⌘C/⌘V/⌘Z/⌘A through it, so without it
//  copy and paste don't work in the web view.
//

#if os(macOS)
import AppKit

@MainActor
final class MenuBar: NSObject {
    private var actions: [AppMenuItem.Kind] = []
    private let emitToKeyWindow: (String) -> Void

    init(emitToKeyWindow: @escaping (String) -> Void) {
        self.emitToKeyWindow = emitToKeyWindow
    }

    func install(appName: String, menus: [AppMenu]) {
        let bar = NSMenu()

        let appMenu = NSMenu(title: appName)
        appMenu.addItem(withTitle: "About \(appName)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide \(appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        add(appMenu, to: bar)

        for menu in menus {
            add(makeMenu(menu.items, title: menu.title), to: bar)
        }

        // Standard selectors, sent to the first responder (the web view).
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        add(edit, to: bar)

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(.separator())
        window.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        add(window, to: bar)

        NSApp.mainMenu = bar
        NSApp.windowsMenu = window
    }

    func makeMenu(_ items: [AppMenuItem], title: String = "") -> NSMenu {
        let menu = NSMenu(title: title)
        for item in items { menu.addItem(makeItem(item)) }
        return menu
    }

    private func add(_ menu: NSMenu, to bar: NSMenu) {
        let holder = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        holder.submenu = menu
        bar.addItem(holder)
    }

    private func makeItem(_ item: AppMenuItem) -> NSMenuItem {
        if case .separator = item.kind { return .separator() }
        let nsItem = NSMenuItem(title: item.title, action: #selector(performItem(_:)), keyEquivalent: item.shortcut?.keyEquivalent ?? "")
        nsItem.keyEquivalentModifierMask = item.shortcut?.modifierFlags ?? []
        nsItem.target = self
        nsItem.tag = actions.count
        actions.append(item.kind)
        return nsItem
    }

    @objc private func performItem(_ sender: NSMenuItem) {
        guard actions.indices.contains(sender.tag) else { return }
        switch actions[sender.tag] {
        case .emit(let event): emitToKeyWindow(event)
        case .action(let run): run()
        case .separator: break
        }
    }
}

extension KeyShortcut {
    var keyEquivalent: String {
        switch key {
        case "space": " "
        case "tab": "\t"
        case "return": "\r"
        case "escape": "\u{1b}"
        case "delete": "\u{8}"
        case let function where function.hasPrefix("f"):
            Int(function.dropFirst()).flatMap { UnicodeScalar(NSF1FunctionKey + $0 - 1) }.map { String(Character($0)) } ?? key
        default: key
        }
    }

    var modifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if command { flags.insert(.command) }
        if shift { flags.insert(.shift) }
        if option { flags.insert(.option) }
        if control { flags.insert(.control) }
        return flags
    }
}
#endif
