//
//  ElementaryCounter
//
//  A Wings app whose frontend is written in Swift with ElementaryUI and runs as WebAssembly in the
//  system webview. The page is Web/index.html; Web/app/ is generated from ../Frontend.
//

import CounterShared
import Foundation
import Wings

/// What the host learned from the frontend's `counterChanged` events.
actor CounterStore {
    private(set) var stats = CounterStats()

    func record(_ change: CounterChanged) {
        stats = CounterStats(lastCount: change.count, changes: stats.changes + 1)
    }

    func reset() {
        stats = CounterStats()
    }
}

/// The host's implementation of the shared `CounterAPI`.
struct CounterService: CounterAPI {
    let store: CounterStore
    let app: WingsApp

    func counterStats() async throws -> CounterStats {
        await store.stats
    }

    func resetCounter() async throws -> CounterStats {
        let previous = await store.stats
        guard previous.changes > 0 else {
            throw CommandError(code: "nothing_to_reset", message: "The counter hasn't changed since the last reset.")
        }
        await store.reset()
        await app.emit(CounterReset(previousCount: previous.lastCount))
        return await store.stats
    }
}

// COUNTER_FRONTEND=js serves the same counter written in plain JavaScript (WebJS/), for comparison (#10).
let useJS = ProcessInfo.processInfo.environment["COUNTER_FRONTEND"] == "js"
let web = Bundle.module.url(forResource: useJS ? "WebJS" : "Web", withExtension: nil)!
guard useJS || FileManager.default.fileExists(atPath: web.appending(path: "app/index.js").path) else {
    print("The Swift frontend isn't built yet. Run Scripts/build-elementary-example.sh first.")
    exit(1)
}

MainActor.assumeIsolated {
    let app = WingsApp(frontend: web, options: WindowOptions(title: "ElementaryUI on Wings", width: 480, height: 360))
    app.commands.register("hostInfo") { ProcessInfo.processInfo.operatingSystemVersionString }

    // Commands (CounterAPI, via @WingsAPI) and events from ../Shared; the Swift frontend calls them through WingsClient.
    let store = CounterStore()
    app.events.listen(CounterChanged.self) { change in await store.record(change) }
    CounterAPICommands.register(CounterService(store: store, app: app), on: app.commands)
    app.run()
}
