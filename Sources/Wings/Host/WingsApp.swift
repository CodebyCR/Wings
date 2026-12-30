//
//  WingsApp.swift
//  Wings
//
//  A Wings app: windows with the system webview each (nothing bundled), the bridge, a `wings://`
//  scheme that serves the frontend folder, and menus. Platform independent; the toolkit sits behind
//  `Platform` (`MacPlatform` on macOS).
//

import Foundation

@MainActor
public final class WingsApp {
    public nonisolated static let scheme = "wings"
    /// The only origin that may run commands and stay in the window.
    public nonisolated static let appOrigin = Origin(scheme: scheme, host: "app")

    /// Commands, shared by all windows.
    public let commands = CommandRegistry()
    /// Events the pages send with `wings.emit(name, payload)`: `app.events.listen(name) { (p: T) in … }`.
    public let events = EventHub()
    /// Options of the main window.
    public let options: WindowOptions
    /// The app's own menus, between the app menu and Edit/Window. Set before `run()`.
    public var menus: [AppMenu] = []
    /// An icon with a menu in the macOS menu bar or the Windows notification area; may change at any time.
    public var tray: Tray? {
        didSet { if launched { showTray() } }
    }
    /// Whether `tray` is on screen. False on Linux, which has none.
    public private(set) var isTrayShown = false

    /// Open windows, the main window first.
    public private(set) var windows: [WingsWindow] = []
    public var mainWindow: WingsWindow? { window("main") }

    /// Called on the main actor each time the main window's page finished loading.
    public var onLoad: (@MainActor (WingsApp) -> Void)?

    /// Receives web links the page navigates to (or opens in a new window) instead of the
    /// webview. Defaults to the system's default browser / handler.
    public lazy var openExternally: @MainActor (URL) -> Void = { [unowned self] in self.platform.openExternally($0) }

    /// Where problems without a caller to throw to end up; stderr, replaced in tests.
    var reportProblem: @MainActor (String) -> Void = { message in
        FileHandle.standardError.write(Data("Wings: \(message)\n".utf8))
    }

    /// Files the pages may use; filled by `FileSystemPlugin` and `DialogPlugin`.
    let fileScope = FileScope()
    /// In a page-spec process: what the next dialogs answer instead of appearing (`host.answerDialogs`).
    private var testAnswers: [PageTestRunner.DialogAnswer]?

    /// The windowing toolkit (AppKit on macOS).
    let platform: any Platform

    /// Secret the bridge script sends with every invoke; new for each app instance.
    private let invokeKey = Dispatcher.makeInvokeKey()
    /// How bridge messages travel; the platform's default unless `WINGS_TRANSPORT` forces one.
    private let transport: BridgeTransport
    private let assets: AssetResolver
    /// Commands behind `host.*` in page specs; every window may call them, whatever its capabilities.
    private(set) var testCommands: Set<String> = []
    private var launched = false
    private var windowsWereOpen = false
    private var pendingWindows: [(label: String?, options: WindowOptions, path: String)] = []
    private var nextWindowNumber = 2

    /// Decided at launch: where pages come from and which origins may call commands.
    private var baseURL = URL(string: "\(scheme)://app/")!
    private var allowedOrigins: Set<Origin> = [appOrigin]

    /// The folder served in dev mode (`WINGS_DEV_FRONTEND`), watched for live reload.
    private let watchedFrontend: URL?
    private var frontendWatcher: FolderWatcher?

    /// - Parameters:
    ///   - frontend: Folder with `index.html` (and JS, CSS, Wasm …). In debug builds
    ///     `WINGS_DEV_FRONTEND=<folder>` serves another folder instead and reloads the page when it changes.
    ///   - options: The main window's.
    public convenience init(frontend: URL, options: WindowOptions) {
        self.init(frontend: frontend, options: options, platform: makeCurrentPlatform())
    }

    /// With another platform, e.g. a fake one in tests.
    init(frontend: URL, options: WindowOptions, platform: any Platform, transport: BridgeTransport? = nil) {
        var root = frontend
        var watched: URL?
        switch DevServer.resolveFrontend() {
        case .bundled:
            break
        case .watched(let folder):
            root = folder
            watched = folder
            StandardOutput.makeLineBuffered() // line-buffered, so tools see the dev messages right away
            print("Wings: dev frontend \(folder.path), reloading on changes")
        case .ignored(let reason):
            print("Wings: \(reason)")
        }
        self.assets = AssetResolver(root: root)
        self.watchedFrontend = watched
        self.options = options
        self.platform = platform
        self.transport = transport ?? BridgeTransport.resolve(platformDefault: platformDefaultTransport)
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
        platform.run { [unowned self] in self.launch() }
        exit(0)
    }

    // MARK: Windows

    /// The window with this label ("main" is the first one).
    public func window(_ label: String) -> WingsWindow? {
        windows.first { $0.label == label }
    }

    /// The window whose page called the running command, stream or event listener (see `CommandContext`);
    /// nil outside of a handler, or if the window has closed meanwhile.
    public var callingWindow: WingsWindow? {
        CommandContext.current.flatMap { window($0.windowLabel) }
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
            environment: WindowEnvironment(invokeKey: invokeKey, allowedOrigins: allowedOrigins, assets: assets, transport: transport)
        )
        if resolvedLabel == "main" {
            window.onLoad = { [unowned self] _ in
                if self.watchedFrontend != nil { print("Wings: page loaded") }
                self.onLoad?(self)
            }
        }
        windows.append(window)
        windowsWereOpen = true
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
        platform.quit()
    }

    /// Sends an event to `wings.listen(name, …)` callbacks in every window. To reach one window,
    /// use `window(label)?.emit(…)`. A payload that can't be encoded is reported on stderr and not sent.
    /// - Precondition: `event` follows `EventName` (letters, digits, `-/:_`), the same rule as in the page.
    public func emit<Payload: Encodable>(_ event: String, _ payload: Payload) {
        guard let script = eventScript(event, payload) else { return }
        windows.forEach { $0.platformWindow.runScript(script) }
    }

    /// The script that delivers `event`, or nil – with a message on stderr – when the payload can't be
    /// encoded (e.g. `Double.nan`): nobody waits for an event, so a dropped one must at least be visible.
    func eventScript<Payload: Encodable>(_ event: String, _ payload: Payload) -> String? {
        precondition(EventName.isValid(event), "Invalid event name '\(event)': use only \(EventName.allowedCharacters).")
        do {
            return try BridgeMessage.eventScript(event, payload: payload)
        } catch {
            reportProblem("event '\(event)' was not sent, its payload can't be encoded: \(error)")
            return nil
        }
    }

    /// Sends a typed event from a shared module to every window (`Wings.events(Event.self)` in a Swift frontend).
    public func emit<Event: WingsEvent & Encodable>(_ event: Event) {
        emit(Event.name, event)
    }

    /// The window the user works in: the key window, or – while the app isn't active – the
    /// front-most one; else the main window. Menu events (`AppMenuItem.emit`) go here.
    public var keyWindow: WingsWindow? {
        windows.first(where: \.isKey) ?? windows.first(where: \.platformWindow.isFront) ?? mainWindow
    }

    // MARK: Launch

    /// Called once the event loop runs (internal for tests: `run()` never returns).
    func launch() {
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

        platform.installMenus(appName: appName, menus: menus) { [unowned self] event in
            self.keyWindow?.emit(event, Optional<String>.none)
        }

        launched = true
        showTray()
        openWindow("main", options: options)
        for pending in pendingWindows {
            openWindow(pending.label, options: pending.options, path: pending.path)
        }
        pendingWindows.removeAll()

        if let watchedFrontend {
            let watcher = FolderWatcher(root: watchedFrontend) { [weak self] in
                await MainActor.run { self?.frontendChanged() }
            }
            watcher.start()
            frontendWatcher = watcher
        }
    }

    /// Dev mode: shows the new frontend, or – over the running page – why building it failed.
    func frontendChanged() {
        if let script = buildErrorScript() {
            print("Wings: frontend build failed, keeping the page")
            windows.forEach { $0.platformWindow.runScript(script) }
        } else {
            print("Wings: frontend changed, reloading")
            reload()
        }
    }

    /// Shows the last failed frontend build in the page; nil if there is none (or not in dev mode).
    func buildErrorScript() -> String? {
        watchedFrontend.flatMap(DevBuildError.read).map(DevBuildError.overlayScript)
    }

    private func showTray() {
        var resolved = tray
        resolved?.items = StandardMenus.resolvingEvents(tray?.items ?? []) { [unowned self] event in
            self.keyWindow?.emit(event, Optional<String>.none)
        }
        isTrayShown = platform.setTray(resolved)
        // Without an icon on screen nobody could bring a windowless app back.
        platform.quitsWithLastWindow = !(isTrayShown && tray?.keepsAppRunning == true)
        if platform.quitsWithLastWindow, windowsWereOpen, windows.isEmpty { quit() }
    }

    var appName: String {
        platform.bundleName ?? options.title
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
                    var message = (error as? JavaScriptError)?.message ?? "\(error)"
                    // WebKit drops the call when the spec awaits a promise nothing can settle.
                    if message.contains("no longer reachable") {
                        message = "the spec never finished: it awaits a promise that can never settle"
                    }
                    print(PageTestRunner.errorLine(message))
                }
                StandardOutput.flush()
                exit(0)
            }
        }
    }

    /// The answer to a dialog in a page-spec process (cancelled if the spec gave none); nil in a normal run and
    /// for a `native` answer, which lets the real dialog appear.
    func nextTestAnswer() -> PageTestRunner.DialogAnswer? {
        guard let answers = testAnswers else { return nil }
        guard let next = answers.first else { return PageTestRunner.DialogAnswer() }
        testAnswers = Array(answers.dropFirst())
        return next.native == true ? nil : next
    }

    /// Commands behind `host.*` in page specs (only registered in a spec process).
    private func registerTestCommands(opened: OpenedURLs) {
        testCommands = PageTestRunner.hostCommands
        testAnswers = []
        commands.register(PageTestRunner.answerDialogsCommand) { @MainActor [weak self] (arguments: PageTestRunner.DialogAnswers) -> Bool in
            self?.testAnswers = arguments.answers
            return true
        }
        commands.register(PageTestRunner.closeDialogCommand) { @MainActor [weak self] (arguments: PageTestRunner.CloseDialog) -> Bool in
            self?.platform.closeNativeDialog(ok: arguments.ok) ?? false
        }
        commands.register(PageTestRunner.openedExternallyCommand) { opened.all }
        commands.register(PageTestRunner.openStreamsCommand) { [weak self] (arguments: PageTestRunner.WindowLabel) async -> Int in
            guard let streams = await MainActor.run(body: { self?.window(arguments.label)?.streams }) else { return 0 }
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
        commands.register(PageTestRunner.menusCommand) { @MainActor [weak self] () -> [PageTestRunner.MenuInfo] in
            self?.platform.menuInfo() ?? []
        }
        commands.register(PageTestRunner.performMenuCommand) { @MainActor [weak self] (arguments: PageTestRunner.MenuPath) throws -> Bool in
            try self?.platform.performMenuItem(arguments.path)
            return true
        }
    }
}

// MARK: - Plumbing

/// URLs handed to `openExternally` during a page spec.
private final class OpenedURLs: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [String] = []

    func append(_ url: String) { lock.withLock { urls.append(url) } }
    var all: [String] { lock.withLock { urls } }
}

// MARK: - Platform choice

#if os(macOS)
@MainActor private func makeCurrentPlatform() -> any Platform { MacPlatform() }
/// WKScriptMessage with reply: about 2× faster than fetch and knows the sending frame (docs/BENCHMARKS.md).
private let platformDefaultTransport = BridgeTransport.message
#elseif os(Linux)
@MainActor private func makeCurrentPlatform() -> any Platform { LinuxPlatform() }
/// WebKitGTK's message handler doesn't tell which frame or origin sent a message (board card 81).
private let platformDefaultTransport = BridgeTransport.fetch
#elseif os(Windows)
@MainActor private func makeCurrentPlatform() -> any Platform { WindowsPlatform() }
/// WebView2's `postMessage` has no reply (board card 82).
private let platformDefaultTransport = BridgeTransport.fetch
#else
@MainActor private func makeCurrentPlatform() -> any Platform { UnsupportedPlatform() }
private let platformDefaultTransport = BridgeTransport.fetch
#endif
