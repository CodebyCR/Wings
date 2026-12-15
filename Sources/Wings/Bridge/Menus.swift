//
//  Menus.swift
//  Wings
//
//  The app's own menus, independent of AppKit: titles, keyboard shortcuts and what an item does.
//  The macOS host turns them into NSMenus next to the standard ones (app, Edit, Window).
//

/// A keyboard shortcut written as text: `"cmd+shift+n"`, `"cmd+,"`, `"ctrl+opt+f5"`.
public struct KeyShortcut: Sendable, Equatable, CustomStringConvertible {
    /// The key itself, lower case (`"n"`, `","`, `"f5"`).
    public var key: String
    public var command = false
    public var shift = false
    public var option = false
    public var control = false

    /// Nil for text that isn't a shortcut (no key, unknown modifier, two keys).
    public init?(_ text: String) {
        let parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        // "cmd++" means command and the plus key.
        var tokens = parts
        if text.hasSuffix("++") {
            tokens = Array(parts.dropLast(2)) + ["+"]
        }
        guard let key = tokens.last, !key.isEmpty else { return nil }
        self.key = key
        for modifier in tokens.dropLast() {
            switch modifier {
            case "cmd", "command", "⌘": command = true
            case "shift", "⇧": shift = true
            case "opt", "option", "alt", "⌥": option = true
            case "ctrl", "control", "⌃": control = true
            default: return nil
            }
        }
        guard key.count == 1 || Self.namedKeys.contains(key) else { return nil }
    }

    static let namedKeys: Set<String> = Set((1...12).map { "f\($0)" }).union(["space", "tab", "return", "escape", "delete"])

    public var description: String {
        (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "") + key.uppercased()
    }

    /// Modifiers as `host.menus()` reports them: "ctrl+opt+shift+cmd+" (in this order, present ones only).
    public var modifierText: String {
        (control ? "ctrl+" : "") + (option ? "opt+" : "") + (shift ? "shift+" : "") + (command ? "cmd+" : "")
    }

    /// Windows menu label: `"cmd+shift+n"` → `"Ctrl+Shift+N"` (⌘ means Ctrl there).
    public var windowsLabel: String {
        let names: [String: String] = ["space": "Space", "tab": "Tab", "return": "Enter", "escape": "Esc", "delete": "Del"]
        return (command || control ? "Ctrl+" : "") + (shift ? "Shift+" : "") + (option ? "Alt+" : "")
            + (names[key] ?? key.uppercased())
    }

    /// Windows virtual-key code of `key` (`VK_*`), 0 if there is none.
    public var windowsVirtualKey: UInt32 {
        let special: [String: UInt32] = [
            "space": 0x20, "tab": 0x09, "return": 0x0D, "escape": 0x1B, "delete": 0x2E,
            ",": 0xBC, ".": 0xBE, "-": 0xBD, "+": 0xBB, "=": 0xBB, "/": 0xBF, ";": 0xBA, "'": 0xDE,
            "[": 0xDB, "]": 0xDD, "\\": 0xDC, "`": 0xC0,
        ]
        if let code = special[key] { return code }
        if key.count > 1, key.hasPrefix("f"), let number = UInt32(key.dropFirst()), (1...12).contains(number) {
            return 0x6F + number // VK_F1 = 0x70
        }
        guard key.count == 1, let scalar = key.uppercased().unicodeScalars.first,
              ("A"..."Z").contains(Character(scalar)) || ("0"..."9").contains(Character(scalar)) else { return 0 }
        return scalar.value
    }

    /// GTK accelerator (`gtk_application_set_accels_for_action`). On Linux ⌘ means Control, the
    /// platform's primary modifier: `"cmd+shift+n"` → `"<Shift><Control>n"`.
    public var gtkAccelerator: String {
        let named: [String: String] = [
            "space": "space", "tab": "Tab", "return": "Return", "escape": "Escape", "delete": "Delete",
            ",": "comma", ".": "period", "+": "plus", "-": "minus", "/": "slash", "=": "equal", ";": "semicolon",
            "'": "apostrophe", "[": "bracketleft", "]": "bracketright", "\\": "backslash", "`": "grave",
        ]
        let keyName = named[key] ?? (key.hasPrefix("f") && key.count > 1 ? key.uppercased() : key)
        return (shift ? "<Shift>" : "") + (option ? "<Alt>" : "") + (command || control ? "<Control>" : "") + keyName
    }
}

/// One entry of a menu.
public struct AppMenuItem: Sendable {
    public enum Kind: Sendable {
        /// Sends an event (no payload) to the page of the key window: `wings.listen(event, …)`.
        case emit(event: String)
        /// Runs Swift code on the main actor.
        case action(@MainActor @Sendable () -> Void)
        case separator
    }

    public var title: String
    public var shortcut: KeyShortcut?
    public var kind: Kind

    /// An item that sends `event` to the key window's page.
    /// - Precondition: `event` follows `EventName`; `shortcut` parses (`"cmd+shift+n"`).
    public static func emit(_ title: String, shortcut: String? = nil, event: String) -> AppMenuItem {
        precondition(EventName.isValid(event), "Invalid event name '\(event)': use only \(EventName.allowedCharacters).")
        return AppMenuItem(title: title, shortcut: parse(shortcut), kind: .emit(event: event))
    }

    /// An item that runs `perform`.
    public static func action(_ title: String, shortcut: String? = nil, perform: @escaping @MainActor @Sendable () -> Void) -> AppMenuItem {
        AppMenuItem(title: title, shortcut: parse(shortcut), kind: .action(perform))
    }

    public static let separator = AppMenuItem(title: "", shortcut: nil, kind: .separator)

    private static func parse(_ text: String?) -> KeyShortcut? {
        guard let text else { return nil }
        guard let shortcut = KeyShortcut(text) else { preconditionFailure("Invalid shortcut '\(text)', e.g. \"cmd+shift+n\".") }
        return shortcut
    }
}

/// A menu in the menu bar, shown after the app menu and before Edit and Window.
/// (Not `Menu`, which SwiftUI already uses.)
public struct AppMenu: Sendable {
    public var title: String
    public var items: [AppMenuItem]

    public init(_ title: String, _ items: [AppMenuItem]) {
        self.title = title
        self.items = items
    }
}
