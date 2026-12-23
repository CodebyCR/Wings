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
    private var bar: [AppMenu] = []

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

    func clipboardText() async -> String? {
        await DialogReply<String?>.wait { data in
            wings_gtk_clipboard_read({ text, data in
                DialogReply<String?>.finish(data, text.map { String(cString: $0) })
            }, data)
        }
    }

    func setClipboardText(_ text: String) {
        wings_gtk_clipboard_write(text)
    }

    func showNotification(_ notification: AppNotification, appName: String) async throws -> Bool {
        await DialogReply<Bool>.wait { data in
            wings_gtk_notify(appName, notification.title, notification.body ?? "", { ok, data in
                DialogReply<Bool>.finish(data, ok != 0)
            }, data)
        }
    }

    /// GTK 4 has no tray icons.
    func setTray(_ tray: Tray?) -> Bool { false }
    var quitsWithLastWindow = true

    func quit() {
        if let gApplication { g_application_quit(gApplication) }
    }

    var bundleName: String? { nil }

    // MARK: Menus

    func installMenus(appName: String, menus appMenus: [AppMenu], emit: @escaping @MainActor (String) -> Void) {
        guard let application else { return }
        let bar = StandardMenus.build(appName: appName, menus: appMenus, emit: emit, actions: StandardMenuActions(
            quit: { [weak self] in self?.quit() },
            editingCommand: { [weak self] command in self?.targetWindow?.editingCommand(command) },
            minimize: { [weak self] in self?.targetWindow?.minimize() },
            close: { [weak self] in self?.targetWindow?.close() }
        ))
        MenuModel.install(bar, on: application)
        self.bar = bar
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

/// Renders the menu bar as GMenu models with one `app.wings-<n>` action per item, and accelerators.
@MainActor
private enum MenuModel {
    static func install(_ bar: [AppMenu], on application: UnsafeMutablePointer<GtkApplication>) {
        let actionMap = OpaquePointer(application)
        let model = g_menu_new()
        var count = 0
        for menu in bar {
            let submenu = g_menu_new()
            var section = g_menu_new()
            for item in menu.items {
                switch item.kind {
                case .separator:
                    g_menu_append_section(submenu, nil, gMenuModel(section))
                    g_object_unref(UnsafeMutableRawPointer(section))
                    section = g_menu_new()
                case .action(let run):
                    let name = "wings-\(count)"
                    count += 1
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
                    break // StandardMenus turns them into actions
                }
            }
            g_menu_append_section(submenu, nil, gMenuModel(section))
            g_object_unref(UnsafeMutableRawPointer(section))
            g_menu_append_submenu(model, menu.title, gMenuModel(submenu))
            g_object_unref(UnsafeMutableRawPointer(submenu))
        }
        gtk_application_set_menubar(application, gMenuModel(model))
        g_object_unref(UnsafeMutableRawPointer(model))
    }

    private static func gMenuModel(_ menu: OpaquePointer?) -> UnsafeMutablePointer<GMenuModel>? {
        menu.map { UnsafeMutableRawPointer($0).assumingMemoryBound(to: GMenuModel.self) }
    }
}

private final class ActionBox {
    let run: @MainActor () -> Void
    init(_ run: @escaping @MainActor () -> Void) { self.run = run }
}
#endif
