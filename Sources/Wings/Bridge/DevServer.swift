//
//  DevServer.swift
//  Wings
//
//  Dev mode: the window loads the frontend from a dev server (e.g. Vite on http://localhost:5173)
//  instead of `wings://app`, so edits show up with hot reload. The bridge works the same there;
//  the dev server's origin is allowed in addition to `wings://app`, and only in debug builds.
//

import Foundation

public enum DevServer {
    /// Overrides `WindowOptions.devServerURL`: `WINGS_DEV_URL=http://localhost:5173 swift run MyApp`.
    public static let variable = "WINGS_DEV_URL"

    /// True when Wings itself was compiled in debug configuration (`swift build`, `swift run`).
    public static var isDebugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    public enum Resolution: Sendable, Equatable {
        /// Load the frontend from `wings://app` (no dev server configured).
        case bundled
        /// Load it from this dev server; its origin may invoke commands.
        case devServer(URL)
        /// A dev server was configured but can't be used; load the bundle and say why.
        case ignored(String)
    }

    /// Decides where the window loads from. The environment variable wins over `configured`.
    public static func resolve(
        configured: URL?,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        isDebugBuild: Bool = isDebugBuild
    ) -> Resolution {
        let fromEnvironment = environment[variable].flatMap { $0.isEmpty ? nil : $0 }
        guard let raw = fromEnvironment ?? configured?.absoluteString else { return .bundled }
        guard isDebugBuild else {
            return .ignored("Dev server \(raw) ignored: dev mode is only available in debug builds.")
        }
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", Origin(url) != nil
        else {
            return .ignored("Dev server \(raw) ignored: expected an http(s) URL such as http://localhost:5173.")
        }
        return .devServer(url)
    }
}
