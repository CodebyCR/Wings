# Windows, menus and tray

Open more windows, add your own menus, and keep the app running in the tray.

## Open windows

```swift
app.openWindow("settings", options: WindowOptions(title: "Settings", width: 480, height: 360, titleBar: .transparent),
               path: "/settings.html")
```

A label that is already open brings its window to the front. Links with `target="_blank"` to your own pages open a new
window as well. ``WindowOptions`` lists what you can set; Linux and Windows always show the standard title bar.

## Add menus

```swift
app.menus = [AppMenu("File", [
    .emit("New Note", shortcut: "cmd+n", event: "menu:new-note"),
    .separator,
    .action("Show Logs") { openLogs() },
])]
```

`.emit` sends an event to the page of the front window, `.action` runs Swift. `cmd` means Ctrl on Linux and Windows. Set
the menus before ``WingsApp/run()``; the app, Edit and Window menus are always there.

## Add a tray icon

macOS (menu bar) and Windows (notification area) have one. Linux has none: GTK 4 dropped it.

```swift
app.tray = Tray(icon: iconFile, tooltip: "My App", items: [
    .action("Show Window") { app.openWindow("main", options: app.options) },
    .separator,
    .action("Quit") { app.quit() },
], keepsAppRunning: true)
```

With `keepsAppRunning` the app goes on without windows, but only while the icon is on screen
(``WingsApp/isTrayShown``).
