import Testing
@testable import Wings

@Suite("Menus")
struct MenuTests {
    @Test func parsesShortcuts() throws {
        let new = try #require(KeyShortcut("cmd+shift+n"))
        #expect(new.key == "n" && new.command && new.shift && !new.option && !new.control)
        #expect(new.description == "⇧⌘N")
        #expect(KeyShortcut("Cmd+Opt+Ctrl+F5")?.description == "⌃⌥⌘F5")
        #expect(KeyShortcut("cmd+,")?.key == ",")
        #expect(KeyShortcut("cmd++")?.key == "+")
        #expect(KeyShortcut("⌘⇧") == nil)              // no key
        #expect(KeyShortcut("cmd+hyper+n") == nil)     // unknown modifier
        #expect(KeyShortcut("cmd+ab") == nil)          // two keys
        #expect(KeyShortcut("") == nil)
        #expect(KeyShortcut("space")?.key == "space")
    }

    @Test func buildsItems() {
        let item = AppMenuItem.emit("Say Hello", shortcut: "cmd+shift+h", event: "menu:hello")
        #expect(item.shortcut == KeyShortcut("cmd+shift+h"))
        guard case .emit(let event) = item.kind else { Issue.record("expected .emit"); return }
        #expect(event == "menu:hello")
        if case .separator = AppMenuItem.separator.kind {} else { Issue.record("separator") }
        let menu = AppMenu("Demo", [item, .separator])
        #expect(menu.items.count == 2)
    }

    @Test func mapsToGTK() {
        #expect(KeyShortcut("cmd+shift+n")?.gtkAccelerator == "<Shift><Control>n")
        #expect(KeyShortcut("cmd+,")?.gtkAccelerator == "<Control>comma")
        #expect(KeyShortcut("opt+f5")?.gtkAccelerator == "<Alt>F5")
        #expect(KeyShortcut("ctrl+space")?.gtkAccelerator == "<Control>space")
        #expect(KeyShortcut("cmd+shift+h")?.modifierText == "shift+cmd+")
    }

    #if os(macOS)
    @Test func mapsToAppKit() throws {
        let shortcut = try #require(KeyShortcut("cmd+opt+f2"))
        #expect(shortcut.modifierFlags == [.command, .option])
        #expect(shortcut.keyEquivalent.unicodeScalars.first?.value == UInt32(0xF705)) // NSF2FunctionKey
        #expect(KeyShortcut("cmd+space")?.keyEquivalent == " ")
    }
    #endif
}
