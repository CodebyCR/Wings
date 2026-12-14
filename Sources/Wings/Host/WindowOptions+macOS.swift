//
//  WindowOptions+macOS.swift
//  Wings
//

#if os(macOS)
import AppKit
import WebKit

public struct WindowOptions: Sendable {
    /// How the title bar looks.
    public enum TitleBar: Sendable, Equatable {
        /// The usual title bar.
        case standard
        /// Title and traffic lights over the page (the page reaches under the bar; leave ~28 px at the top).
        case transparent
        /// Only the traffic lights, over the page; no title text.
        case hidden
    }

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
    /// reload. Debug builds only; `WINGS_DEV_URL` overrides it. See `DevServer`. Read from the main window.
    public var devServerURL: URL?
    /// Smallest size the user can resize the window to.
    public var minWidth: Double?
    public var minHeight: Double?
    public var titleBar: TitleBar
    /// See-through window: no window or page background, so a page with a transparent `body` shows
    /// the desktop (or blur via CSS `backdrop-filter`).
    public var transparent: Bool

    public init(
        title: String, width: Double = 900, height: Double = 600, resizable: Bool = true,
        developerTools: Bool = true, contentSecurityPolicy: String? = ContentSecurityPolicy.default,
        devServerURL: URL? = nil, minWidth: Double? = nil, minHeight: Double? = nil,
        titleBar: TitleBar = .standard, transparent: Bool = false
    ) {
        self.title = title
        self.width = width
        self.height = height
        self.resizable = resizable
        self.developerTools = developerTools
        self.contentSecurityPolicy = contentSecurityPolicy
        self.devServerURL = devServerURL
        self.minWidth = minWidth
        self.minHeight = minHeight
        self.titleBar = titleBar
        self.transparent = transparent
    }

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
#endif
