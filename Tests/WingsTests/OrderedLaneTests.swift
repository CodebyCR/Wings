import Foundation
import Testing
@testable import Wings

@Suite("Ordered lane")
struct OrderedLaneTests {
    final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Int] = []
        func append(_ value: Int) { lock.withLock { values.append(value) } }
        var all: [Int] { lock.withLock { values } }
    }

    @Test func runsWorkInAppendOrderEvenWhenEarlierWorkIsSlower() async {
        let lane = OrderedLane()
        let log = Log()
        var generator = SeededRandom(seed: 42)
        var last: Task<Void, Never>?
        for i in 0..<100 {
            let delay = generator.int(in: 0...3) // earlier items often take longer than later ones
            last = lane.append {
                if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                log.append(i)
            }
        }
        await last?.value
        #expect(log.all == Array(0..<100))
    }

    @Test func plainTasksWouldReorderTheSameWork() async {
        // The bug this lane fixes: one task per message, no ordering.
        let log = Log()
        var generator = SeededRandom(seed: 42)
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<100 {
                let delay = generator.int(in: 0...3)
                group.addTask {
                    if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                    log.append(i)
                }
            }
        }
        #expect(log.all != Array(0..<100))
    }

    /// The price of the order: a listener that is still running holds up later events, whatever their
    /// name. Work it hands to a `Task` doesn't (see `EventHub.listen`).
    @Test(arguments: [false, true])
    func aRunningListenerHoldsUpLaterEvents(usesTask: Bool) async {
        let events = EventHub()
        let log = Log()
        let (gate, open) = AsyncStream<Void>.makeStream()
        events.listen("slow") { (_: Int) in
            let work = Task { for await _ in gate { break }; log.append(1) }
            if !usesTask { await work.value }
        }
        events.listen("quick") { (_: Int) in log.append(2) }
        let endpoint = IPCEndpoint(dispatcher: Dispatcher(
            registry: CommandRegistry(), events: events, allowedOrigins: [WingsApp.appOrigin], invokeKey: "k"
        ))
        let (replies, replied) = AsyncStream<Void>.makeStream()
        for name in ["slow", "quick"] {
            let body: [String: Any] = ["kind": "emit", "command": name, "arguments": "1", "key": "k"]
            #expect(endpoint.handleMessage(body: body, origin: URL(string: "wings://app"), isMainFrame: true) { _ in replied.yield() })
        }
        var iterator = replies.makeAsyncIterator()
        if usesTask {
            await iterator.next()
            await iterator.next()
            #expect(log.all == [2])
            open.yield()
        } else {
            try? await Task.sleep(for: .milliseconds(50))
            #expect(log.all.isEmpty)
            open.yield()
            await iterator.next()
            await iterator.next()
            #expect(log.all == [1, 2])
        }
    }

    @Test func eventsThroughTheDispatcherArriveInOrder() async {
        let registry = CommandRegistry()
        let events = EventHub()
        let log = Log()
        events.listen("n") { (n: Int) in
            if n % 3 == 0 { try? await Task.sleep(for: .milliseconds(2)) }
            log.append(n)
        }
        let dispatcher = Dispatcher(
            registry: registry, events: events, allowedOrigins: [Origin(scheme: "wings", host: "app")], invokeKey: "k"
        )
        let lane = OrderedLane()
        var last: Task<Void, Never>?
        for n in 0..<60 {
            let request = InvokeRequest(
                .emit, command: "n", argumentsJSON: "\(n)", origin: URL(string: "wings://app"), isMainFrame: true, invokeKey: "k"
            )
            last = lane.append { _ = await dispatcher.dispatch(request) }
        }
        await last?.value
        #expect(log.all == Array(0..<60))
    }
}
