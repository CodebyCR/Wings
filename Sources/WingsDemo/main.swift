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

    // An endless stream: the page decides when to stop (break), which cancels it here.
    app.commands.registerStream("clock") {
        every(.milliseconds(100)) { Date.now.formatted(date: .omitted, time: .standard) }
    }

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
