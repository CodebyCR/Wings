//
//  NavigationPolicy.swift
//  Wings
//
//  Which URLs the webview may load. The app's own origin stays in the window; web links go
//  to the default browser; everything else is cancelled. Platform independent, so every host
//  applies the same rules and they are tested without a window.
//

import Foundation

public enum NavigationDecision: Sendable, Equatable {
    /// Load it in the webview.
    case allow
    /// Don't load it here; hand it to the system (default browser, mail app …).
    case openExternally
    /// Don't load it anywhere.
    case cancel
}

public struct NavigationPolicy: Sendable {
    public let allowedOrigins: Set<Origin>
    /// Schemes handed to the system when the main frame (or a new window) navigates there.
    public var externalSchemes: Set<String> = ["http", "https", "mailto", "tel"]

    public init(allowedOrigins: Set<Origin>) {
        self.allowedOrigins = allowedOrigins
    }

    /// - Parameters:
    ///   - url: where the page wants to go.
    ///   - isMainFrame: true for the window's page and for new windows
    ///     (`target="_blank"`, `window.open`), false for iframes.
    public func decide(_ url: URL, isMainFrame: Bool) -> NavigationDecision {
        if let origin = Origin(url), allowedOrigins.contains(origin) {
            return .allow
        }
        if !isMainFrame {
            // Empty frames inherit our origin and can't invoke anyway (Dispatcher refuses subframes).
            let absolute = url.absoluteString.lowercased()
            return absolute == "about:blank" || absolute == "about:srcdoc" ? .allow : .cancel
        }
        if let scheme = url.scheme?.lowercased(), externalSchemes.contains(scheme) {
            return .openExternally
        }
        return .cancel
    }
}

/// The default Content-Security-Policy the host sends with every `wings://app` response.
/// Allows the app's own files and Wasm, blocks inline/remote scripts, `eval`, plugins and
/// framing by other pages.
public enum ContentSecurityPolicy {
    public static let `default` = [
        "default-src 'self'",
        "script-src 'self' 'wasm-unsafe-eval'",
        "style-src 'self' 'unsafe-inline'",
        "img-src 'self' data: blob:",
        "font-src 'self' data:",
        "media-src 'self' blob:",
        "connect-src 'self' wings://ipc",
        "frame-src 'self'",
        "object-src 'none'",
        "base-uri 'self'",
        "form-action 'self'",
        "frame-ancestors 'self'",
    ].joined(separator: "; ")
}
