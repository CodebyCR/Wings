//
//  ClipboardPlugin.swift
//  Wings
//
//  Text on the system clipboard, for pages (`ClipboardPlugin`) and for Swift (`app.clipboardText()`).
//

extension WingsApp {
    /// The text on the clipboard; nil if there is none.
    public func clipboardText() async -> String? {
        await platform.clipboardText()
    }

    public func setClipboardText(_ text: String) {
        platform.setClipboardText(text)
    }
}

/// Commands: `clipboard.readText` (null without text) and `clipboard.writeText` with `{ text }`. Reading sees
/// whatever the user copied anywhere: `ClipboardPlugin(allowsReading: false)` leaves that command out.
public struct ClipboardPlugin: WingsPlugin {
    struct Text: Codable, Sendable { var text: String }

    let allowsReading: Bool

    public init(allowsReading: Bool = true) {
        self.allowsReading = allowsReading
    }

    public func install(in app: WingsApp) {
        app.commands.register("clipboard.writeText") { @MainActor [weak app] (arguments: Text) in
            app?.setClipboardText(arguments.text)
            return NoOutput()
        }
        if allowsReading {
            app.commands.register("clipboard.readText") { @MainActor [weak app] () async -> String? in await app?.clipboardText() }
        }
    }
}
