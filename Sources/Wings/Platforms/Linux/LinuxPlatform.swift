//
//  LinuxPlatform.swift
//  Wings
//
//  GTK 4: a GtkApplication (main loop with Swift's main queue attached, so `@MainActor` work runs; menu
//  bar and shortcuts), windows (`LinuxWindow`), the `wings://` scheme on WebKit's default context, and
//  the system browser.
//

#if os(Linux)
import CWebKitGTK
import CWingsGTK
import Foundation

@MainActor
final class LinuxPlatform: Platform {
    private(set) var application: UnsafeMutablePointer<GtkApplication>?
    private(set) var windows: [LinuxWindow] = []
    /// The window most recently focused or opened: X servers without a window manager (CI) never
    /// make a window active, so "front" is tracked here.
    weak var frontWindow: LinuxWindow?
    private var schemeRegistered = false
    private var onLaunch: (@MainActor () -> Void)?
    private var menus = MenuModel()

    func run(onLaunch: @escaping @MainActor () -> Void) {
        self.onLaunch = onLaunch
        // No D-Bus name: several instances (page specs run one per spec) may run side by side.
        let application = gtk_application_new(nil, G_APPLICATION_NON_UNIQUE)!
        self.application = application
        wings_gtk_attach_main_queue()
        typealias Activate = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void
        let activate: Activate = { _, data in
            let platform = Unmanaged<LinuxPlatform>.fromOpaque(data!).takeUnretainedValue()
            MainActor.assumeIsolated {
                platform.onLaunch?()
                platform.onLaunch = nil
            }
        }
        wings_signal_connect(application, "activate", unsafeBitCast(activate, to: GCallback.self), Unmanaged.passUnretained(self).toOpaque())
        // Quits by itself once the last window of the application closed.
        g_application_run(gApplication, 0, nil)
        g_object_unref(UnsafeMutableRawPointer(application))
        self.application = nil
    }

    private var gApplication: UnsafeMutablePointer<GApplication>? {
        application.map { UnsafeMutableRawPointer($0).assumingMemoryBound(to: GApplication.self) }
    }

    func makeWindow(options: WindowOptions, setup: WebViewSetup) -> any PlatformWindow {
        registerScheme(setup.schemeName)
        let window = LinuxWindow(platform: self, options: options, setup: setup)
        windows.append(window)
        frontWindow = window
        return window
    }

    func windowClosed(_ window: LinuxWindow) {
        windows.removeAll { $0 === window }
        if frontWindow === window { frontWindow = windows.last }
    }

    /// The window menu items and editing commands act on: the active one, else the front-most.
    var targetWindow: LinuxWindow? {
        windows.first(where: \.isKey) ?? frontWindow
    }

    func openExternally(_ url: URL) {
        g_app_info_launch_default_for_uri(url.absoluteString, nil, nil)
    }

    func quit() {
        if let gApplication { g_application_quit(gApplication) }
    }

    var bundleName: String? { nil }

    // MARK: Menus

    func installMenus(appName: String, menus appMenus: [AppMenu], emit: @escaping @MainActor (String) -> Void) {
        guard let application else { return }
        var model = MenuModel()
        model.add(appName, [
            .action("Quit \(appName)", shortcut: "cmd+q") { [weak self] in self?.quit() },
        ])
        for menu in appMenus {
            model.add(menu.title, menu.items.map { item in
                switch item.kind {
                case .emit(let event): AppMenuItem.action(item.title, shortcut: nil) { emit(event) }.with(item.shortcut)
                case .action, .separator: item
                }
            })
        }
        // Editing goes to the web view of the target window (GTK handles the keys in the page anyway;
        // the items make them visible and reachable).
        let editing: [(String, String, String)] = [
            ("Undo", "cmd+z", "Undo"), ("Redo", "cmd+shift+z", "Redo"), ("Cut", "cmd+x", "Cut"),
            ("Copy", "cmd+c", "Copy"), ("Paste", "cmd+v", "Paste"), ("Select All", "cmd+a", "SelectAll"),
        ]
        model.add("Edit", editing.map { title, shortcut, command in
            .action(title, shortcut: shortcut) { [weak self] in self?.targetWindow?.editingCommand(command) }
        })
        model.add("Window", [
            .action("Minimize", shortcut: "cmd+m") { [weak self] in self?.targetWindow?.minimize() },
            .action("Close", shortcut: "cmd+w") { [weak self] in self?.targetWindow?.close() },
        ])
        model.install(on: application)
        self.menus = model
    }

    func menuInfo() -> [PageTestRunner.MenuInfo] {
        menus.menus.map { menu in
            PageTestRunner.MenuInfo(title: menu.title, items: menu.items.filter { if case .separator = $0.kind { false } else { true } }.map {
                PageTestRunner.MenuInfo.Item(title: $0.title, key: $0.shortcut?.key ?? "", modifiers: $0.shortcut?.modifierText ?? "")
            })
        }
    }

    func performMenuItem(_ path: String) throws {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count == 2, let action = menus.action(menu: parts[0], item: parts[1]) else {
            throw CommandError(code: "no_menu_item", message: "No menu item '\(path)'.")
        }
        action()
    }

    // MARK: Scheme

    /// One handler per scheme for the whole (default) web context; requests are routed to the window
    /// whose web view sent them. Registered as secure and CORS-enabled so pages on `wings://app` (or the
    /// dev server) can `fetch("wings://ipc/…")`.
    private func registerScheme(_ name: String) {
        guard !schemeRegistered else { return }
        schemeRegistered = true
        let context = webkit_web_context_get_default()
        webkit_web_context_register_uri_scheme(context, name, { request, _ in
            MainActor.assumeIsolated { LinuxWindow.handleSchemeRequest(request) }
        }, nil, nil)
        let security = webkit_web_context_get_security_manager(context)
        webkit_security_manager_register_uri_scheme_as_secure(security, name)
        webkit_security_manager_register_uri_scheme_as_cors_enabled(security, name)
    }
}

/// The menu bar as GMenu models with one `app.wings-<n>` action per item, and accelerators.
@MainActor
private struct MenuModel {
    private(set) var menus: [AppMenu] = []
    private var actions: [(menu: String, item: String, run: @MainActor () -> Void)] = []

    mutating func add(_ title: String, _ items: [AppMenuItem]) {
        menus.append(AppMenu(title, items))
    }

    func action(menu: String, item: String) -> (@MainActor () -> Void)? {
        actions.first { $0.menu == menu && $0.item == item }?.run
    }

    mutating func install(on application: UnsafeMutablePointer<GtkApplication>) {
        let actionMap = OpaquePointer(application)
        let bar = g_menu_new()
        for menu in menus {
            let submenu = g_menu_new()
            var section = g_menu_new()
            for item in menu.items {
                switch item.kind {
                case .separator:
                    g_menu_append_section(submenu, nil, gMenuModel(section))
                    g_object_unref(UnsafeMutableRawPointer(section))
                    section = g_menu_new()
                case .action(let run):
                    let name = "wings-\(actions.count)"
                    actions.append((menu.title, item.title, run))
                    let action = g_simple_action_new(name, nil)!
                    let box = Unmanaged.passRetained(ActionBox(run)).toOpaque()
                    typealias Activate = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void
                    let activate: Activate = { _, _, data in
                        let box = Unmanaged<ActionBox>.fromOpaque(data!).takeUnretainedValue()
                        MainActor.assumeIsolated { box.run() }
                    }
                    wings_signal_connect(UnsafeMutableRawPointer(action), "activate", unsafeBitCast(activate, to: GCallback.self), box)
                    g_action_map_add_action(actionMap, action)
                    g_object_unref(UnsafeMutableRawPointer(action))
                    g_menu_append(section, item.title, "app." + name)
                    if let accelerator = item.shortcut?.gtkAccelerator {
                        let accels: [UnsafePointer<CChar>?] = [UnsafePointer(strdup(accelerator)), nil]
                        accels.withUnsafeBufferPointer { gtk_application_set_accels_for_action(application, "app." + name, $0.baseAddress) }
                        free(UnsafeMutableRawPointer(mutating: accels[0]))
                    }
                case .emit:
                    break // turned into actions by LinuxPlatform.installMenus
                }
            }
            g_menu_append_section(submenu, nil, gMenuModel(section))
            g_object_unref(UnsafeMutableRawPointer(section))
            g_menu_append_submenu(bar, menu.title, gMenuModel(submenu))
            g_object_unref(UnsafeMutableRawPointer(submenu))
        }
        gtk_application_set_menubar(application, gMenuModel(bar))
        g_object_unref(UnsafeMutableRawPointer(bar))
    }

    private func gMenuModel(_ menu: OpaquePointer?) -> UnsafeMutablePointer<GMenuModel>? {
        menu.map { UnsafeMutableRawPointer($0).assumingMemoryBound(to: GMenuModel.self) }
    }
}

private final class ActionBox {
    let run: @MainActor () -> Void
    init(_ run: @escaping @MainActor () -> Void) { self.run = run }
}

private extension AppMenuItem {
    func with(_ shortcut: KeyShortcut?) -> AppMenuItem {
        var copy = self
        copy.shortcut = shortcut
        return copy
    }
}
#endif
