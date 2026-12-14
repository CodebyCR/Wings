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

    /// Serves the frontend from this folder instead of the app bundle and reloads the page when it
    /// changes: `WINGS_DEV_FRONTEND=Frontend/dist swift run MyApp`. Debug builds only.
    public static let frontendVariable = "WINGS_DEV_FRONTEND"

    public enum FrontendResolution: Sendable, Equatable {
        /// Serve the frontend folder the app was given (its bundle resources).
        case bundled
        /// Serve and watch this folder.
        case watched(URL)
        /// Configured but unusable; serve the bundle and say why.
        case ignored(String)
    }

    /// Decides which frontend folder to serve. Relative paths are resolved against `currentDirectory`.
    public static func resolveFrontend(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
        isDebugBuild: Bool = isDebugBuild
    ) -> FrontendResolution {
        guard let raw = environment[frontendVariable], !raw.isEmpty else { return .bundled }
        guard isDebugBuild else {
            return .ignored("Dev frontend \(raw) ignored: live reload is only available in debug builds.")
        }
        let url = raw.hasPrefix("/") ? URL(fileURLWithPath: raw) : currentDirectory.appending(path: raw)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return .ignored("Dev frontend \(raw) ignored: not a folder.")
        }
        return .watched(url.standardizedFileURL)
    }
}
