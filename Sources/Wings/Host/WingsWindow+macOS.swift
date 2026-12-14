//
//  WingsWindow+macOS.swift
//  Wings
//
//  One window: an NSWindow with its own WKWebView, bridge, scheme handler and streams. `WingsApp`
//  opens and tracks them; commands and event listeners are shared by all windows of an app.
//

#if os(macOS)
import AppKit
import WebKit

/// A window of a Wings app. `app.mainWindow` is the first one; `app.openWindow(…)` opens more.
@MainActor
public final class WingsWindow: NSObject, NSWindowDelegate {
    /// Unique within the app; the first window is "main".
    public let label: String
    public let options: WindowOptions
    /// Streams this window's page has open; closed when its page reloads, navigates or the window closes.
    let streams = StreamTable()

    let nsWindow: NSWindow
    let webView: WKWebView
    private let navigation = NavigationDelegate()
    private unowned let app: WingsApp

    /// Called each time this window's page finished loading.
    var onLoad: (@MainActor (WingsWindow) -> Void)?

    init(app: WingsApp, label: String, options: WindowOptions, url: URL, environment: WindowEnvironment) {
        self.app = app
        self.label = label
        self.options = options

        let configuration = WKWebViewConfiguration()
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: BridgeMessage.bridgeScript(invokeKey: environment.invokeKey), injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        controller.addScriptMessageHandler(
            ScriptHandler(dispatcher: Dispatcher(
                registry: app.commands,
                events: app.events,
                streams: streams,
                allowedOrigins: environment.allowedOrigins,
                invokeKey: environment.invokeKey
            )),
            contentWorld: .page, name: "wings"
        )
        configuration.userContentController = controller
        configuration.setURLSchemeHandler(
            SchemeHandler(
                assets: environment.assets, host: WingsApp.appOrigin.host, contentSecurityPolicy: options.contentSecurityPolicy,
                ipc: .init(registry: app.commands, allowedOrigins: environment.allowedOrigins, invokeKey: environment.invokeKey)
            ),
            forURLScheme: WingsApp.scheme
        )

        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isInspectable = options.developerTools
        nsWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: options.width, height: options.height),
            styleMask: options.styleMask, backing: .buffered, defer: false
        )
        super.init()

        navigation.policy = NavigationPolicy(allowedOrigins: environment.allowedOrigins)
        navigation.onFinish = { [unowned self] in self.onLoad?(self) }
        // A new document (reload, navigation) or a crashed web process can't read its streams anymore.
        navigation.onPageGone = { [streams] in Task { await streams.cancelAll() } }
        navigation.openExternally = { [unowned app] url in app.openExternally(url) }
        navigation.openWindow = { [unowned app, options] url in
            var derived = options
            derived.title = app.options.title
            app.openWindow(options: derived, path: url.path(percentEncoded: true) + (url.query.map { "?" + $0 } ?? ""))
        }
        webView.navigationDelegate = navigation
        webView.uiDelegate = navigation

        nsWindow.title = options.title
        nsWindow.isReleasedWhenClosed = false
        nsWindow.delegate = self
        options.apply(to: nsWindow, webView: webView)
        nsWindow.contentView = webView
        nsWindow.center()
        nsWindow.makeKeyAndOrderFront(nil)
        webView.load(URLRequest(url: url))
    }

    // MARK: Public API

    public var title: String {
        get { nsWindow.title }
        set { nsWindow.title = newValue }
    }

    /// The page's current URL.
    public var url: URL? { webView.url }

    public var isKey: Bool { nsWindow.isKeyWindow }

    /// Sends an event to `wings.listen(name, …)` callbacks in this window's page only.
    /// - Precondition: `event` follows `EventName`.
    public func emit<Payload: Encodable>(_ event: String, _ payload: Payload) {
        precondition(EventName.isValid(event), "Invalid event name '\(event)': use only \(EventName.allowedCharacters).")
        guard let script = try? BridgeMessage.eventScript(event, payload: payload) else { return }
        webView.evaluateJavaScript(script)
    }

    /// Sends a typed event to this window's page only.
    public func emit<Event: WingsEvent & Encodable>(_ event: Event) {
        emit(Event.name, event)
    }

    /// Runs JavaScript in this window's page as the body of an async function.
    public func evaluate(_ functionBody: String) async throws -> Any? {
        try await webView.callAsyncJavaScript(functionBody, contentWorld: .page)
    }

    public func reload() {
        webView.reload()
    }

    /// Brings the window to the front and makes it key.
    public func focus() {
        nsWindow.makeKeyAndOrderFront(nil)
    }

    public func close() {
        nsWindow.close()
    }

    // MARK: NSWindowDelegate

    public func windowWillClose(_ notification: Notification) {
        Task { [streams] in await streams.cancelAll() }
        webView.stopLoading()
        app.windowDidClose(self)
    }
}

/// What every window of an app shares.
struct WindowEnvironment {
    let invokeKey: String
    let allowedOrigins: Set<Origin>
    let assets: AssetResolver
}

// MARK: - WebKit plumbing

/// Applies `NavigationPolicy` to every navigation and to new windows (`target="_blank"`,
/// `window.open`): our own pages open in a new Wings window, links to the web go to the browser.
@MainActor
final class NavigationDelegate: NSObject, WKNavigationDelegate, WKUIDelegate {
    var policy = NavigationPolicy(allowedOrigins: [])
    var onFinish: (() -> Void)?
    var onPageGone: (() -> Void)?
    var openExternally: ((URL) -> Void)?
    var openWindow: ((URL) -> Void)?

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
        // We never hand WebKit a web view: our own pages get a new Wings window (with the bridge),
        // web links go to the browser.
        guard let url = action.request.url else { return nil }
        switch policy.decide(url, isMainFrame: true) {
        case .allow: openWindow?(url)
        case .openExternally: openExternally?(url)
        case .cancel: break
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
final class ScriptHandler: NSObject, WKScriptMessageHandlerWithReply {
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
final class SchemeHandler: NSObject, WKURLSchemeHandler {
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
