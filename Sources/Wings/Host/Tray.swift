//
//  Tray.swift
//  Wings
//
//  An icon with a menu in the macOS menu bar or the Windows notification area.
//

import Foundation

/// Set as `app.tray`. Not available on Linux: GTK 4 has no tray, and GNOME shows none (`app.isTrayShown` is false).
public struct Tray: Sendable {
    /// Shown on macOS next to the icon, or instead of it.
    public var title: String?
    /// Image file: PNG or PDF on macOS, `.ico` on Windows. Without a readable one macOS shows the title, Windows a
    /// standard icon.
    public var icon: URL?
    /// macOS: draw the icon in the menu bar's color, using only its transparency.
    public var iconIsTemplate: Bool
    public var tooltip: String?
    /// Like in the menu bar. `.emit` reaches the key window's page, and nobody while no window is open.
    public var items: [AppMenuItem]
    /// The app goes on without windows. Give the user an item that opens one, and one that calls `app.quit()`.
    public var keepsAppRunning: Bool

    public init(
        title: String? = nil, icon: URL? = nil, iconIsTemplate: Bool = true, tooltip: String? = nil,
        items: [AppMenuItem], keepsAppRunning: Bool = false
    ) {
        self.title = title
        self.icon = icon
        self.iconIsTemplate = iconIsTemplate
        self.tooltip = tooltip
        self.items = items
        self.keepsAppRunning = keepsAppRunning
    }
}
