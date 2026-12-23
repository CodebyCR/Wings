//
//  WingsWindow.swift
//  Wings
//
//  One window of a Wings app: a platform window with its own webview, bridge, scheme and streams.
//  `WingsApp` opens and tracks them; commands and event listeners are shared by all windows.
//  Platform independent; the toolkit sits behind `PlatformWindow`.
//

import Foundation

/// A window of a Wings app. `app.mainWindow` is the first one; `app.openWindow(…)` opens more.
@MainActor
public final class WingsWindow {
    /// Unique within the app; the first window is "main".
    public let label: String
    public let options: WindowOptions
    /// Streams this window's page has open; closed when its page reloads, navigates or the window closes.
    let streams = StreamTable()
    let platformWindow: any PlatformWindow
    private unowned let app: WingsApp

    /// Called each time this window's page finished loading.
    var onLoad: (@MainActor (WingsWindow) -> Void)?

    init(app: WingsApp, label: String, options: WindowOptions, url: URL, environment: WindowEnvironment) {
        self.app = app
        self.label = label
        self.options = options
        let ipc = IPCEndpoint(dispatcher: Dispatcher(
            registry: app.commands, events: app.events, streams: streams,
            allowedOrigins: environment.allowedOrigins, invokeKey: environment.invokeKey,
            capabilities: options.capabilities.allowing(commands: app.testCommands),
            windowLabel: label
        ))
        let setup = WebViewSetup(
            bridgeScript: BridgeMessage.bridgeScript(invokeKey: environment.invokeKey, transport: environment.transport),
            transport: environment.transport,
            schemeName: WingsApp.scheme,
            scheme: AppScheme(
                assets: environment.assets, appHost: WingsApp.appOrigin.host,
                contentSecurityPolicy: options.contentSecurityPolicy, ipc: ipc
            ),
            ipc: ipc,
            navigation: NavigationPolicy(allowedOrigins: environment.allowedOrigins),
            developerTools: options.developerTools
        )
        platformWindow = app.platform.makeWindow(options: options, setup: setup)
        platformWindow.delegate = self
        platformWindow.load(url)
    }

    // MARK: Public API

    public var title: String {
        get { platformWindow.title }
        set { platformWindow.title = newValue }
    }

    /// The page's current URL.
    public var url: URL? { platformWindow.url }

    /// Has keyboard focus.
    public var isKey: Bool { platformWindow.isKey }

    /// Sends an event to `wings.listen(name, …)` callbacks in this window's page only.
    /// A payload that can't be encoded is reported on stderr and not sent.
    /// - Precondition: `event` follows `EventName`.
    public func emit<Payload: Encodable>(_ event: String, _ payload: Payload) {
        guard let script = app.eventScript(event, payload) else { return }
        platformWindow.runScript(script)
    }

    /// Sends a typed event to this window's page only.
    public func emit<Event: WingsEvent & Encodable>(_ event: Event) {
        emit(Event.name, event)
    }

    /// Runs JavaScript in this window's page as the body of an async function.
    public func evaluate(_ functionBody: String) async throws -> Any? {
        try await platformWindow.evaluate(functionBody)
    }

    public func reload() {
        platformWindow.reload()
    }

    /// Brings the window to the front and makes it key.
    public func focus() {
        platformWindow.focus()
    }

    public func close() {
        platformWindow.close()
    }

    var testInfo: PageTestRunner.WindowInfo {
        var info = platformWindow.testInfo
        info.label = label
        return info
    }
}

extension WingsWindow: PlatformWindowDelegate {
    public func webViewDidFinishLoad() {
        if let script = app.buildErrorScript() { platformWindow.runScript(script) }
        onLoad?(self)
    }

    public func webViewPageGone() {
        streams.pageGone()
    }

    public func webViewRequestsWindow(for url: URL) {
        var derived = options
        derived.title = app.options.title
        app.openWindow(options: derived, path: url.path(percentEncoded: true) + (url.query.map { "?" + $0 } ?? ""))
    }

    public func webViewOpensExternally(_ url: URL) {
        app.openExternally(url)
    }

    public func windowDidClose() {
        streams.pageGone()
        app.windowDidClose(self)
    }
}

/// What every window of an app shares.
struct WindowEnvironment {
    let invokeKey: String
    let allowedOrigins: Set<Origin>
    let assets: AssetResolver
    let transport: BridgeTransport
}
