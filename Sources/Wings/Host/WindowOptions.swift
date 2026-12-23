//
//  WindowOptions.swift
//  Wings
//
//  How a window looks and behaves; each platform maps it to its toolkit.
//

import Foundation

public struct WindowOptions: Sendable {
    /// How the title bar looks.
    public enum TitleBar: Sendable, Equatable {
        /// The usual title bar.
        case standard
        /// Title and window buttons over the page (the page reaches under the bar; leave ~28 px at the
        /// top on macOS). Platforms without it show the standard bar.
        case transparent
        /// Only the window buttons, over the page; no title text. Platforms without it show the standard bar.
        case hidden
    }

    public var title: String
    public var width: Double
    public var height: Double
    public var resizable: Bool
    /// Enables the Web Inspector (right click → Inspect Element; F12 on Windows). On by default in debug
    /// builds only: with it, users can look into the page and call its commands. Pass `true` to keep it in
    /// a release build.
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
    /// Which commands and events the window's page may use; everything by default. Windows the page opens
    /// with `target="_blank"` or `window.open` get the same.
    public var capabilities: Capabilities

    public init(
        title: String, width: Double = 900, height: Double = 600, resizable: Bool = true,
        developerTools: Bool = DevServer.isDebugBuild, contentSecurityPolicy: String? = ContentSecurityPolicy.default,
        devServerURL: URL? = nil, minWidth: Double? = nil, minHeight: Double? = nil,
        titleBar: TitleBar = .standard, transparent: Bool = false,
        capabilities: Capabilities = .all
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
        self.capabilities = capabilities
    }
}
