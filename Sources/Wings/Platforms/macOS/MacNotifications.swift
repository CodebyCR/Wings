//
//  MacNotifications.swift
//  Wings
//
//  UserNotifications: permission, delivery, and showing notifications while the app is in front.
//

#if os(macOS)
import Foundation
import UserNotifications

final class MacNotifications: NSObject, UNUserNotificationCenterDelegate {
    @MainActor
    func show(_ notification: AppNotification) async throws -> Bool {
        // UNUserNotificationCenter.current() raises an exception outside of an app bundle.
        guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else {
            throw CommandError(
                code: "notifications_unavailable", message: "macOS shows notifications only for a bundled app (wings bundle)."
            )
        }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        // Throws when the user turned notifications off, too.
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body ?? ""
        content.sound = .default
        try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        return true
    }

    /// Without this macOS hides notifications of the front-most app.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
#endif
