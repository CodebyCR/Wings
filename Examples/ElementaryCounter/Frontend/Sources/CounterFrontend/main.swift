import CounterShared
import ElementaryUI
import WingsClient

/// Clicks and reset requests waiting for the host, in order. Click handlers are synchronous; one task
/// per stream works them off one after another, so none is lost and the order holds.
let clicks = AsyncStream<Int>.makeStream()
let resetRequests = AsyncStream<Void>.makeStream()

/// A counter whose clicks the Swift frontend reports to the Swift host, with typed calls in both
/// directions (shared types from ../Shared, WingsClient).
@View
struct Counter {
    @State var count = 0
    @State var host = "–"
    @State var error = ""

    var body: some View {
        div {
            p(.id("count")) { "Count: \(count)" }
            button(.id("increment")) { "+1" }
                .onClick {
                    count += 1
                    clicks.continuation.yield(count)
                }
            button(.id("reset")) { "Reset on host" }
                .onClick { resetRequests.continuation.yield() }
            p(.id("host")) { "Host: \(host)" }
            p(.id("error")) { error }
        }
        .task {
            for await value in clicks.stream { await report(value) }
        }
        .task {
            for await _ in resetRequests.stream { await resetOnHost() }
        }
        // Host → frontend: the host announces resets.
        .task {
            for await reset in Wings.events(CounterReset.self) {
                count = 0
                host = "reset (was \(reset.previousCount))"
            }
        }
    }

    func report(_ value: Int) async {
        do {
            try await Wings.emit(CounterChanged(count: value))
            let stats = try await Wings.invoke(CounterStatsQuery())
            host = "\(stats.changes) changes, last \(stats.lastCount)"
            error = ""
        } catch {
            self.error = error.code
        }
    }

    func resetOnHost() async {
        do {
            _ = try await Wings.invoke(ResetCounter())
            error = ""
        } catch {
            self.error = error.code
        }
    }
}

Wings.installEventLoop()
Application(Counter()).mount(in: .body)
