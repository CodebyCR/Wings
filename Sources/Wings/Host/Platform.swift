//
//  Platform.swift
//  Wings
//
//  The seam between the platform-independent app (`WingsApp`, `WingsWindow`, the bridge) and a
//  platform's windowing toolkit and webview: AppKit + WKWebView on macOS, later GTK + WebKitGTK on
//  Linux and Win32 + WebView2 on Windows. A platform only moves bytes and events; every decision
//  (what a URL serves, which origin may call, where a link goes) is made by the shared code.
//

import Foundation

/// The windowing toolkit of one operating system.
@MainActor
public protocol Platform: AnyObject {
    /// Starts the event loop, calls `onLaunch` once it runs, and returns when the last window
    /// closed or the app quits.
    func run(onLaunch: @escaping @MainActor () -> Void)
    /// A new, visible window with a webview set up as `setup` describes; nothing loaded yet.
    func makeWindow(options: WindowOptions, setup: WebViewSetup) -> any PlatformWindow
    /// The menu bar (or the platform's equivalent): standard menus plus `menus`. Items of kind
    /// `.emit` call `emit(event)`.
    func installMenus(appName: String, menus: [AppMenu], emit: @escaping @MainActor (String) -> Void)
    /// Hands a URL to the system (default browser, mail app …).
    func openExternally(_ url: URL)
    /// Text on the system clipboard; nil if there is none.
    func clipboardText() async -> String?
    func setClipboardText(_ text: String)
    /// Shows a notification; false if it isn't allowed.
    func showNotification(_ notification: AppNotification, appName: String) async throws -> Bool
    /// Shows, replaces or (nil) removes the tray icon. Its items are all `.action` or `.separator`. Returns
    /// whether an icon is visible now.
    func setTray(_ tray: Tray?) -> Bool
    /// Whether the app ends when its last window closes (the default).
    var quitsWithLastWindow: Bool { get set }
    func quit()
    /// The app's name from its bundle/manifest, if the platform has one.
    var bundleName: String? { get }

    // Page-test support (`host.menus()`, `host.performMenu()`).
    func menuInfo() -> [PageTestRunner.MenuInfo]
    /// Performs the item at "Menu/Item" like a click.
    func performMenuItem(_ path: String) throws
    /// For page tests: presses OK or Cancel in an open native dialog. False if there is none.
    func closeNativeDialog(ok: Bool) -> Bool
}

extension Platform {
    /// Only Windows can; its dialogs are the ones tests need to reach (#71).
    func closeNativeDialog(ok: Bool) -> Bool { false }
}

/// One window with its webview.
@MainActor
public protocol PlatformWindow: AnyObject {
    /// Receives what happens in the webview; set right after `makeWindow`.
    var delegate: (any PlatformWindowDelegate)? { get set }
    var title: String { get set }
    /// The page's current URL.
    var url: URL? { get }
    /// Has keyboard focus.
    var isKey: Bool { get }
    /// Front-most of the app's visible windows (an app started in the background has no key window).
    var isFront: Bool { get }

    func load(_ url: URL)
    /// Runs JavaScript without waiting for a result (events to the page).
    func runScript(_ script: String)
    /// Runs JavaScript as the body of an async function and returns its result.
    func evaluate(_ functionBody: String) async throws -> Any?
    func reload()
    /// Brings the window to the front and gives it keyboard focus.
    func focus()
    func close()
    /// Shows the system's file dialog over the window; empty if cancelled.
    func chooseFiles(_ dialog: FileDialog) async -> [URL]
    /// Shows a message over the window; false if cancelled.
    func show(_ dialog: MessageDialog) async -> Bool

    /// Size, minimum size and title bar as the toolkit reports them (`host.windows()`); `label` is
    /// filled in by `WingsWindow`.
    var testInfo: PageTestRunner.WindowInfo { get }
}

/// What a webview reports back. `WingsWindow` decides what follows.
@MainActor
public protocol PlatformWindowDelegate: AnyObject {
    /// The page (main frame) finished loading.
    func webViewDidFinishLoad()
    /// A new document replaced the page, or the web process crashed: its streams are gone.
    func webViewPageGone()
    /// The page asked for a new window (`target="_blank"`, `window.open`) on an allowed origin.
    func webViewRequestsWindow(for url: URL)
    /// The page navigated (or opened a window) to a URL that belongs to the system browser.
    func webViewOpensExternally(_ url: URL)
    /// The user or the app closed the window.
    func windowDidClose()
}

/// Everything a platform needs to set up one window's webview.
public struct WebViewSetup: Sendable {
    /// Inject at document start, into the main frame only: it holds the invoke key.
    public let bridgeScript: String
    /// With `.message`, register a message handler with reply named "wings" that passes each
    /// message to `ipc.handleMessage`. With `.fetch` register none.
    public let transport: BridgeTransport
    /// Register this URL scheme and answer every request of it with `scheme.handle`. It must be
    /// able to answer cross-origin `fetch` (CORS) from the app's origins.
    public let schemeName: String
    public let scheme: AppScheme
    /// Bridge messages (and `wings://ipc` requests, through `scheme`).
    public let ipc: IPCEndpoint
    /// Apply to every navigation: `.allow` loads, `.openExternally` → `webViewOpensExternally`,
    /// `.cancel` stops it. New-window requests: `.allow` → `webViewRequestsWindow`, never a webview.
    public let navigation: NavigationPolicy
    public let developerTools: Bool
}

/// A JavaScript exception from `PlatformWindow.evaluate`, with the message the page threw.
public struct JavaScriptError: Error, CustomStringConvertible, LocalizedError {
    public let message: String
    public var description: String { message }
    public var errorDescription: String? { message }
}
