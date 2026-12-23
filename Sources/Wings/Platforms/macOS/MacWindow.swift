//
//  MacWindow.swift
//  Wings
//
//  macOS window: an NSWindow with a WKWebView, the bridge script, the `wings://` scheme handler and
//  the navigation rules, wired to the shared `WebViewSetup`.
//

#if os(macOS)
import AppKit
import UniformTypeIdentifiers
import WebKit

@MainActor
final class MacWindow: NSObject, PlatformWindow, NSWindowDelegate {
    weak var delegate: (any PlatformWindowDelegate)?
    let nsWindow: NSWindow
    let webView: WKWebView
    private let navigation: NavigationDelegate

    init(options: WindowOptions, setup: WebViewSetup) {
        let configuration = WKWebViewConfiguration()
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: setup.bridgeScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if setup.transport == .message {
            controller.addScriptMessageHandler(ScriptHandler(ipc: setup.ipc), contentWorld: .page, name: "wings")
        }
        configuration.userContentController = controller
        configuration.setURLSchemeHandler(SchemeHandler(scheme: setup.scheme), forURLScheme: setup.schemeName)

        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isInspectable = setup.developerTools
        nsWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: options.width, height: options.height),
            styleMask: options.styleMask, backing: .buffered, defer: false
        )
        navigation = NavigationDelegate(policy: setup.navigation)
        super.init()

        navigation.window = self
        webView.navigationDelegate = navigation
        webView.uiDelegate = navigation
        nsWindow.title = options.title
        nsWindow.isReleasedWhenClosed = false
        nsWindow.delegate = self
        options.apply(to: nsWindow, webView: webView)
        nsWindow.contentView = webView
        nsWindow.center()
        nsWindow.makeKeyAndOrderFront(nil)
    }

    var title: String {
        get { nsWindow.title }
        set { nsWindow.title = newValue }
    }

    var url: URL? { webView.url }
    var isKey: Bool { nsWindow.isKeyWindow }
    var isFront: Bool { NSApp.orderedWindows.first(where: \.isVisible) === nsWindow }

    func load(_ url: URL) {
        webView.load(URLRequest(url: url))
    }

    func runScript(_ script: String) {
        webView.evaluateJavaScript(script)
    }

    func evaluate(_ functionBody: String) async throws -> Any? {
        do {
            return try await webView.callAsyncJavaScript(functionBody, contentWorld: .page)
        } catch {
            let message = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
            throw JavaScriptError(message: message ?? "\(error)")
        }
    }

    func reload() { webView.reload() }
    func focus() { nsWindow.makeKeyAndOrderFront(nil) }
    func close() { nsWindow.close() }

    func chooseFiles(_ dialog: FileDialog) async -> [URL] {
        let types = dialog.filters.flatMap(\.extensions).compactMap { UTType(filenameExtension: $0) }
        if case .saveFile(let name) = dialog.kind {
            let panel = NSSavePanel()
            // Sheets have no title bar.
            panel.message = dialog.title
            panel.allowedContentTypes = types
            if let name { panel.nameFieldStringValue = name }
            let response = await panel.beginSheetModal(for: nsWindow)
            return response == .OK ? panel.url.map { [$0] } ?? [] : []
        }
        let panel = NSOpenPanel()
        panel.message = dialog.title
        panel.canChooseFiles = dialog.kind != .openFolder
        panel.canChooseDirectories = dialog.kind == .openFolder
        panel.canCreateDirectories = dialog.kind == .openFolder
        panel.allowsMultipleSelection = dialog.kind == .openFiles
        if dialog.kind != .openFolder { panel.allowedContentTypes = types }
        let response = await panel.beginSheetModal(for: nsWindow)
        return response == .OK ? panel.urls : []
    }

    func show(_ dialog: MessageDialog) async -> Bool {
        let alert = NSAlert()
        alert.messageText = dialog.title
        alert.informativeText = dialog.message
        alert.alertStyle = switch dialog.style {
        case .info: .informational
        case .warning: .warning
        case .error: .critical
        }
        alert.addButton(withTitle: "OK")
        if dialog.isQuestion { alert.addButton(withTitle: "Cancel") }
        return await alert.beginSheetModal(for: nsWindow) == .alertFirstButtonReturn
    }

    var testInfo: PageTestRunner.WindowInfo {
        PageTestRunner.WindowInfo(
            label: "", title: title, url: url?.absoluteString ?? "",
            width: Double(nsWindow.contentLayoutRect.width), height: Double(nsWindow.contentLayoutRect.height),
            minWidth: Double(nsWindow.contentMinSize.width), minHeight: Double(nsWindow.contentMinSize.height),
            titlebarTransparent: nsWindow.titlebarAppearsTransparent, titleVisible: nsWindow.titleVisibility == .visible,
            fullSizeContent: nsWindow.styleMask.contains(.fullSizeContentView), opaque: nsWindow.isOpaque,
            isKey: isKey, isFront: isFront
        )
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        webView.stopLoading()
        delegate?.windowDidClose()
    }
}

extension WindowOptions {
    var styleMask: NSWindow.StyleMask {
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if resizable { style.insert(.resizable) }
        if titleBar != .standard { style.insert(.fullSizeContentView) }
        return style
    }

    @MainActor
    func apply(to window: NSWindow, webView: WKWebView) {
        if minWidth != nil || minHeight != nil {
            window.contentMinSize = NSSize(width: minWidth ?? 0, height: minHeight ?? 0)
        }
        switch titleBar {
        case .standard:
            break
        case .transparent:
            window.titlebarAppearsTransparent = true
        case .hidden:
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
        }
        if transparent {
            window.isOpaque = false
            window.backgroundColor = .clear
            webView.underPageBackgroundColor = .clear
            webView.setValue(false, forKey: "drawsBackground")
        }
    }
}

// MARK: - WebKit plumbing

/// Applies the setup's `NavigationPolicy` to every navigation and to new windows (`target="_blank"`,
/// `window.open`) and reports to the window's delegate.
@MainActor
final class NavigationDelegate: NSObject, WKNavigationDelegate, WKUIDelegate {
    let policy: NavigationPolicy
    weak var window: MacWindow?

    init(policy: NavigationPolicy) {
        self.policy = policy
    }

    private var delegate: (any PlatformWindowDelegate)? { window?.delegate }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        delegate?.webViewDidFinishLoad()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        delegate?.webViewPageGone()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        delegate?.webViewPageGone()
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        // No target frame means a new window; treat it like the main frame.
        let isMainFrame = action.targetFrame?.isMainFrame ?? true
        switch policy.decide(url, isMainFrame: isMainFrame) {
        case .allow:
            return .allow
        case .openExternally:
            delegate?.webViewOpensExternally(url)
            return .cancel
        case .cancel:
            return .cancel
        }
    }

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // We never hand WebKit a web view: our own pages get a new Wings window (with the bridge),
        // web links go to the browser.
        guard let url = action.request.url else { return nil }
        switch policy.decide(url, isMainFrame: true) {
        case .allow: delegate?.webViewRequestsWindow(for: url)
        case .openExternally: delegate?.webViewOpensExternally(url)
        case .cancel: break
        }
        return nil
    }
}

/// Transport `.message`: passes each message with the sending frame's origin to the `IPCEndpoint` and
/// answers through the reply handler (the JS promise). All checks live in `Dispatcher`.
@MainActor
final class ScriptHandler: NSObject, WKScriptMessageHandlerWithReply {
    let ipc: IPCEndpoint

    init(ipc: IPCEndpoint) {
        self.ipc = ipc
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor (Any?, String?) -> Void
    ) {
        let frame = message.frameInfo
        let accepted = ipc.handleMessage(
            body: message.body, origin: Self.url(of: frame.securityOrigin), isMainFrame: frame.isMainFrame
        ) { reply in
            await replyHandler(reply, nil)
        }
        if !accepted { replyHandler(nil, "Malformed wings message") }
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

/// Copies `wings://` requests into the shared `AppScheme` and its responses back into WebKit.
@MainActor
final class SchemeHandler: NSObject, WKURLSchemeHandler {
    let scheme: AppScheme
    /// Tasks WebKit stopped (page gone, fetch aborted); answering them would raise an exception.
    private var stopped: Set<ObjectIdentifier> = []

    init(scheme: AppScheme) {
        self.scheme = scheme
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let request = IPCRequest(
            method: task.request.httpMethod ?? "GET",
            url: url,
            headers: task.request.allHTTPHeaderFields ?? [:],
            body: task.request.httpBody ?? Self.read(task.request.httpBodyStream)
        )
        let pending = PendingTask(task)
        let immediate = scheme.handle(request) { [weak self] response in
            await MainActor.run {
                guard let self, self.stopped.remove(ObjectIdentifier(pending.task)) == nil else { return }
                Self.send(response, for: url, to: pending.task)
            }
        }
        if let immediate { Self.send(immediate, for: url, to: task) }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        stopped.insert(ObjectIdentifier(task))
    }

    private static func send(_ response: IPCResponse, for url: URL, to task: any WKURLSchemeTask) {
        let http = HTTPURLResponse(url: url, statusCode: response.status, httpVersion: "HTTP/1.1", headerFields: response.headers)!
        task.didReceive(http)
        if !response.body.isEmpty { task.didReceive(response.body) }
        task.didFinish()
    }

    /// A scheme task travelling to the answer; only touched on the main actor.
    private struct PendingTask: @unchecked Sendable {
        let task: any WKURLSchemeTask
        init(_ task: any WKURLSchemeTask) { self.task = task }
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
