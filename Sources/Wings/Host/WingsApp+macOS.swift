//
//  WingsApp+macOS.swift
//  Wings
//
//  macOS host: windows with a WKWebView each (the system webview, nothing bundled), the bridge
//  script, a `wings://` scheme that serves the frontend folder, and the menu bar.
//

#if os(macOS)
import AppKit
import WebKit

@MainActor
public final class WingsApp: NSObject {
    public static let scheme = "wings"
    /// The only origin that may run commands and stay in the window.
    public static let appOrigin = Origin(scheme: scheme, host: "app")

    /// Commands, shared by all windows.
    public let commands = CommandRegistry()
    /// Events the pages send with `wings.emit(name, payload)`: `app.events.listen(name) { (p: T) in … }`.
    public let events = EventHub()
    /// Options of the main window.
    public let options: WindowOptions
    /// The app's own menus, between the app menu and Edit/Window. Set before `run()`.
    public var menus: [AppMenu] = []

    /// Open windows, the main window first.
    public private(set) var windows: [WingsWindow] = []
    public var mainWindow: WingsWindow? { window("main") }

    /// Called on the main actor each time the main window's page finished loading.
    public var onLoad: (@MainActor (WingsApp) -> Void)?

    /// Receives web links the page navigates to (or opens in a new window) instead of the
    /// webview. Defaults to the system's default browser / handler.
    public var openExternally: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }

    /// Secret the bridge script sends with every invoke; new for each app instance.
    private let invokeKey = Dispatcher.makeInvokeKey()
    private let assets: AssetResolver
    private let delegate = AppDelegate()
    private var menuBar: MenuBar?
    private var launched = false
    private var pendingWindows: [(label: String?, options: WindowOptions, path: String)] = []
    private var nextWindowNumber = 2

    /// Decided at launch: where pages come from and which origins may call commands.
    private var baseURL = URL(string: "\(scheme)://app/")!
    private var allowedOrigins: Set<Origin> = [appOrigin]

    /// The folder served in dev mode (`WINGS_DEV_FRONTEND`), watched for live reload.
    private let watchedFrontend: URL?
    private var frontendWatcher: FolderWatcher?

    /// - Parameter frontend: Folder with `index.html` (and JS, CSS, Wasm …). In debug builds
    ///   `WINGS_DEV_FRONTEND=<folder>` serves another folder instead and reloads the page when it changes.
    public init(frontend: URL, options: WindowOptions) {
        var root = frontend
        var watched: URL?
        switch DevServer.resolveFrontend() {
        case .bundled:
            break
        case .watched(let folder):
            root = folder
            watched = folder
            setvbuf(stdout, nil, _IOLBF, 0) // line-buffered, so tools see the dev messages right away
            print("Wings: dev frontend \(folder.path), reloading on changes")
        case .ignored(let reason):
            print("Wings: \(reason)")
        }
        self.assets = AssetResolver(root: root)
        self.watchedFrontend = watched
        self.options = options
        super.init()
    }

    /// Shows the main window and runs the app until the last window closes.
    ///
    /// Page tests are built in: with `WINGS_PAGE_TESTS` set this process runs the specs (each in a
    /// fresh copy of the app) and exits; see `PageTestRunner`.
    public func run() -> Never {
        if let specs = PageTestRunner.requestedSpecs() {
            PageTestRunner.runAndExit(specs: specs)
        }
        if let spec = ProcessInfo.processInfo.environment[PageTestRunner.specVariable] {
            prepareForPageSpec(at: URL(fileURLWithPath: spec))
        }
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        delegate.onLaunch = { [unowned self] in self.launch() }
        application.delegate = delegate
        application.run()
        exit(0)
    }

    // MARK: Windows

    /// The window with this label ("main" is the first one).
    public func window(_ label: String) -> WingsWindow? {
        windows.first { $0.label == label }
    }

    /// Opens another window showing `path` of the app (e.g. "/settings.html"). A label that is already
    /// open brings that window to the front instead. Before `run()` the window opens at launch.
    @discardableResult
    public func openWindow(_ label: String? = nil, options: WindowOptions, path: String = "/") -> WingsWindow? {
        if let label, let existing = window(label) {
            existing.focus()
            return existing
        }
        guard launched else {
            pendingWindows.append((label, options, path))
            return nil
        }
        let resolvedLabel = label ?? nextLabel()
        let window = WingsWindow(
            app: self, label: resolvedLabel, options: options, url: url(for: path),
            environment: WindowEnvironment(invokeKey: invokeKey, allowedOrigins: allowedOrigins, assets: assets)
        )
        if resolvedLabel == "main" {
            window.onLoad = { [unowned self] _ in
                if self.watchedFrontend != nil { print("Wings: page loaded") }
                self.onLoad?(self)
            }
        }
        windows.append(window)
        return window
    }

    func windowDidClose(_ window: WingsWindow) {
        windows.removeAll { $0 === window }
    }

    private func nextLabel() -> String {
        defer { nextWindowNumber += 1 }
        return "window-\(nextWindowNumber)"
    }

    private func url(for path: String) -> URL {
        let relative = path.hasPrefix("/") ? String(path.dropFirst()) : path
        return URL(string: relative, relativeTo: baseURL)?.absoluteURL ?? baseURL
    }

    // MARK: Pages

    /// Runs JavaScript in the main window's page as the body of an async function (`return` and `await` allowed).
    public func evaluate(_ functionBody: String) async throws -> Any? {
        guard let mainWindow else { throw CommandError(code: "no_window", message: "The main window is not open.") }
        return try await mainWindow.evaluate(functionBody)
    }

    /// Reloads every window (dev mode does this when the frontend folder changes).
    public func reload() {
        windows.forEach { $0.reload() }
    }

    /// Ends the app.
    public func quit() {
        NSApp.terminate(nil)
    }

    /// Sends an event to `wings.listen(name, …)` callbacks in every window. To reach one window,
    /// use `window(label)?.emit(…)`.
    /// - Precondition: `event` follows `EventName` (letters, digits, `-/:_`), the same rule as in the page.
    public func emit<Payload: Encodable>(_ event: String, _ payload: Payload) {
        precondition(EventName.isValid(event), "Invalid event name '\(event)': use only \(EventName.allowedCharacters).")
        windows.forEach { $0.emit(event, payload) }
    }

    /// Sends a typed event from a shared module to every window (`Wings.events(Event.self)` in a Swift frontend).
    public func emit<Event: WingsEvent & Encodable>(_ event: Event) {
        emit(Event.name, event)
    }

    /// The window the user works in: the key window, or – while the app isn't active – the
    /// front-most one; else the main window. Menu events (`AppMenuItem.emit`) go here.
    public var keyWindow: WingsWindow? {
        if let key = windows.first(where: \.isKey) { return key }
        for nsWindow in NSApp.orderedWindows {
            if let window = windows.first(where: { $0.nsWindow === nsWindow }) { return window }
        }
        return mainWindow
    }

    // MARK: Launch

    private func launch() {
        switch DevServer.resolve(configured: options.devServerURL) {
        case .bundled:
            break
        case .devServer(let url):
            baseURL = url
            if let origin = Origin(url) { allowedOrigins.insert(origin) }
            print("Wings: dev mode, loading \(url.absoluteString)")
        case .ignored(let reason):
            print("Wings: \(reason)")
        }

        let menuBar = MenuBar { [unowned self] event in self.keyWindow?.emit(event, Optional<String>.none) }
        menuBar.install(appName: appName, menus: menus)
        self.menuBar = menuBar

        launched = true
        openWindow("main", options: options)
        for pending in pendingWindows {
            openWindow(pending.label, options: pending.options, path: pending.path)
        }
        pendingWindows.removeAll()

        if let watchedFrontend {
            let watcher = FolderWatcher(root: watchedFrontend) { [weak self] in
                await MainActor.run {
                    print("Wings: frontend changed, reloading")
                    self?.reload()
                }
            }
            watcher.start()
            frontendWatcher = watcher
        }
        NSApp.activate()
    }

    private var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? options.title
    }

    // MARK: Page tests

    /// Child side of `PageTestRunner`: runs one spec in the main window's page once it has loaded,
    /// prints the result line and exits. External links are recorded instead of opening a browser.
    private func prepareForPageSpec(at file: URL) {
        let source: String
        do {
            source = try String(contentsOf: file, encoding: .utf8)
        } catch {
            print(PageTestRunner.errorLine("can't read \(file.path): \(error)"))
            exit(1)
        }

        let opened = OpenedURLs()
        openExternally = { opened.append($0.absoluteString) }
        registerTestCommands(opened: opened)

        var started = false
        onLoad = { app in
            guard !started else { return }
            started = true
            Task { @MainActor in
                do {
                    let result = try await app.evaluate(PageTestRunner.pageScript(spec: source))
                    print(PageTestRunner.resultLine(json: result as? String ?? "[]"))
                } catch {
                    var message = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? "\(error)"
                    // WebKit drops the call when the spec awaits a promise nothing can settle.
                    if message.contains("no longer reachable") {
                        message = "the spec never finished: it awaits a promise that can never settle"
                    }
                    print(PageTestRunner.errorLine(message))
                }
                fflush(stdout)
                exit(0)
            }
        }
    }

    /// Commands behind `host.*` in page specs (only registered in a spec process).
    private func registerTestCommands(opened: OpenedURLs) {
        commands.register(PageTestRunner.openedExternallyCommand) { opened.all }
        commands.register(PageTestRunner.openStreamsCommand) { [weak self] () async -> Int in
            guard let streams = await MainActor.run(body: { self?.mainWindow?.streams }) else { return 0 }
            return await streams.openCount
        }
        commands.register(PageTestRunner.windowsCommand) { [weak self] () async -> [PageTestRunner.WindowInfo] in
            await MainActor.run { self?.windows.map(\.testInfo) ?? [] }
        }
        commands.register(PageTestRunner.evaluateInWindowCommand) { @MainActor [weak self] (arguments: PageTestRunner.EvaluateInWindow) async throws -> String? in
            guard let window = self?.window(arguments.label) else {
                throw CommandError(code: "no_window", message: "No window labelled '\(arguments.label)'.")
            }
            return try await window.evaluate(arguments.script) as? String
        }
        commands.register(PageTestRunner.focusWindowCommand) { [weak self] (arguments: PageTestRunner.WindowLabel) async -> Bool in
            await MainActor.run {
                guard let window = self?.window(arguments.label) else { return false }
                window.focus()
                return true
            }
        }
        commands.register(PageTestRunner.menusCommand) { () async -> [PageTestRunner.MenuInfo] in
            await MainActor.run { NSApp.mainMenu.map(PageTestRunner.MenuInfo.list) ?? [] }
        }
        commands.register(PageTestRunner.performMenuCommand) { (arguments: PageTestRunner.MenuPath) async throws -> Bool in
            try await MainActor.run {
                let parts = arguments.path.split(separator: "/").map(String.init)
                guard parts.count == 2,
                      let menu = NSApp.mainMenu?.items.first(where: { $0.title == parts[0] })?.submenu,
                      let index = menu.items.firstIndex(where: { $0.title == parts[1] }) else {
                    throw CommandError(code: "no_menu_item", message: "No menu item '\(arguments.path)'.")
                }
                menu.performActionForItem(at: index)
                return true
            }
        }
    }
}

// MARK: - Page test support

extension WingsWindow {
    var testInfo: PageTestRunner.WindowInfo {
        PageTestRunner.WindowInfo(
            label: label, title: title, url: url?.absoluteString ?? "",
            width: Double(nsWindow.contentLayoutRect.width), height: Double(nsWindow.contentLayoutRect.height),
            minWidth: Double(nsWindow.contentMinSize.width), minHeight: Double(nsWindow.contentMinSize.height),
            titlebarTransparent: nsWindow.titlebarAppearsTransparent, titleVisible: nsWindow.titleVisibility == .visible,
            fullSizeContent: nsWindow.styleMask.contains(.fullSizeContentView), opaque: nsWindow.isOpaque, isKey: isKey,
            isFront: NSApp.orderedWindows.first(where: { $0.isVisible }) === nsWindow
        )
    }
}

extension PageTestRunner.MenuInfo {
    @MainActor
    static func list(_ bar: NSMenu) -> [PageTestRunner.MenuInfo] {
        bar.items.compactMap { holder in
            guard let menu = holder.submenu else { return nil }
            return PageTestRunner.MenuInfo(title: holder.title, items: menu.items.filter { !$0.isSeparatorItem }.map {
                PageTestRunner.MenuInfo.Item(title: $0.title, key: $0.keyEquivalent, modifiers: describe($0.keyEquivalentModifierMask))
            })
        }
    }

    private static func describe(_ flags: NSEvent.ModifierFlags) -> String {
        (flags.contains(.control) ? "ctrl+" : "") + (flags.contains(.option) ? "opt+" : "")
            + (flags.contains(.shift) ? "shift+" : "") + (flags.contains(.command) ? "cmd+" : "")
    }
}

// MARK: - AppKit plumbing

/// URLs handed to `openExternally` during a page spec.
private final class OpenedURLs: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [String] = []

    func append(_ url: String) { lock.withLock { urls.append(url) } }
    var all: [String] { lock.withLock { urls } }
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
