//
//  WingsDemo
//
//  Minimal Wings app: commands, events in both directions, streams, a plain HTML frontend.
//  Run with `swift run WingsDemo`.
//

import Foundation
import Wings

struct GreetArguments: Codable, Sendable {
    var name: String
}

struct SystemInfo: Codable, Sendable {
    var hostName: String
    var osVersion: String
    var processorCount: Int
}

struct Ping: Codable, Sendable {
    var message: String
    var count: Int
}

struct CountdownArguments: Codable, Sendable {
    var from: Int
    /// Pause between numbers; 200 ms if omitted.
    var intervalMs: Int?
    /// Throw instead of yielding this number (to show errors mid-stream).
    var failAt: Int?
}

struct ImageArguments: Codable, Sendable {
    var maxSize: Int?
}

struct Base64Payload: Codable, Sendable {
    var data: String
}


/// Arguments of the demo's `openWindow` command (a thin layer over `app.openWindow`).
struct OpenWindowArguments: Codable, Sendable {
    var label: String?
    var path: String
    var title: String
    var width: Double?
    var height: Double?
    var minWidth: Double?
    var minHeight: Double?
    /// "standard", "transparent" or "hidden".
    var titleBar: String?
    var transparent: Bool?
    /// Commands the window's page may call; all if omitted.
    var commands: [String]?
}

struct WindowMessage: Codable, Sendable {
    var label: String
    var message: String
}

/// Yields `value()` every `interval` until the page stops iterating.
func every<Value: Sendable>(_ interval: Duration, _ value: @escaping @Sendable () -> Value) -> AsyncStream<Value> {
    AsyncStream { continuation in
        let task = Task {
            while !Task.isCancelled {
                continuation.yield(value())
                try? await Task.sleep(for: interval)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
    }
}

let frontend = Bundle.module.url(forResource: "Frontend", withExtension: nil)!

MainActor.assumeIsolated {
    let app = WingsApp(frontend: frontend, options: WindowOptions(title: "Wings Demo", width: 720, height: 520))

    app.commands.register("greet") { (arguments: GreetArguments) in
        let name = arguments.name.trimmingCharacters(in: .whitespaces)
        return "Hello \(name.isEmpty ? "stranger" : name), from Swift! 🪽"
    }

    app.commands.register("systemInfo") {
        let info = ProcessInfo.processInfo
        return SystemInfo(
            hostName: info.hostName,
            osVersion: info.operatingSystemVersionString,
            processorCount: info.activeProcessorCount
        )
    }

    // JS → Swift: answer every "ping" with a "pong".
    app.events.listen("ping") { (ping: Ping) in
        await app.emit("pong", Ping(message: ping.message.uppercased(), count: ping.count + 1))
    }

    // Streams: `for await (const n of wings.stream("countdown", { from: 3 }))` in the page.
    app.commands.registerStream("countdown") { (arguments: CountdownArguments) in
        guard (0...1000).contains(arguments.from) else {
            throw CommandError(code: "out_of_range", message: "from must be between 0 and 1000.")
        }
        return AsyncThrowingStream<Int, Error> { continuation in
            let task = Task {
                for number in stride(from: arguments.from, through: 1, by: -1) {
                    if number == arguments.failAt {
                        continuation.finish(throwing: CommandError(code: "countdown_failed", message: "Failed at \(number)."))
                        return
                    }
                    continuation.yield(number)
                    try? await Task.sleep(for: .milliseconds(arguments.intervalMs ?? 200))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // Binary commands: raw bytes over wings://ipc (`wings.invokeBinary(name, blob, args)`).
    app.commands.registerBinary("echoBytes") { (body: BinaryPayload) in body }
    registerImageCommands(on: app) // sha256, grayscale

    // The same echo through the JSON bridge with Base64, to compare (Tests/PageBenchmarks).
    app.commands.register("echoBase64") { (payload: Base64Payload) in payload }

    // An endless stream: the page decides when to stop (break), which cancels it here.
    app.commands.registerStream("clock") {
        every(.milliseconds(100)) { Date.now.formatted(date: .omitted, time: .standard) }
    }

    // Windows: open, close, and send an event to one window only.
    app.commands.register("openWindow") { @MainActor (arguments: OpenWindowArguments) -> String? in
        let titleBar: WindowOptions.TitleBar = switch arguments.titleBar {
        case "transparent": .transparent
        case "hidden": .hidden
        default: .standard
        }
        let options = WindowOptions(
            title: arguments.title, width: arguments.width ?? 480, height: arguments.height ?? 320,
            minWidth: arguments.minWidth, minHeight: arguments.minHeight, titleBar: titleBar,
            transparent: arguments.transparent ?? false,
            capabilities: Capabilities(commands: arguments.commands.map(Set.init))
        )
        return app.openWindow(arguments.label, options: options, path: arguments.path)?.label
    }
    app.commands.register("closeWindow") { @MainActor (arguments: WindowMessage) -> Bool in
        guard let window = app.window(arguments.label) else { return false }
        window.close()
        return true
    }
    app.commands.register("pingWindow") { @MainActor (arguments: WindowMessage) -> Bool in
        guard let window = app.window(arguments.label) else { return false }
        window.emit("ping-window", arguments.message)
        return true
    }

    // Plugins: files in two folders ($app read-only, $scratch), system dialogs, the clipboard.
    let scratch = FileManager.default.temporaryDirectory.appending(path: "WingsDemo-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    app.install(
        FileSystemPlugin(folders: [.init("app", at: frontend), .init("scratch", at: scratch, access: .readWrite)]),
        DialogPlugin(), ClipboardPlugin(), NotificationPlugin()
    )

    // Tray: the app stays when its window closes, and the icon brings it back.
    app.tray = Tray(title: "🪽", tooltip: "Wings Demo", items: [
        .action("Show Window") {
            if let window = app.mainWindow { window.focus() } else { app.openWindow("main", options: app.options) }
        },
        .emit("Say Hello", event: "menu:hello"),
        .separator,
        .action("Quit") { app.quit() },
    ], keepsAppRunning: true)

    // Menus: an item that sends an event to the key window's page, and one that runs Swift code.
    app.menus = [
        AppMenu("Demo", [
            .emit("Say Hello", shortcut: "cmd+shift+h", event: "menu:hello"),
            .separator,
            .action("Open Second Window", shortcut: "cmd+shift+n") {
                app.openWindow("second", options: WindowOptions(title: "Second window", width: 420, height: 300), path: "/second.html")
            },
        ])
    ]

    // Swift → JS: a clock event every second.
    Task { @MainActor in
        while true {
            try? await Task.sleep(for: .seconds(1))
            app.emit("tick", Date.now.formatted(date: .omitted, time: .standard))
        }
    }

    // Page tests (Tests/PageSpecs) need no code here: `WINGS_SELFTEST=1 swift run WingsDemo`.
    app.run()
}
