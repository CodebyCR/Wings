import Foundation
import Testing
@testable import Wings

/// Bridge messages over `POST wings://ipc/` (transport "fetch"): the same checks and replies as the
/// message handler, plus origin from the `Origin` header and events in arrival order.
@Suite("Bridge over fetch")
struct BridgeOverFetchTests {
    struct Name: Codable, Sendable { var name: String }

    let registry = CommandRegistry()
    let events = EventHub()
    let dispatcher: Dispatcher

    init() {
        registry.register("greet") { (args: Name) in "Hello, \(args.name)!" }
        dispatcher = Dispatcher(
            registry: registry, events: events,
            allowedOrigins: [Origin(scheme: "wings", host: "app")], invokeKey: "k"
        )
    }

    func request(_ body: String, origin: String? = "wings://app", method: String = "POST", path: String = "") -> IPCRequest {
        var headers = ["Content-Type": "text/plain;charset=UTF-8"]
        headers["Origin"] = origin
        return IPCRequest(method: method, url: URL(string: "wings://ipc/\(path)")!, headers: headers, body: Data(body.utf8))
    }

    func reply(_ response: IPCResponse) -> String {
        String(decoding: response.body, as: UTF8.self)
    }

    @Test func invokesACommand() async {
        let response = await BinaryIPC.respond(
            to: request(#"{"command":"greet","arguments":"{\"name\":\"Ada\"}","key":"k"}"#), dispatcher: dispatcher
        )
        #expect(response.status == 200)
        #expect(reply(response) == #"{"ok":true,"value":"Hello, Ada!"}"#)
        #expect(response.headers["Access-Control-Allow-Origin"] == "wings://app")
        #expect(response.headers["Content-Type"] == "application/json")
    }

    @Test func checksKeyOriginAndFormat() async {
        let noKey = await BinaryIPC.respond(to: request(#"{"command":"greet","arguments":"{}"}"#), dispatcher: dispatcher)
        #expect(reply(noKey).contains("invalid_invoke_key"))

        for origin in ["https://evil.example", "null", nil] as [String?] {
            let foreign = await BinaryIPC.respond(
                to: request(#"{"command":"greet","arguments":"{}","key":"k"}"#, origin: origin), dispatcher: dispatcher
            )
            #expect(foreign.status == 403, "\(origin ?? "no origin")")
            #expect(foreign.headers["Access-Control-Allow-Origin"] == nil)
            #expect(foreign.headers[BinaryIPC.errorHeader] == "forbidden_origin")
        }

        let malformed = await BinaryIPC.respond(to: request("hello"), dispatcher: dispatcher)
        #expect(malformed.status == 400)
        #expect(malformed.headers[BinaryIPC.errorHeader] == "malformed_message")

        let get = await BinaryIPC.respond(to: request("", method: "GET"), dispatcher: dispatcher)
        #expect(get.status == 405)
    }

    @Test func routesBinaryCommandsByPath() {
        #expect(BinaryIPC.isBridgeMessage(request("{}")))
        #expect(BinaryIPC.isBridgeMessage(request("{}", path: "/")))
        #expect(!BinaryIPC.isBridgeMessage(request("{}", path: "echo")))
    }

    @Test func deliversEventsInArrivalOrder() async {
        let received = Received()
        events.listen("n") { (value: Int) in
            // Later events arrive while earlier ones still run; the lane keeps them in order.
            if value % 7 == 0 { try? await Task.sleep(for: .milliseconds(2)) }
            await received.append(value)
        }
        let endpoint = IPCEndpoint(dispatcher: dispatcher)
        let count = 50
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let answered = Counter(target: count) { done.resume() }
            for value in 0..<count {
                endpoint.handle(request(#"{"kind":"emit","command":"n","arguments":"\#(value)","key":"k"}"#)) { response in
                    #expect(String(decoding: response.body, as: UTF8.self) == #"{"ok":true,"value":null}"#)
                    await answered.tick()
                }
            }
        }
        #expect(await received.values == Array(0..<count))
    }

    @Test func transportCanBeForcedByEnvironment() {
        #expect(BridgeTransport.resolve(environment: [:], platformDefault: .message) == .message)
        #expect(BridgeTransport.resolve(environment: ["WINGS_TRANSPORT": "fetch"], platformDefault: .message) == .fetch)
        #expect(BridgeTransport.resolve(environment: ["WINGS_TRANSPORT": "carrier-pigeon"], platformDefault: .fetch) == .fetch)
        #expect(BridgeMessage.bridgeScript(invokeKey: "k", transport: .fetch).contains(#"const transport = "fetch";"#))
    }
}

private actor Received {
    var values: [Int] = []
    func append(_ value: Int) { values.append(value) }
}

private actor Counter {
    var left: Int
    let onDone: @Sendable () -> Void
    init(target: Int, onDone: @escaping @Sendable () -> Void) { left = target; self.onDone = onDone }
    func tick() { left -= 1; if left == 0 { onDone() } }
}
