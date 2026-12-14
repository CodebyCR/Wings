// Not in Tauri's set: IPC round trips per second (sequential and 64 in flight) and the time from
// process start to the page's didFinish. The page reports, the app prints one JSON line and quits.
import Foundation
import Wings

let processStart = ProcessInfo.processInfo.systemUptime

struct Report: Codable, Sendable {
    var sequentialPerSecond: Double
    var concurrentPerSecond: Double
    var emitPerSecond: Double
}

MainActor.assumeIsolated {
    let app = WingsApp(frontend: Bundle.module.url(forResource: "web", withExtension: nil)!, options: WindowOptions(title: "IPC"))
    var didFinishMs = 0.0
    app.onLoad = { _ in didFinishMs = (ProcessInfo.processInfo.systemUptime - processStart) * 1000 }
    app.commands.register("ping") { "pong" }
    app.events.listen("tick") { (_: Int) in }
    app.commands.register("report") { (report: Report) -> NoOutput in
        await MainActor.run {
            let line: [String: Double] = [
                "startToDidFinishMs": (didFinishMs * 10).rounded() / 10,
                "invokeSequentialPerSecond": report.sequentialPerSecond.rounded(),
                "invokeConcurrentPerSecond": report.concurrentPerSecond.rounded(),
                "emitPerSecond": report.emitPerSecond.rounded(),
            ]
            let json = (try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) }
            print("BENCH_IPC " + (json ?? "{}"))
            exit(0)
        }
    }
    app.run()
}
