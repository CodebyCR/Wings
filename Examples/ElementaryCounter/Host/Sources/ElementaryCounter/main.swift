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
}

let web = Bundle.module.url(forResource: "Web", withExtension: nil)!
guard FileManager.default.fileExists(atPath: web.appending(path: "app/index.js").path) else {
    print("The Swift frontend isn't built yet. Run Scripts/build-elementary-example.sh first.")
    exit(1)
}

MainActor.assumeIsolated {
    let app = WingsApp(frontend: web, options: WindowOptions(title: "ElementaryUI on Wings", width: 480, height: 360))
    app.commands.register("hostInfo") { ProcessInfo.processInfo.operatingSystemVersionString }

    // Shared types (../Shared): the frontend sends CounterChanged, the host answers with CounterStats.
    let store = CounterStore()
    app.events.listen(CounterChanged.event) { (change: CounterChanged) in await store.record(change) }
    app.commands.register(CounterStats.command) { await store.stats }
    app.run()
}
