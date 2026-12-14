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

    public init(title: String, width: Double = 900, height: Double = 600, resizable: Bool = true, developerTools: Bool = true) {
        self.title = title
        self.width = width
        self.height = height
        self.resizable = resizable
        self.developerTools = developerTools
    }
}

@MainActor
public final class WingsApp: NSObject {
    public static let scheme = "wings"

    public let commands = CommandRegistry()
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

    /// - Parameter frontend: Folder with `index.html` (and JS, CSS, Wasm …).
    public init(frontend: URL, options: WindowOptions) {
        self.assets = AssetResolver(root: frontend)
        self.options = options
        super.init()
    }

    /// Shows the window and runs the app until the window closes.
    public func run() -> Never {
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
    public func emit<Payload: Encodable>(_ event: String, _ payload: Payload) {
        guard let webView, let script = try? BridgeMessage.eventScript(event, payload: payload) else { return }
        webView.evaluateJavaScript(script)
    }

    // MARK: Window

    private func openWindow() {
        let configuration = WKWebViewConfiguration()
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(
            source: BridgeMessage.bridgeScript(invokeKey: invokeKey), injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        controller.addScriptMessageHandler(
            ScriptHandler(dispatcher: Dispatcher(
                registry: commands,
                allowedOrigins: [Origin(scheme: Self.scheme, host: "app")],
                invokeKey: invokeKey
            )),
            contentWorld: .page, name: "wings"
        )
        configuration.userContentController = controller
        configuration.setURLSchemeHandler(SchemeHandler(assets: assets), forURLScheme: Self.scheme)

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isInspectable = options.developerTools
        navigation.onFinish = { [unowned self] in self.onLoad?(self) }
        webView.navigationDelegate = navigation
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

        webView.load(URLRequest(url: URL(string: "\(Self.scheme)://app/")!))
        NSApp.activate()
    }
}

// MARK: - AppKit plumbing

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

@MainActor
private final class NavigationDelegate: NSObject, WKNavigationDelegate {
    var onFinish: (() -> Void)?

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        onFinish?()
    }
}

/// Receives `wings.invoke` calls, turns them into an `InvokeRequest` (with the sending frame's
/// origin) and answers through the reply handler (the JS promise). All checks live in `Dispatcher`.
@MainActor
private final class ScriptHandler: NSObject, WKScriptMessageHandlerWithReply {
    let dispatcher: Dispatcher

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
        Task {
            replyHandler(await dispatcher.dispatch(request), nil)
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

/// Serves `wings://app/<path>` from the frontend folder.
private final class SchemeHandler: NSObject, WKURLSchemeHandler {
    let assets: AssetResolver

    init(assets: AssetResolver) {
        self.assets = assets
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        guard let file = assets.file(for: url.path), let data = try? Data(contentsOf: file) else {
            let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil)!
            task.didReceive(response)
            task.didReceive(Data("Not found".utf8))
            task.didFinish()
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": AssetResolver.mimeType(for: file),
            "Content-Length": String(data.count),
            "Cache-Control": "no-cache"
        ])!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}
#endif
