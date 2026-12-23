//
//  WingsPlugin.swift
//  Wings
//
//  Optional features for pages. Nothing a plugin offers exists until the app installs it; its commands go
//  through the same checks as the app's own (origin, invoke key, `Capabilities`).
//

/// Adds commands to an app: `app.install(ClipboardPlugin(), DialogPlugin())`, before `run()`.
@MainActor
public protocol WingsPlugin {
    /// Registers the plugin's commands, by convention named `<plugin>.<action>`.
    func install(in app: WingsApp)
}

extension WingsApp {
    public func install(_ plugins: any WingsPlugin...) {
        for plugin in plugins { plugin.install(in: self) }
    }
}

/// `{ path }`, the argument of most file commands.
struct PathArguments: Codable, Sendable {
    var path: String
}
