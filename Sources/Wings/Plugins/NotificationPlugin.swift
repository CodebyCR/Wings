//
//  NotificationPlugin.swift
//  Wings
//
//  System notifications, for pages (`NotificationPlugin`) and for Swift (`app.showNotification`).
//

/// Text only.
public struct AppNotification: Codable, Sendable, Equatable {
    public var title: String
    public var body: String?

    public init(title: String, body: String? = nil) {
        self.title = title
        self.body = body
    }
}

extension WingsApp {
    /// Shows a system notification. macOS asks the user the first time.
    /// - Returns: false if the user or the system doesn't allow notifications.
    /// - Throws: `notifications_unavailable` on macOS for an app that isn't bundled (`swift run`, `wings dev`):
    ///   the system only takes notifications from a `.app` (`wings bundle`).
    @discardableResult
    public func showNotification(_ notification: AppNotification) async throws -> Bool {
        try await platform.showNotification(notification, appName: appName)
    }
}

/// Command: `notification.show` with `{ title, body }`, answers whether it was allowed.
public struct NotificationPlugin: WingsPlugin {
    public init() {}

    public func install(in app: WingsApp) {
        app.commands.register("notification.show") { @MainActor [weak app] (notification: AppNotification) async throws -> Bool in
            try await app?.showNotification(notification) ?? false
        }
    }
}
