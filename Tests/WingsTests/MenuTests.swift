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

    @Test func mapsToWindows() {
        #expect(KeyShortcut("cmd+shift+n")?.windowsLabel == "Ctrl+Shift+N")
        #expect(KeyShortcut("cmd+shift+n")?.windowsVirtualKey == 0x4E)
        #expect(KeyShortcut("opt+f5")?.windowsLabel == "Alt+F5")
        #expect(KeyShortcut("opt+f5")?.windowsVirtualKey == 0x74)
        #expect(KeyShortcut("cmd+,")?.windowsVirtualKey == 0xBC)
        #expect(KeyShortcut("cmd+1")?.windowsVirtualKey == 0x31)
        #expect(KeyShortcut("cmd+space")?.windowsLabel == "Ctrl+Space")
    }

    @MainActor @Test func buildsTheStandardMenuBar() throws {
        let log = CallLog()
        let bar = StandardMenus.build(
            appName: "Demo",
            menus: [AppMenu("File", [.emit("New", shortcut: "cmd+n", event: "menu:new"), .separator, .action("Run") { log.add("run") }])],
            emit: { log.add("emit \($0)") },
            actions: StandardMenuActions(
                quit: { log.add("quit") }, editingCommand: { log.add("edit \($0)") },
                minimize: { log.add("minimize") }, close: { log.add("close") }
            )
        )
        #expect(bar.map(\.title) == ["Demo", "File", "Edit", "Window"])
        let info = StandardMenus.info(bar)
        #expect(info[1].items.map(\.title) == ["New", "Run"]) // no separators
        let quit = info[0].items[0]
        #expect("\(quit.title) \(quit.modifiers)\(quit.key)" == "Quit Demo cmd+q")
        let copy = info[2].items.first { $0.title == "Copy" }
        #expect(copy?.modifiers == "cmd+" && copy?.key == "c")

        for path in ["File/New", "File/Run", "Edit/Select All", "Window/Close", "Demo/Quit Demo"] {
            let action = StandardMenus.action(in: bar, path: path)
            #expect(action != nil, "\(path)")
            action?()
        }
        #expect(log.entries == ["emit menu:new", "run", "edit SelectAll", "close", "quit"])
        #expect(StandardMenus.action(in: bar, path: "File/Nope") == nil)
        #expect(StandardMenus.action(in: bar, path: "File") == nil)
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

@MainActor
private final class CallLog {
    private(set) var entries: [String] = []
    func add(_ entry: String) { entries.append(entry) }
}
