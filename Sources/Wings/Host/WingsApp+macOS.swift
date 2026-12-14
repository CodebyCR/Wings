//
//  WingsApp+macOS.swift
//  Wings
//
//  macOS host: an AppKit window with a WKWebView (the system webview, nothing bundled),
//  the bridge script and a `wings://` scheme that serves the frontend folder.
//

#if os(macOS)
import AppKit
import WebKit

public struct WindowOptions: Sendable {
    public var title: String
    public var width: Double
    public var height: Double
    public var resizable: Bool
    /// Enables the Web Inspector (right click → Inspect Element).
    public var developerTools: Bool
    /// Sent as `Content-Security-Policy` with every `wings://app` response; nil sends none.
    /// Not applied in dev mode: the dev server sends its own headers.
    public var contentSecurityPolicy: String?
    /// Dev mode: load the frontend from this dev server (e.g. Vite, `http://localhost:5173`) for hot
    /// reload. Debug builds only; `WINGS_DEV_URL` overrides it. See `DevServer`.
    public var devServerURL: URL?

    public init(
        title: String, width: Double = 900, height: Double = 600, resizable: Bool = true,
        developerTools: Bool = true, contentSecurityPolicy: String? = ContentSecurityPolicy.default,
        devServerURL: URL? = nil
    ) {
        self.title = title
        self.width = width
        self.height = height
        self.resizable = resizable
        self.developerTools = developerTools
        self.contentSecurityPolicy = contentSecurityPolicy
        self.devServerURL = devServerURL
    }
}

@MainActor
public final class WingsApp: NSObject {
    public static let scheme = "wings"
    /// The only origin that may run commands and stay in the window.
    public static let appOrigin = Origin(scheme: scheme, host: "app")

    public let commands = CommandRegistry()
    /// Events the page sends with `wings.emit(name, payload)`: `app.events.listen(name) { (p: T) in … }`.
    public let events = EventHub()
    /// Streams the page has open; closed when the page reloads or navigates.
    let streams = StreamTable()
    public let options: WindowOptions
    /// Secret the bridge script sends with every invoke; new for each app instance.
    private let invokeKey = Dispatcher.makeInvokeKey()
    private let assets: AssetResolver

    private var window: NSWindow?
    private var webView: WKWebView?
    private let delegate = AppDelegate()
    private let navigation = NavigationDelegate()

    /// Called on the main actor each time the page finished loading.
    public var onLoad: (@MainActor (WingsApp) -> Void)?

    /// Receives web links the page navigates to (or opens in a new window) instead of the
    /// webview. Defaults to the system's default browser / handler.
    public var openExternally: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }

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

    /// Reloads the page (dev mode does this when the frontend folder changes).
    public func reload() {
        webView?.reload()
    }

    /// Shows the window and runs the app until the window closes.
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
        delegate.onLaunch = { [unowned self] in self.openWindow() }
        application.delegate = delegate
        application.run()
        exit(0)
    }

    /// Runs JavaScript in the page as the body of an async function (`return` and `await` allowed).
    public func evaluate(_ functionBody: String) async throws -> Any? {
        guard let webView else { throw CommandError(code: "no_window", message: "The window is not open yet.") }
        return try await webView.callAsyncJavaScript(functionBody, contentWorld: .page)
    }

    /// Ends the app.
    public func quit() {
        NSApp.terminate(nil)
    }

    /// Sends an event to `wings.listen(name, …)` callbacks in the page.
    /// - Precondition: `event` follows `EventName` (letters, digits, `-/:_`), the same rule as in the page.
    public func emit<Payload: Encodable>(_ event: String, _ payload: Payload) {
        precondition(EventName.isValid(event), "Invalid event name '\(event)': use only \(EventName.allowedCharacters).")
        guard let webView, let script = try? BridgeMessage.eventScript(event, payload: payload) else { return }
        webView.evaluateJavaScript(script)
    }

    /// Sends a typed event from a shared module to the page (`Wings.events(Event.self)` in a Swift frontend).
    public func emit<Event: WingsEvent & Encodable>(_ event: Event) {
        emit(Event.name, event)
    }

    // MARK: Page tests

    /// Child side of `PageTestRunner`: runs one spec in the page once it has loaded, prints the
    /// result line and exits. External links are recorded instead of opening a browser.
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
        commands.register(PageTestRunner.openedExternallyCommand) { opened.all }
        commands.register(PageTestRunner.openStreamsCommand) { [streams] in await streams.openCount }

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

    // MARK: Window

    private func openWindow() {
        var startURL = URL(string: "\(Self.scheme)://app/")!
        var allowedOrigins: Set<Origin> = [Self.appOrigin]
        switch DevServer.resolve(configured: options.devServerURL) {
        case .bundled:
            break
        case .devServer(let url):
            startURL = url
            if let origin = Origin(url) { allowedOrigins.insert(origin) }
            print("Wings: dev mode, loading \(url.absoluteString)")
        case .ignored(let reason):
            print("Wings: \(reason)")
        }

        let configuration = WKWebViewConfiguration()
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: BridgeMessage.bridgeScript(invokeKey: invokeKey), injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        controller.addScriptMessageHandler(
            ScriptHandler(dispatcher: Dispatcher(
                registry: commands,
                events: events,
                streams: streams,
                allowedOrigins: allowedOrigins,
                invokeKey: invokeKey
            )),
            contentWorld: .page, name: "wings"
        )
        configuration.userContentController = controller
        configuration.setURLSchemeHandler(
            SchemeHandler(
                assets: assets, host: Self.appOrigin.host, contentSecurityPolicy: options.contentSecurityPolicy,
                ipc: .init(registry: commands, allowedOrigins: allowedOrigins, invokeKey: invokeKey)
            ),
            forURLScheme: Self.scheme
        )

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isInspectable = options.developerTools
        navigation.policy = NavigationPolicy(allowedOrigins: allowedOrigins)
        navigation.onFinish = { [unowned self] in
            if self.watchedFrontend != nil { print("Wings: page loaded") }
            self.onLoad?(self)
        }
        // A new document (reload, navigation) or a crashed web process can't read its streams anymore.
        navigation.onPageGone = { [streams] in Task { await streams.cancelAll() } }
        navigation.openExternally = { [unowned self] url in self.openExternally(url) }
        webView.navigationDelegate = navigation
        webView.uiDelegate = navigation
        self.webView = webView

        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if options.resizable { style.insert(.resizable) }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: options.width, height: options.height),
            styleMask: style, backing: .buffered, defer: false
        )
        window.title = options.title
        window.contentView = webView
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window

        webView.load(URLRequest(url: startURL))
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

/// Applies `NavigationPolicy` to every navigation and to new windows (`target="_blank"`,
/// `window.open`): Wings has one window per page, links to the web go to the browser.
@MainActor
private final class NavigationDelegate: NSObject, WKNavigationDelegate, WKUIDelegate {
    var policy = NavigationPolicy(allowedOrigins: [])
    var onFinish: (() -> Void)?
    var onPageGone: (() -> Void)?
    var openExternally: ((URL) -> Void)?

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        onFinish?()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        onPageGone?()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        onPageGone?()
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        // No target frame means a new window; treat it like the main frame.
        let isMainFrame = action.targetFrame?.isMainFrame ?? true
        return apply(policy.decide(url, isMainFrame: isMainFrame), to: url)
    }

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // Our own pages in a new window aren't supported yet (M3 #15); only web links go anywhere.
        if let url = action.request.url, policy.decide(url, isMainFrame: true) == .openExternally {
            openExternally?(url)
        }
        return nil
    }

    private func apply(_ decision: NavigationDecision, to url: URL) -> WKNavigationActionPolicy {
        switch decision {
        case .allow:
            return .allow
        case .openExternally:
            openExternally?(url)
            return .cancel
        case .cancel:
            return .cancel
        }
    }
}

/// Receives `wings.invoke` calls, turns them into an `InvokeRequest` (with the sending frame's
/// origin) and answers through the reply handler (the JS promise). All checks live in `Dispatcher`.
@MainActor
private final class ScriptHandler: NSObject, WKScriptMessageHandlerWithReply {
    let dispatcher: Dispatcher
    /// Events are delivered in the order the page sent them; commands and streams run in parallel.
    private let events = OrderedLane()

    init(dispatcher: Dispatcher) {
        self.dispatcher = dispatcher
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor (Any?, String?) -> Void
    ) {
        let frame = message.frameInfo
        guard let request = InvokeRequest(
            body: message.body, origin: Self.url(of: frame.securityOrigin), isMainFrame: frame.isMainFrame
        ) else {
            replyHandler(nil, "Malformed wings message")
            return
        }
        let dispatcher = dispatcher
        if request.kind == .emit {
            events.append {
                let reply = await dispatcher.dispatch(request)
                await replyHandler(reply, nil)
            }
        } else {
            Task {
                replyHandler(await dispatcher.dispatch(request), nil)
            }
        }
    }

    /// `WKSecurityOrigin` as a URL; port 0 means the scheme's default.
    private static func url(of origin: WKSecurityOrigin) -> URL? {
        var components = URLComponents()
        components.scheme = origin.protocol
        components.host = origin.host
        if origin.port != 0 { components.port = origin.port }
        return components.url
    }
}

/// Serves `wings://app/<path>` from the frontend folder, with the app's CSP, and binary commands on
/// `wings://ipc/<command>` (see `BinaryIPC`). Other hosts (`wings://evil/`) get a 404, so they never
/// become a second origin.
@MainActor
private final class SchemeHandler: NSObject, WKURLSchemeHandler {
    struct IPC {
        let registry: CommandRegistry
        let allowedOrigins: Set<Origin>
        let invokeKey: String
    }

    let assets: AssetResolver
    let host: String
    let contentSecurityPolicy: String?
    let ipc: IPC
    /// Tasks WebKit stopped (page gone, fetch aborted); answering them would raise an exception.
    private var stopped: Set<ObjectIdentifier> = []

    init(assets: AssetResolver, host: String, contentSecurityPolicy: String?, ipc: IPC) {
        self.assets = assets
        self.host = host
        self.contentSecurityPolicy = contentSecurityPolicy
        self.ipc = ipc
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        if url.host()?.lowercased() == BinaryIPC.host {
            handleIPC(task, url: url)
            return
        }
        guard url.host()?.lowercased() == host,
              let file = assets.file(for: url.path), let data = try? Data(contentsOf: file) else {
            let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil)!
            task.didReceive(response)
            task.didReceive(Data("Not found".utf8))
            task.didFinish()
            return
        }
        var headers = [
            "Content-Type": AssetResolver.mimeType(for: file),
            "Content-Length": String(data.count),
            "Cache-Control": "no-cache"
        ]
        headers["Content-Security-Policy"] = contentSecurityPolicy
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        stopped.insert(ObjectIdentifier(task))
    }

    private func handleIPC(_ task: any WKURLSchemeTask, url: URL) {
        let request = IPCRequest(
            method: task.request.httpMethod ?? "GET",
            url: url,
            headers: task.request.allHTTPHeaderFields ?? [:],
            body: task.request.httpBody ?? Self.read(task.request.httpBodyStream)
        )
        let ipc = ipc
        let id = ObjectIdentifier(task)
        Task {
            let response = await BinaryIPC.respond(
                to: request, registry: ipc.registry, allowedOrigins: ipc.allowedOrigins, invokeKey: ipc.invokeKey
            )
            guard stopped.remove(id) == nil else { return }
            let http = HTTPURLResponse(url: url, statusCode: response.status, httpVersion: "HTTP/1.1", headerFields: response.headers)!
            task.didReceive(http)
            if !response.body.isEmpty { task.didReceive(response.body) }
            task.didFinish()
        }
    }

    /// WebKit hands larger bodies (Blobs, big buffers) over as a stream instead of `httpBody`.
    private static func read(_ stream: InputStream?) -> Data {
        guard let stream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
#endif
