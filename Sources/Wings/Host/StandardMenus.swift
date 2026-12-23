//
//  StandardMenus.swift
//  Wings
//
//  The menu bar for platforms that build it from scratch (Linux, Windows): an app menu with Quit, the
//  app's own menus, Edit and Window, every item an action. macOS builds its own with AppKit's standard
//  selectors (`MenuBar`). Platform independent; the platform renders the result and runs the actions.
//

/// What the standard items do on the platform.
@MainActor
struct StandardMenuActions {
    var quit: @MainActor () -> Void
    /// "Undo", "Redo", "Cut", "Copy", "Paste", "SelectAll" in the target window's page.
    var editingCommand: @MainActor (String) -> Void
    var minimize: @MainActor () -> Void
    var close: @MainActor () -> Void
}

@MainActor
enum StandardMenus {
    /// Title of the menu whose items the web view handles itself (keys are not intercepted).
    static let editTitle = "Edit"

    /// The full menu bar; `.emit` items become actions that call `emit(event)`.
    static func build(
        appName: String, menus: [AppMenu], emit: @escaping @MainActor (String) -> Void, actions: StandardMenuActions
    ) -> [AppMenu] {
        var bar = [AppMenu(appName, [.action("Quit \(appName)", shortcut: "cmd+q", perform: actions.quit)])]
        for menu in menus {
            bar.append(AppMenu(menu.title, resolvingEvents(menu.items, emit: emit)))
        }
        let editing = [
            ("Undo", "cmd+z", "Undo"), ("Redo", "cmd+shift+z", "Redo"), ("Cut", "cmd+x", "Cut"),
            ("Copy", "cmd+c", "Copy"), ("Paste", "cmd+v", "Paste"), ("Select All", "cmd+a", "SelectAll"),
        ]
        bar.append(AppMenu(editTitle, editing.map { title, shortcut, command in
            .action(title, shortcut: shortcut) { actions.editingCommand(command) }
        }))
        bar.append(AppMenu("Window", [
            .action("Minimize", shortcut: "cmd+m", perform: actions.minimize),
            .action("Close", shortcut: "cmd+w", perform: actions.close),
        ]))
        return bar
    }

    /// `items` with every `.emit` turned into an action that calls `emit(event)`.
    static func resolvingEvents(_ items: [AppMenuItem], emit: @escaping @MainActor @Sendable (String) -> Void) -> [AppMenuItem] {
        items.map { item in
            guard case .emit(let event) = item.kind else { return item }
            var action = AppMenuItem.action(item.title) { emit(event) }
            action.shortcut = item.shortcut
            return action
        }
    }

    /// `host.menus()`: titles and shortcuts, without separators.
    static func info(_ bar: [AppMenu]) -> [PageTestRunner.MenuInfo] {
        bar.map { menu in
            PageTestRunner.MenuInfo(title: menu.title, items: menu.items.compactMap { item in
                if case .separator = item.kind { return nil }
                return PageTestRunner.MenuInfo.Item(
                    title: item.title, key: item.shortcut?.key ?? "", modifiers: item.shortcut?.modifierText ?? ""
                )
            })
        }
    }

    /// The action at "Menu/Item".
    static func action(in bar: [AppMenu], path: String) -> (@MainActor () -> Void)? {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count == 2, let item = bar.first(where: { $0.title == parts[0] })?.items.first(where: { $0.title == parts[1] }),
              case .action(let run) = item.kind else { return nil }
        return run
    }
}
