import Foundation
import Testing
@testable import Wings

/// Handlers can tell which window called, on every way from the page into Swift.
@Suite("Command context")
struct CommandContextTests {
    let registry = CommandRegistry()
    let events = EventHub()

    func dispatcher(_ label: String?) -> Dispatcher {
        Dispatcher(registry: registry, events: events, allowedOrigins: [WingsApp.appOrigin], invokeKey: "k", windowLabel: label)
    }

    func dispatch(_ kind: InvokeRequest.Kind, _ name: String, from label: String?) async -> String {
        await dispatcher(label).dispatch(InvokeRequest(
            kind, command: name, origin: URL(string: "wings://app"), isMainFrame: true, invokeKey: "k"
        ))
    }

    @Test func commandsSeeTheirCaller() async {
        registry.register("who") { CommandContext.current?.windowLabel ?? "none" }
        registry.register("whoInATask") { await Task { CommandContext.current?.windowLabel ?? "none" }.value }
        #expect(await dispatch(.invoke, "who", from: "main") == #"{"ok":true,"value":"main"}"#)
        #expect(await dispatch(.invoke, "who", from: "settings") == #"{"ok":true,"value":"settings"}"#)
        #expect(await dispatch(.invoke, "whoInATask", from: "settings") == #"{"ok":true,"value":"settings"}"#)
        #expect(await dispatch(.invoke, "who", from: nil) == #"{"ok":true,"value":"none"}"#)
        #expect(CommandContext.current == nil)
    }

    @Test func eventsStreamsAndBinaryCommandsToo() async throws {
        let heard = EventTests.Box<String>()
        events.listen("hello") { (_: String?) in heard.append(CommandContext.current?.windowLabel ?? "none") }
        registry.registerStream("who") {
            heard.append(CommandContext.current?.windowLabel ?? "none")
            return AsyncStream<Int> { $0.finish() }
        }
        registry.registerBinary("who") { (_: BinaryPayload) in
            BinaryPayload(Data((CommandContext.current?.windowLabel ?? "none").utf8))
        }
        _ = await dispatcher("a").dispatch(InvokeRequest(
            .emit, command: "hello", argumentsJSON: "null", origin: URL(string: "wings://app"), isMainFrame: true, invokeKey: "k"
        ))
        _ = await dispatch(.streamOpen, "who", from: "b")
        #expect(heard.all == ["a", "b"])
        let response = await BinaryIPC.respond(to: IPCRequest(
            method: "POST", url: URL(string: "wings://ipc/who")!, headers: ["Origin": "wings://app", "X-Wings-Key": "k"]
        ), dispatcher: dispatcher("c"))
        #expect(String(decoding: response.body, as: UTF8.self) == "c")
    }
}
