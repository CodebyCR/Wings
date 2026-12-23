import Foundation
import Testing
@testable import Wings

@Suite("Events")
struct EventTests {
    struct Note: Codable, Sendable, Equatable { var text: String }

    /// Collects values from `@Sendable` closures.
    final class Box<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Value] = []
        func append(_ value: Value) { lock.withLock { values.append(value) } }
        var all: [Value] { lock.withLock { values } }
    }

    @Test(arguments: ["a", "A-z_0:9/x", "app:ready", "files/changed", "---", "_"])
    func validNames(name: String) {
        #expect(EventName.isValid(name))
    }

    @Test(arguments: ["", " ", "a b", "a.b", "ä", "a\u{2028}", "<script>", "a\"b", "a\0", "🪽", "a\n"])
    func invalidNames(name: String) {
        #expect(!EventName.isValid(name))
    }

    @Test func deliversTypedPayloadsToEveryListener() async throws {
        let hub = EventHub()
        let first = Box<Note>(), second = Box<Note>()
        hub.listen("note") { (note: Note) in first.append(note) }
        hub.listen("note") { (note: Note) in second.append(note) }
        hub.listen("other") { (_: Note) in Issue.record("wrong event") }

        try await hub.deliver("note", payloadJSON: #"{"text":"hi"}"#)
        #expect(first.all == [Note(text: "hi")])
        #expect(second.all == [Note(text: "hi")])
    }

    @Test func cancelledSubscriptionsGetNothing() async throws {
        let hub = EventHub()
        let box = Box<Int>()
        let subscription = hub.listen("n") { (n: Int) in box.append(n) }
        try await hub.deliver("n", payloadJSON: "1")
        subscription.cancel()
        try await hub.deliver("n", payloadJSON: "2")
        #expect(box.all == [1])
        #expect(hub.listenerCount(for: "n") == 0)
    }

    @Test func unknownEventsAndEmptyPayloadsAreFine() async throws {
        let hub = EventHub()
        try await hub.deliver("nobody", payloadJSON: "{}")
        let box = Box<String?>()
        hub.listen("optional") { (value: String?) in box.append(value) }
        try await hub.deliver("optional", payloadJSON: "")
        #expect(box.all == [nil])
    }

    @Test func badPayloadsAndNamesAreReported() async {
        let hub = EventHub()
        let box = Box<Int>()
        hub.listen("n") { (_: Note) in }
        hub.listen("n") { (n: Int) in box.append(n) }
        await #expect(throws: CommandError.self) { try await hub.deliver("n", payloadJSON: "5") }
        #expect(box.all == [5]) // the listener that could decode still ran

        do {
            try await hub.deliver("bad name", payloadJSON: "null")
            Issue.record("should throw")
        } catch {
            #expect(error.code == "invalid_event_name")
        }
    }
}

@Suite("Streams")
struct StreamTests {
    /// A stream that reports how it ended.
    final class Termination: @unchecked Sendable {
        private let lock = NSLock()
        private var value: String?
        func set(_ reason: String) { lock.withLock { value = reason } }
        var reason: String? { lock.withLock { value } }
    }

    func numbers(_ values: [Int], termination: Termination? = nil, delay: Duration = .zero) -> AsyncStream<Int> {
        AsyncStream { continuation in
            let task = Task {
                for value in values {
                    continuation.yield(value)
                    if delay > .zero { try? await Task.sleep(for: delay) }
                }
                continuation.finish()
            }
            continuation.onTermination = { reason in
                task.cancel()
                termination?.set("\(reason)")
            }
        }
    }

    func endless(termination: Termination) -> AsyncStream<Int> {
        AsyncStream { continuation in
            let task = Task {
                var n = 0
                while !Task.isCancelled {
                    continuation.yield(n)
                    n += 1
                    try? await Task.sleep(for: .milliseconds(5))
                }
            }
            continuation.onTermination = { reason in
                task.cancel()
                termination.set("\(reason)")
            }
        }
    }

    func decode(_ data: Data?) throws -> Int? {
        try data.map { try JSONDecoder().decode(Int.self, from: $0) }
    }

    @Test func yieldsEveryElementThenCloses() async throws {
        let table = StreamTable()
        let id = try await table.open(SequenceCursor(numbers([1, 2, 3]), name: "n"))
        #expect(try decode(await table.next(id)) == 1)
        #expect(try decode(await table.next(id)) == 2)
        #expect(try decode(await table.next(id)) == 3)
        #expect(try await table.next(id) == nil)
        #expect(await table.openCount == 0)
        await #expect(throws: CommandError.self) { try await table.next(id) } // closed
    }

    @Test func cancelEndsTheSequenceInSwift() async throws {
        let table = StreamTable()
        let termination = Termination()
        let id = try await table.open(SequenceCursor(endless(termination: termination), name: "e"))
        _ = try await table.next(id)
        await table.cancel(id)
        #expect(await table.openCount == 0)
        // The iterator is released, so the stream terminates (and its producer task is cancelled).
        for _ in 0..<100 where termination.reason == nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(termination.reason == "cancelled")
    }

    @Test func cancelInterruptsAWaitingNext() async throws {
        let table = StreamTable()
        let termination = Termination()
        // Never yields: next() waits until cancelled.
        let silent = AsyncStream<Int> { continuation in
            continuation.onTermination = { reason in termination.set("\(reason)") }
        }
        let id = try await table.open(SequenceCursor(silent, name: "silent"))
        async let waiting = table.next(id)
        try await Task.sleep(for: .milliseconds(20))
        await table.cancel(id)
        _ = try? await waiting // ends (nil or stream_cancelled) instead of hanging
        #expect(termination.reason == "cancelled")
    }

    @Test func cancelAllClosesEveryStream() async throws {
        let table = StreamTable()
        let terminations = [Termination(), Termination(), Termination()]
        for termination in terminations {
            _ = try await table.open(SequenceCursor(endless(termination: termination), name: "e"))
        }
        #expect(await table.openCount == 3)
        await table.cancelAll()
        #expect(await table.openCount == 0)
        for _ in 0..<100 where terminations.contains(where: { $0.reason == nil }) {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(terminations.allSatisfy { $0.reason == "cancelled" })
    }

    @Test func errorsCloseTheStream() async throws {
        struct Boom: Error {}
        let failing = AsyncThrowingStream<Int, Error> { continuation in
            continuation.yield(1)
            continuation.finish(throwing: Boom())
        }
        let table = StreamTable()
        let id = try await table.open(SequenceCursor(failing, name: "f"))
        #expect(try decode(await table.next(id)) == 1)
        do {
            _ = try await table.next(id)
            Issue.record("should throw")
        } catch {
            #expect(error.code == "command_failed")
        }
        #expect(await table.openCount == 0)
    }

    @Test func concurrentNextIsRefusedNotRaced() async throws {
        // The sequence yields only when the test says so, so the first next() is guaranteed to wait.
        // (An earlier version relied on a 10 ms sleep and failed on slow CI runners.)
        let (stream, continuation) = AsyncStream<Int>.makeStream()
        let table = StreamTable()
        let id = try await table.open(SequenceCursor(stream, name: "manual"))
        async let first = table.next(id)
        while await !table.isWaiting(id) { await Task.yield() }
        do {
            _ = try await table.next(id)
            Issue.record("second concurrent next should be refused")
        } catch {
            #expect(error.code == "stream_busy")
        }
        continuation.yield(2)
        #expect(try decode(await first) == 2)
    }

    @Test func limitsOpenStreams() async throws {
        let table = StreamTable(limit: 2)
        _ = try await table.open(SequenceCursor(numbers([1]), name: "a"))
        _ = try await table.open(SequenceCursor(numbers([1]), name: "b"))
        do {
            _ = try await table.open(SequenceCursor(numbers([1]), name: "c"))
            Issue.record("should hit the limit")
        } catch {
            #expect(error.code == "too_many_streams")
        }
    }
}

/// Streams belong to the page that opened them (a reload must close them, but not the next page's).
@Suite("Streams across pages")
struct StreamPageTests {
    let table = StreamTable()
    let endless = AsyncStream<Int> { _ in }

    func open(page: Int? = nil) async throws -> Int {
        try await table.open(SequenceCursor(endless, name: "endless"), page: page)
    }

    func waitUntilOpen(_ count: Int) async {
        for _ in 0..<500 where await table.openCount != count { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(await table.openCount == count)
    }

    @Test func aGonePageLosesItsStreamsButNotTheNextOnes() async throws {
        let old = try await open()
        table.pageGone()
        let new = try await open() // may well run before the old streams are closed
        await waitUntilOpen(1)
        await #expect(throws: CommandError.self) { try await table.next(old) }
        await table.cancel(new)
        #expect(await table.openCount == 0)
    }

    @Test func aStreamStartedForAGonePageIsNotOpened() async throws {
        let page = table.currentPage
        table.pageGone() // the page reloads while the command is still starting the stream
        do {
            _ = try await open(page: page)
            Issue.record("nobody would ever close it")
        } catch let error as CommandError {
            #expect(error.code == "stream_cancelled")
        }
        #expect(await table.openCount == 0)
    }

    @Test func aRequestBelongsToThePageThatWasThereWhenItArrived() async throws {
        let registry = CommandRegistry()
        let (started, start) = AsyncStream<Void>.makeStream()
        let (gate, release) = AsyncStream<Void>.makeStream()
        registry.registerStream("slow") {
            start.yield()
            for await _ in gate { break }
            return AsyncStream<Int> { _ in }
        }
        let endpoint = IPCEndpoint(dispatcher: Dispatcher(
            registry: registry, streams: table, allowedOrigins: [WingsApp.appOrigin], invokeKey: "k"
        ))
        let reply = await withCheckedContinuation { continuation in
            let accepted = endpoint.handleMessage(
                body: ["kind": "stream.open", "command": "slow", "key": "k"], origin: URL(string: "wings://app"), isMainFrame: true
            ) { continuation.resume(returning: $0) }
            #expect(accepted)
            Task {
                for await _ in started { break }
                table.pageGone()
                release.yield()
            }
        }
        #expect(reply.contains("stream_cancelled"))
        #expect(await table.openCount == 0)
    }
}

@Suite("Dispatcher kinds")
struct DispatcherKindTests {
    let registry = CommandRegistry()
    let events = EventHub()
    let streams = StreamTable()
    let dispatcher: Dispatcher

    init() {
        registry.registerStream("count") { (args: [String: Int]) in
            AsyncStream<Int> { continuation in
                for n in 1...(args["to"] ?? 2) { continuation.yield(n) }
                continuation.finish()
            }
        }
        dispatcher = Dispatcher(
            registry: registry, events: events, streams: streams,
            allowedOrigins: [Origin(scheme: "wings", host: "app")], invokeKey: "k"
        )
    }

    func send(_ body: [String: Any], origin: String = "wings://app", key: String = "k") async throws -> [String: Any] {
        var body = body
        body["key"] = key
        let request = try #require(InvokeRequest(body: body, origin: URL(string: origin), isMainFrame: true))
        let reply = await dispatcher.dispatch(request)
        return try #require(JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
    }

    func code(_ reply: [String: Any]) -> String? {
        (reply["error"] as? [String: Any])?["code"] as? String
    }

    @Test func parsesEveryKind() throws {
        func kind(_ body: [String: Any]) -> InvokeRequest.Kind? {
            InvokeRequest(body: body, origin: nil, isMainFrame: true)?.kind
        }
        #expect(kind(["command": "a"]) == .invoke)
        #expect(kind(["kind": "emit", "command": "e"]) == .emit)
        #expect(kind(["kind": "stream.open", "command": "s"]) == .streamOpen)
        #expect(kind(["kind": "stream.next", "stream": 7]) == .streamNext(7))
        #expect(kind(["kind": "stream.cancel", "stream": 7]) == .streamCancel(7))
        #expect(kind(["kind": "stream.next"]) == nil)       // id missing
        #expect(kind(["kind": "emit"]) == nil)              // name missing
        #expect(kind(["kind": "eval", "command": "x"]) == nil)
    }

    @Test func runsAStreamThroughTheWireFormat() async throws {
        let opened = try await send(["kind": "stream.open", "command": "count", "arguments": #"{"to":2}"#])
        let id = try #require((opened["value"] as? [String: Any])?["id"] as? Int)
        var values: [Int] = []
        while true {
            let step = try #require(try await send(["kind": "stream.next", "stream": id])["value"] as? [String: Any])
            if step["done"] as? Bool == true { break }
            values.append(try #require(step["value"] as? Int))
        }
        #expect(values == [1, 2])
        #expect(await streams.openCount == 0)
    }

    @Test func cancelClosesAndUnknownIDsAreReported() async throws {
        let opened = try await send(["kind": "stream.open", "command": "count", "arguments": "{}"])
        let id = try #require((opened["value"] as? [String: Any])?["id"] as? Int)
        #expect(await streams.openCount == 1)
        _ = try await send(["kind": "stream.cancel", "stream": id])
        #expect(await streams.openCount == 0)
        #expect(code(try await send(["kind": "stream.next", "stream": id])) == "unknown_stream")
    }

    @Test func emitReachesListeners() async throws {
        let received = EventTests.Box<String>()
        events.listen("hello") { (text: String) in received.append(text) }
        let reply = try await send(["kind": "emit", "command": "hello", "arguments": #""world""#])
        #expect(reply["ok"] as? Bool == true)
        #expect(received.all == ["world"])
    }

    @Test(arguments: [
        ["kind": "emit", "command": "hello", "arguments": "null"],
        ["kind": "stream.open", "command": "count", "arguments": "{}"],
        ["kind": "stream.next", "stream": 1],
        ["kind": "stream.cancel", "stream": 1],
    ] as [[String: any Sendable]])
    func everyKindIsCheckedForOriginAndKey(body: [String: any Sendable]) async throws {
        #expect(code(try await send(body, origin: "https://evil.com")) == "forbidden_origin")
        #expect(code(try await send(body, key: "wrong")) == "invalid_invoke_key")
        #expect(await streams.openCount == 0)
    }
}
